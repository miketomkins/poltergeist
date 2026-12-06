import Foundation
import Network

/// Why a connection attempt or session failed, in terms a person can act on.
public enum ConnectionFailureKind: Equatable, Sendable {
    /// Nothing is listening on that port (Screen Sharing off, or the wrong port).
    case refused
    /// The host never answered.
    case timedOut
    /// No route to the host or its network.
    case unreachable
    /// The name didn't resolve.
    case hostNotFound
    /// The other side dropped the connection.
    case closedByRemote
    /// Anything else; the message keeps the underlying detail.
    case other

    /// Classifies the first recognisable error in `errors` (outermost first, as unwrapped
    /// from the VNC engine's error chain).
    public static func classify(_ errors: [Error]) -> ConnectionFailureKind {
        for error in errors {
            if let kind = classify(error) { return kind }
        }
        return .other
    }

    static func classify(_ error: Error) -> ConnectionFailureKind? {
        if let nwError = error as? NWError {
            switch nwError {
            case .posix(let code): return classify(posix: code)
            case .dns: return .hostNotFound
            default: return nil
            }
        }
        if let posix = error as? POSIXError {
            return classify(posix: posix.code)
        }
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain, let code = POSIXErrorCode(rawValue: Int32(nsError.code)) {
            return classify(posix: code)
        }
        return nil
    }

    static func classify(posix code: POSIXErrorCode) -> ConnectionFailureKind? {
        switch code {
        case .ECONNREFUSED: return .refused
        case .ETIMEDOUT: return .timedOut
        case .ENETUNREACH, .EHOSTUNREACH, .ENETDOWN, .EHOSTDOWN, .EADDRNOTAVAIL: return .unreachable
        case .ECONNRESET, .EPIPE, .ECONNABORTED: return .closedByRemote
        default: return nil
        }
    }
}

/// One plain sentence for the failed-session screen. Raw error text appears only for
/// failures we can't classify.
public enum ConnectionFailureMessage {
    public static func text(for kind: ConnectionFailureKind, host: String, port: Int,
                            wasConnected: Bool, detail: String) -> String {
        if wasConnected {
            switch kind {
            case .closedByRemote, .refused:
                return "The remote computer ended the session."
            case .timedOut, .unreachable, .hostNotFound:
                return "The connection to \(host) was lost. Check your network and try again."
            case .other:
                return detail.isEmpty ? "The connection was lost." : "The connection was lost. \(detail)"
            }
        }
        switch kind {
        case .refused:
            return "Screen Sharing isn’t answering on port \(port). Check that it’s turned on and the port is right."
        case .timedOut:
            return "\(host) didn’t respond. Check the address, and that you’re on the same network or Tailscale."
        case .unreachable:
            return "Couldn’t reach \(host). Check that you’re on the same network or Tailscale."
        case .hostNotFound:
            return "Couldn’t find \(host). Check the name, or use its IP address."
        case .closedByRemote:
            return "\(host) closed the connection before it was ready."
        case .other:
            return detail.isEmpty ? "Couldn’t connect to \(host)." : "Couldn’t connect to \(host). \(detail)"
        }
    }
}
