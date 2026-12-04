import SwiftUI
import UIKit
import PoltergeistCore

/// Which toolbar the session shows. Stored in user defaults so the choice sticks.
enum SessionToolbarStyle: String {
    case floating
    case docked

    static let storageKey = "sessionToolbarStyle"
}

/// Floating control: a small puck that can be dragged anywhere over the remote screen.
/// Tapping it opens a ring of actions around it; tapping it again closes the ring.
struct RadialToolbar: View {
    @Bindable var session: RemoteSession
    let onDisconnect: () -> Void
    let onDock: () -> Void

    @State private var isExpanded = false
    @State private var center: CGPoint?
    @State private var dragOrigin: CGPoint?
    @State private var showsModifiers = false
    @State private var showsKeys = false

    private let puckSize: CGFloat = 56
    private let ringRadius: CGFloat = 92
    private let itemSize: CGFloat = 46

    private var outerRadius: CGFloat { ringRadius + itemSize / 2 + 10 }
    private var innerRadius: CGFloat { ringRadius - itemSize / 2 - 10 }

    private enum RingAction: String, CaseIterable {
        case keyboard, modifiers, keys, controlMode, fit, dock, disconnect
    }

    private var actions: [RingAction] {
        session.isObserveOnly ? [.fit, .dock, .disconnect] : RingAction.allCases
    }

    var body: some View {
        GeometryReader { proxy in
            let position = clampedCenter(in: proxy.size)
            ZStack {
                if isExpanded {
                    ring
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
                puck(current: position)
            }
            .frame(width: outerRadius * 2, height: outerRadius * 2)
            .position(position)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isExpanded)
        }
    }

    // MARK: - Puck

    private func puck(current: CGPoint) -> some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.12))
            Circle()
                .strokeBorder(Color.accentColor.opacity(isExpanded ? 0.9 : 0.5), lineWidth: 1.5)
            puckLabel
        }
        .frame(width: puckSize, height: puckSize)
        .opacity(isExpanded ? 1 : 0.7)
        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
        .contentShape(Circle())
        .onTapGesture {
            isExpanded.toggle()
        }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    let origin = dragOrigin ?? current
                    if dragOrigin == nil {
                        dragOrigin = origin
                    }
                    center = CGPoint(x: origin.x + value.translation.width,
                                     y: origin.y + value.translation.height)
                }
                .onEnded { _ in
                    dragOrigin = nil
                }
        )
        .accessibilityElement()
        .accessibilityLabel(Text(isExpanded ? "Hide controls" : "Show controls"))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var puckLabel: some View {
        let active = session.modifiers.active
        if !active.isEmpty {
            Text(active.map { $0.symbol }.joined())
                .font(.system(size: active.count > 2 ? 13 : 17, weight: .bold))
                .foregroundStyle(Color.accentColor)
        } else {
            Image(systemName: isExpanded ? "xmark" : "circle.grid.cross")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Ring

    private var ring: some View {
        ZStack {
            Circle()
                .strokeBorder(Color(white: 0.12).opacity(0.94), lineWidth: outerRadius - innerRadius)
                .frame(width: outerRadius * 2, height: outerRadius * 2)
                .contentShape(RingShape(innerRadius: innerRadius), eoFill: true)
                .onTapGesture { }
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                let angle = -Double.pi / 2 + (2 * Double.pi) * Double(index) / Double(actions.count)
                itemButton(action)
                    .offset(x: ringRadius * CGFloat(cos(angle)), y: ringRadius * CGFloat(sin(angle)))
            }
        }
    }

    @ViewBuilder
    private func itemButton(_ action: RingAction) -> some View {
        switch action {
        case .keyboard:
            ringButton(systemImage: session.isKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard",
                       label: session.isKeyboardVisible ? "Hide keyboard" : "Show keyboard",
                       isActive: session.isKeyboardVisible) {
                session.isKeyboardVisible.toggle()
            }
        case .modifiers:
            ringButton(systemImage: "command",
                       label: "Modifier keys",
                       isActive: !session.modifiers.active.isEmpty) {
                showsModifiers = true
            }
            .popover(isPresented: $showsModifiers) {
                ModifierPanel(session: session)
                    .presentationCompactAdaptation(.popover)
            }
        case .keys:
            ringButton(systemImage: "escape", label: "Special keys", isActive: false) {
                showsKeys = true
            }
            .popover(isPresented: $showsKeys) {
                KeyPanel(session: session)
                    .presentationCompactAdaptation(.popover)
            }
        case .controlMode:
            ringButton(systemImage: session.controlMode == .touch ? "hand.tap" : "rectangle.and.hand.point.up.left",
                       label: session.controlMode == .touch ? "Switch to Trackpad Mode" : "Switch to Touch Mode",
                       isActive: false) {
                session.controlMode = session.controlMode == .touch ? .trackpad : .touch
            }
        case .fit:
            ringButton(systemImage: "arrow.down.right.and.arrow.up.left", label: "Fit to screen", isActive: false) {
                session.requestFit()
            }
        case .dock:
            ringButton(systemImage: "dock.rectangle", label: "Use docked toolbar", isActive: false) {
                onDock()
            }
        case .disconnect:
            ringButton(systemImage: "xmark.circle", label: "Disconnect", isActive: false, tint: .red) {
                onDisconnect()
            }
        }
    }

    private func ringButton(systemImage: String,
                            label: String,
                            isActive: Bool,
                            tint: Color = .white,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(isActive ? Color.accentColor : tint)
                .frame(width: itemSize, height: itemSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    // MARK: - Placement

    /// Keeps the control on screen. While the ring is open the whole ring has to fit, so the
    /// centre is pulled further in from the edges.
    private func clampedCenter(in size: CGSize) -> CGPoint {
        let margin = isExpanded ? outerRadius + 4 : puckSize / 2 + 8
        let fallback = CGPoint(x: size.width - puckSize / 2 - 16, y: size.height - puckSize / 2 - 48)
        let wanted = center ?? fallback
        let maxX = max(margin, size.width - margin)
        let maxY = max(margin, size.height - margin)
        return CGPoint(x: min(max(wanted.x, margin), maxX),
                       y: min(max(wanted.y, margin), maxY))
    }
}

/// A circle with a hole, used so touches in the middle of the ring fall through to the puck
/// and touches on the band do not reach the remote screen.
private struct RingShape: Shape {
    let innerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        let hole = CGRect(x: rect.midX - innerRadius,
                          y: rect.midY - innerRadius,
                          width: innerRadius * 2,
                          height: innerRadius * 2)
        path.addEllipse(in: hole)
        return path
    }
}

// MARK: - Panels

private struct ModifierPanel: View {
    @Bindable var session: RemoteSession

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(ModifierKey.allCases, id: \.self) { key in
                    ModifierKeyButton(key: key, latch: session.modifiers.latch(for: key)) {
                        session.modifiers.tap(key)
                    }
                }
            }
            Text("Tap for the next key. Tap again to lock.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
    }
}

private struct KeyPanel: View {
    @Bindable var session: RemoteSession

    private let columns = Array(repeating: GridItem(.fixed(44), spacing: 6), count: 6)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(ToolbarKey.allCases, id: \.self) { key in
                Button {
                    session.keyTap(key.keysym)
                } label: {
                    ToolbarKeyLabel(key: key)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(KeyCapButtonStyle(isHighlighted: false))
                .accessibilityLabel(Text(key.label))
            }
        }
        .padding(14)
    }
}
