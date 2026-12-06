import Foundation

/// What to do with a saved password, given the addresses the saved host had at the last
/// successful connection and the addresses it resolves to now.
public enum AddressTrustDecision: Equatable, Sendable {
    /// Nothing to compare against yet, or the host still answers at a known address.
    case sendSavedPassword
    /// The address changed (or couldn't be checked): ask before sending the saved password.
    /// `current` is nil when the host couldn't be resolved.
    case ask(previous: [String], current: [String]?)
}

/// Address-change check for saved passwords (#29).
///
/// RFB has no server identity, so the saved password is tied to the saved host rather than to
/// a machine. The app remembers which numeric addresses the host resolved to at the last
/// successful connection and asks before sending the saved password when none of them match.
/// This is a tripwire for DHCP drift and stale entries, not identity pinning: an IP-literal
/// host never "changes", and a different machine taking over a known address isn't detected.
public enum AddressTrust {
    /// Upper bound on remembered addresses per screen.
    public static let maximumStoredAddresses = 8

    public static func decision(known: [String], resolved: [String]?) -> AddressTrustDecision {
        let knownSet = Set(normalized(known))
        // Trust on first use: nothing remembered yet (new screen, or a library from before 0.7).
        guard !knownSet.isEmpty else { return .sendSavedPassword }
        let current = normalized(resolved ?? [])
        guard !current.isEmpty else {
            return .ask(previous: normalized(known), current: nil)
        }
        // Any overlap counts as the same Mac: hosts often have several addresses (IPv4 plus
        // IPv6, LAN plus tailnet) and not every lookup returns all of them.
        if current.contains(where: knownSet.contains) {
            return .sendSavedPassword
        }
        return .ask(previous: normalized(known), current: current)
    }

    /// Lowercased, trimmed, de-duplicated (first occurrence wins) and capped.
    public static func normalized(_ addresses: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in addresses {
            let address = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !address.isEmpty, seen.insert(address).inserted else { continue }
            result.append(address)
            if result.count == maximumStoredAddresses { break }
        }
        return result
    }

    /// Short human description of an address list: "a", "a and b", "a and N more".
    public static func describe(_ addresses: [String]?) -> String? {
        guard let addresses, let first = addresses.first else { return nil }
        switch addresses.count {
        case 1: return first
        case 2: return "\(first) and \(addresses[1])"
        default: return "\(first) and \(addresses.count - 1) more"
        }
    }

    /// Alert body shown before the saved password is sent to a changed address.
    public static func changeMessage(screenName: String, previous: [String], current: [String]?,
                                     computer: String = "Mac") -> String {
        let was = describe(previous) ?? "an unknown address"
        let advice = "Only send the saved password if you trust this \(computer)."
        if let now = describe(current) {
            return "\(screenName) was at \(was) and is now at \(now). \(advice)"
        }
        return "\(screenName) was at \(was), and its current address couldn't be checked. \(advice)"
    }
}

/// Resolves a host name to numeric addresses.
public protocol HostResolving: Sendable {
    /// Numeric addresses for `host`, or nil when it can't be resolved within `timeout` seconds.
    func resolve(host: String, port: Int, timeout: TimeInterval) async -> [String]?
}

/// `getaddrinfo`-based resolver. The lookup runs on a background queue; when it takes longer
/// than the timeout the caller gets nil and the lookup finishes (and is discarded) on its own.
public struct SystemHostResolver: HostResolving {
    public init() {}

    public func resolve(host: String, port: Int, timeout: TimeInterval) async -> [String]? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<[String]?, Never>) in
            let once = ResumeOnce(continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                once.resume(Self.lookup(trimmed, port: port))
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0, timeout)) {
                once.resume(nil)
            }
        }
    }

    static func lookup(_ host: String, port: Int) -> [String]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &result) == 0, let first = result else {
            return nil
        }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if let sockaddr = info.pointee.ai_addr {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sockaddr, info.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    addresses.append(String(cString: buffer))
                }
            }
            cursor = info.pointee.ai_next
        }
        let normalized = AddressTrust.normalized(addresses)
        return normalized.isEmpty ? nil : normalized
    }
}

/// Resumes a continuation exactly once from whichever path finishes first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[String]?, Never>?

    init(_ continuation: CheckedContinuation<[String]?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: [String]?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
