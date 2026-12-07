import SwiftUI
import PoltergeistCore

extension RemoteOS {
    /// SF Symbol used as the OS glyph in lists.
    var symbolName: String {
        switch self {
        case .mac: return "desktopcomputer"
        case .windows: return "display"
        case .linux: return "terminal"
        default: return "cpu"
        }
    }
}

enum AddressFormatter {
    /// "host:port", with IPv6 literals wrapped in brackets.
    static func hostAndPort(host: String, port: Int) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }

    /// Short relative description such as "2 hr. ago".
    static func relative(_ date: Date, now: Date = Date()) -> String {
        // The formatter says "in 0s" for a date a moment ago (or slightly ahead).
        if abs(now.timeIntervalSince(date)) < 60 {
            return "Just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// One saved screen in the library list.
struct ScreenRow: View {
    let screen: SavedScreen

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: screen.os.symbolName)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(screen.name)
                        .font(.body)
                        .lineLimit(1)
                    if screen.sshEnabled {
                        Image(systemName: "apple.terminal")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Terminal")
                    }
                }
                Text(AddressFormatter.hostAndPort(host: screen.host,
                                                  port: screen.screenEnabled ? screen.port : screen.sshPort))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let last = screen.lastConnectedAt {
                Text(AddressFormatter.relative(last))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

/// One Bonjour result in the Nearby section.
struct NearbyRow: View {
    let host: DiscoveredHost
    let onConnect: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onConnect) {
                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host.name)
                            .font(.body)
                            .lineLimit(1)
                        Text(AddressFormatter.hostAndPort(host: host.host, port: host.port))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .accessibilityIdentifier(AXID.Library.nearby(host.name))

            Button(action: onSave) {
                Image(systemName: "plus.circle")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Save \(host.name)")
            .accessibilityIdentifier(AXID.Library.saveNearby(host.name))
        }
    }
}
