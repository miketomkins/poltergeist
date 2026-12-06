import SwiftUI

/// How to get a Mac ready for Poltergeist. Opened from the empty library.
struct ScreenSharingHelpView: View {
    @Environment(\.dismiss) private var dismiss

    private let steps = [
        "On the Mac, open System Settings > General > Sharing.",
        "Turn on Screen Sharing.",
        "In Poltergeist, add the Mac by its name, IP address or Tailscale name.",
        "Sign in with the Mac account's short name and password.",
    ]

    var body: some View {
        IconRowPage {
            VStack(spacing: 8) {
                Image(systemName: "display")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Turn on Screen Sharing")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Poltergeist connects to the Screen Sharing that's already built into macOS.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)

            IconRowGroup {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { RowDivider() }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.footnote.bold())
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24, height: 24)
                            .background(Color.accentColor.opacity(0.16), in: Circle())
                            .accessibilityHidden(true)
                        Text(step)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1). \(step)")
                }
            } footer: {
                Text("Over Tailscale, use the Mac's MagicDNS name. Don't expose port 5900 to the internet.")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Color.clear.frame(width: 32, height: 32)
                Spacer()
                Text("Set Up Your Mac")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SheetCircleButton(kind: .close, accessibilityTitle: "Done") { dismiss() }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(Color(.systemGroupedBackground))
        }
    }
}
