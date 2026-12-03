import Foundation
import Network
import Observation

/// A Mac (or other VNC server) found on the local network via Bonjour.
struct DiscoveredHost: Identifiable, Hashable, Sendable {
    /// Stable identity built from the Bonjour service name, type and domain.
    let id: String
    /// Human readable service name, for example "Mike's Mac mini".
    let name: String
    /// Host string suitable for a VNC connection (IPv4 literal or "<name>.local").
    let host: String
    let port: Int
}

/// Browses for `_rfb._tcp` services in the local domain.
///
/// Resolution approach: `NWBrowser` only yields service endpoints (name, type, domain),
/// not addresses. For each new result we open a short-lived `NWConnection` to that service
/// endpoint, restricted to IPv4. When it reaches `.ready`, the connection's current path
/// carries a resolved `.hostPort` remote endpoint, from which we read the IPv4 literal and
/// the real port, and then we cancel the connection immediately. If resolution fails or does
/// not finish within a few seconds, we fall back to "<service name>.local" (spaces turned
/// into hyphens, apostrophes removed, matching how macOS derives its default local hostname)
/// with the default VNC port 5900. Each result therefore always ends up listed.
@MainActor
@Observable
final class BonjourBrowser {
    enum State: Equatable {
        case idle
        case searching
        case permissionDenied
        case failed(String)
    }

    private(set) var hosts: [DiscoveredHost] = []
    private(set) var state: State = .idle

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolvers: [String: NWConnection] = [:]
    @ObservationIgnored private var resolved: [String: DiscoveredHost] = [:]
    /// Incremented on every start and stop so late callbacks from old sessions are ignored.
    @ObservationIgnored private var generation = 0

    /// kDNSServiceErr_PolicyDenied, reported when Local Network access is denied.
    private static let policyDeniedCode: Int32 = -65570

    // MARK: Lifecycle

    func start() {
        if browser != nil {
            switch state {
            case .permissionDenied, .failed:
                break // restart so a changed Settings choice is picked up
            default:
                return
            }
        }
        teardown()
        generation += 1
        let gen = generation

        let nwBrowser = NWBrowser(for: .bonjour(type: "_rfb._tcp", domain: "local."), using: NWParameters())
        nwBrowser.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                self?.handleBrowserState(newState, generation: gen)
            }
        }
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.handleResults(results, generation: gen)
            }
        }
        browser = nwBrowser
        state = .searching
        nwBrowser.start(queue: .main)
    }

    func stop() {
        teardown()
        generation += 1
        hosts = []
        state = .idle
    }

    private func teardown() {
        browser?.cancel()
        browser = nil
        for connection in resolvers.values {
            connection.cancel()
        }
        resolvers.removeAll()
        resolved.removeAll()
    }

    // MARK: Browser callbacks

    private func handleBrowserState(_ newState: NWBrowser.State, generation gen: Int) {
        guard gen == generation else { return }
        switch newState {
        case .ready:
            state = .searching
        case .waiting(let error):
            if Self.isPolicyDenied(error) {
                state = .permissionDenied
                hosts = []
            } else {
                state = .searching
            }
        case .failed(let error):
            if Self.isPolicyDenied(error) {
                state = .permissionDenied
            } else {
                state = .failed(error.localizedDescription)
            }
            hosts = []
        default:
            break
        }
    }

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error {
            return code == policyDeniedCode
        }
        return false
    }

    private func handleResults(_ results: Set<NWBrowser.Result>, generation gen: Int) {
        guard gen == generation else { return }
        var currentIDs = Set<String>()
        for result in results {
            guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
            let id = "\(name).\(type)\(domain)"
            currentIDs.insert(id)
            if resolved[id] == nil && resolvers[id] == nil {
                resolve(id: id, name: name, endpoint: result.endpoint, generation: gen)
            }
        }
        for id in Array(resolvers.keys) where !currentIDs.contains(id) {
            resolvers[id]?.cancel()
            resolvers[id] = nil
        }
        resolved = resolved.filter { currentIDs.contains($0.key) }
        publish()
    }

    // MARK: Resolution

    private func resolve(id: String, name: String, endpoint: NWEndpoint, generation gen: Int) {
        let parameters = NWParameters.tcp
        if let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        resolvers[id] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] connectionState in
            switch connectionState {
            case .ready:
                let remote = connection?.currentPath?.remoteEndpoint
                Task { @MainActor in
                    self?.finishResolve(id: id, name: name, remote: remote, generation: gen)
                }
            case .failed:
                Task { @MainActor in
                    self?.finishResolve(id: id, name: name, remote: nil, generation: gen)
                }
            default:
                break
            }
        }
        connection.start(queue: .main)

        // Timeout so a result that never resolves is still listed using the fallback name.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.finishResolve(id: id, name: name, remote: nil, generation: gen)
        }
    }

    private func finishResolve(id: String, name: String, remote: NWEndpoint?, generation gen: Int) {
        guard gen == generation, resolved[id] == nil, let connection = resolvers[id] else { return }
        connection.cancel()
        resolvers[id] = nil

        var host = Self.fallbackHost(for: name)
        var port = 5900
        if let remote, case .hostPort(let remoteHost, let remotePort) = remote {
            port = Int(remotePort.rawValue)
            if let literal = Self.hostString(remoteHost) {
                host = literal
            }
        }
        resolved[id] = DiscoveredHost(id: id, name: name, host: host, port: port)
        publish()
    }

    private func publish() {
        hosts = resolved.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func hostString(_ host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let address):
            return stripScope(address.debugDescription)
        case .name(let name, _):
            return stripScope(name)
        default:
            // IPv6 literals may carry an interface scope that VNC clients cannot use.
            return nil
        }
    }

    private static func stripScope(_ value: String) -> String {
        if let index = value.firstIndex(of: "%") {
            return String(value[value.startIndex..<index])
        }
        return value
    }

    private static func fallbackHost(for serviceName: String) -> String {
        var cleaned = serviceName
        for character in ["'", "\u{2019}"] {
            cleaned = cleaned.replacingOccurrences(of: character, with: "")
        }
        cleaned = cleaned.replacingOccurrences(of: " ", with: "-")
        return cleaned + ".local"
    }
}
