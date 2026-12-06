import SwiftUI
import UIKit

/// Shown while a session is being set up: the Mac's last frame (blurred and dimmed, or plain
/// black when there is none yet), a progress ring, the Mac's name, a one-line status and a
/// Cancel pill.
struct ConnectingOverlay: View {
    let screenName: String
    let status: String
    let thumbnail: UIImage?
    let onCancel: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 64

    var body: some View {
        ZStack {
            background
            VStack(spacing: 12) {
                ProgressRing()
                    .frame(width: ringSize, height: ringSize)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
                Text(screenName)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: status)
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 30)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 18)
                .accessibilityIdentifier(AXID.Session.connectingCancel)
            }
            .foregroundStyle(.white)
            .padding(32)
            .frame(maxWidth: 420)
            .accessibilityElement(children: .contain)
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var background: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .blur(radius: 24, opaque: true)
                .overlay(Color.black.opacity(0.55))
                .ignoresSafeArea()
                .accessibilityHidden(true)
        } else {
            Color.black.ignoresSafeArea()
        }
    }
}

/// An accent-coloured arc spinning on a faint track.
private struct ProgressRing: View {
    @State private var rotation: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let line = max(4, proxy.size.width * 0.08)
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: line)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(rotation - 90))
            }
            .padding(line / 2)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) {
                rotation = 360
            }
        }
    }
}

extension RemoteSession.State {
    /// One-line status for the connecting overlay; `nil` once the session is past setup.
    var connectingStatus: String? {
        switch self {
        case .idle, .connecting: return "Connecting…"
        case .authenticating: return "Waiting for authentication result…"
        case .connected, .failed, .disconnected: return nil
        }
    }
}
