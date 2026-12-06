import SwiftUI
import UIKit
import PoltergeistCore

/// Which toolbar the session shows. Stored in user defaults so the choice sticks.
enum SessionToolbarStyle: String {
    case floating
    case docked

    static let storageKey = "sessionToolbarStyle"
}

/// Floating session control: a ring that is always on screen. After a few idle seconds it
/// shrinks and dims; the first touch only wakes it. The main ring holds Keyboard, Modifiers,
/// Shortcuts and Options, with a move handle in the centre. Modifiers swap the ring in place
/// for modifier and editing keys, with a close button in the centre.
struct RadialToolbar: View {
    @Bindable var session: RemoteSession
    let onDisconnect: () -> Void
    let onDock: () -> Void

    @AppStorage(RingPlacement.storageKey) private var placementRaw = ""
    @State private var dragPoint: CGPoint?
    @State private var dragOrigin: CGPoint?
    @State private var isIdle = false
    @State private var idleTask: Task<Void, Never>?
    @State private var showsModifierRing = false

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ringRadius: CGFloat = 74
    private let itemSize: CGFloat = 44
    private let centerSize: CGFloat = 50
    private static let idleDelay: UInt64 = 4_000_000_000

    private var outerRadius: CGFloat { ringRadius + itemSize / 2 + 8 }
    private var innerRadius: CGFloat { ringRadius - itemSize / 2 - 8 }

    private static let defaultPlacement = RingPlacement(x: 1, y: 0.86)

    private var placement: RingPlacement {
        RingPlacement(storage: placementRaw) ?? Self.defaultPlacement
    }

    var body: some View {
        GeometryReader { proxy in
            let margin = outerRadius + 6
            let position = dragPoint.map { clamp($0, in: proxy.size, margin: margin) }
                ?? placement.point(in: proxy.size, margin: margin)
            ZStack {
                ring(position: position, container: proxy.size, margin: margin)
                    .scaleEffect(isIdle ? 0.5 : 1)
                    .opacity(isIdle ? 0.45 : 1)
                if isIdle {
                    // The first touch on a dimmed ring only wakes it. This catcher is a sibling,
                    // not an overlay: under the ring's scale and opacity SwiftUI stops
                    // hit-testing and touches would fall through to the remote screen.
                    Color.clear
                        .frame(width: outerRadius, height: outerRadius)
                        .contentShape(Circle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in poke() })
                        .accessibilityHidden(true)
                }
            }
            .frame(width: outerRadius * 2, height: outerRadius * 2)
            .position(position)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: isIdle)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: showsModifierRing)
        }
        .onAppear { poke() }
        .onDisappear { idleTask?.cancel() }
        .onChange(of: session.isObserveOnly) { _, observing in
            if observing { showsModifierRing = false }
            poke()
        }
        .onChange(of: voiceOverEnabled) { _, _ in poke() }
    }

    // MARK: - Ring

    private func ring(position: CGPoint, container: CGSize, margin: CGFloat) -> some View {
        ZStack {
            // Shadow on its own layer that ignores touches. A `.shadow` on the whole ring
            // flattens it and SwiftUI then lets every tap fall through to the remote screen.
            Circle()
                .strokeBorder(Color.black, lineWidth: outerRadius - innerRadius)
                .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                .opacity(0.6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Circle()
                .strokeBorder(Color(white: 0.11).opacity(0.92), lineWidth: outerRadius - innerRadius)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(RingShape(innerRadius: innerRadius), eoFill: true)
                .onTapGesture { poke() }
                .accessibilityHidden(true)

            let items = showsModifierRing ? modifierItems : mainItems
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(items.count)
                view(for: item)
                    .frame(width: itemSize, height: itemSize)
                    .offset(x: ringRadius * CGFloat(cos(angle)), y: ringRadius * CGFloat(sin(angle)))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }

            center(position: position, container: container, margin: margin)
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Items

    private enum Item: Hashable {
        case keyboard, modifiers, shortcuts, options
        case modifier(ModifierKey)
        case key(EditingKey)
    }

    /// Editing keys on the modifier ring.
    private enum EditingKey: CaseIterable {
        case tab, returnKey, delete, space

        var keysym: UInt32 {
            switch self {
            case .tab: return X11Keysym.tab
            case .returnKey: return X11Keysym.returnKey
            case .delete: return X11Keysym.backspace
            case .space: return 0x0020
            }
        }

        var systemImage: String {
            switch self {
            case .tab: return "arrow.right.to.line"
            case .returnKey: return "return"
            case .delete: return "delete.left"
            case .space: return "space"
            }
        }

        var name: String {
            switch self {
            case .tab: return "Tab"
            case .returnKey: return "Return"
            case .delete: return "Delete"
            case .space: return "Space"
            }
        }
    }

    private var mainItems: [Item] {
        session.isObserveOnly ? [.options] : [.keyboard, .modifiers, .shortcuts, .options]
    }

    private var modifierItems: [Item] {
        [.modifier(.control), .modifier(.option), .modifier(.command), .modifier(.shift),
         .key(.tab), .key(.returnKey), .key(.delete), .key(.space)]
    }

    @ViewBuilder
    private func view(for item: Item) -> some View {
        switch item {
        case .keyboard:
            ringButton(systemImage: session.isKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard",
                       label: session.isKeyboardVisible ? "Hide Keyboard" : "Show Keyboard",
                       isActive: session.isKeyboardVisible) {
                session.isKeyboardVisible.toggle()
            }
            .accessibilityIdentifier(AXID.Ring.keyboard)
        case .modifiers:
            ringButton(systemImage: "command",
                       label: "Modifier Keys",
                       isActive: !session.modifiers.active.isEmpty) {
                showsModifierRing = true
            }
            .accessibilityIdentifier(AXID.Ring.modifiers)
        case .shortcuts:
            Menu {
                SessionShortcutsMenuContent(session: session, onAction: poke)
            } label: {
                ringIcon("bolt", isActive: false)
            }
            .menuOrder(.fixed)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Shortcuts")
            .accessibilityIdentifier(AXID.Ring.shortcuts)
        case .options:
            Menu {
                SessionOptionsMenuContent(
                    session: session,
                    toolbarStyle: .floating,
                    onToolbarStyle: { style in if style == .docked { onDock() } },
                    onDisconnect: onDisconnect,
                    onAction: poke
                )
            } label: {
                ringIcon("ellipsis", isActive: false)
            }
            .menuOrder(.fixed)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Options")
            .accessibilityIdentifier(AXID.Ring.options)
        case .modifier(let key):
            modifierButton(key)
        case .key(let key):
            ringButton(systemImage: key.systemImage, label: key.name, isActive: false) {
                session.keyTap(key.keysym)
            }
            .accessibilityIdentifier(AXID.Ring.key(String(describing: key)))
        }
    }

    private func ringButton(systemImage: String, label: String, isActive: Bool,
                            action: @escaping () -> Void) -> some View {
        Button {
            poke()
            action()
        } label: {
            ringIcon(systemImage, isActive: isActive)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func ringIcon(_ systemImage: String, isActive: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(isActive ? Color.accentColor : Color.white)
            .frame(width: itemSize, height: itemSize)
            .background(isActive ? Color.accentColor.opacity(0.18) : Color.clear, in: Circle())
            .contentShape(Circle())
    }

    private func modifierButton(_ key: ModifierKey) -> some View {
        let latch = session.modifiers.latch(for: key)
        return Button {
            poke()
            session.modifiers.tap(key)
        } label: {
            Text(key.symbol)
                .font(.system(size: 20, weight: latch == .off ? .regular : .bold))
                .foregroundStyle(latch == .off ? Color.white : Color(white: 0.08))
                .frame(width: itemSize - 4, height: itemSize - 4)
                .background {
                    switch latch {
                    case .off: Circle().fill(Color.clear)
                    case .once: Circle().fill(Color.accentColor.opacity(0.75))
                    case .locked: Circle().fill(Color.accentColor)
                    }
                }
                .overlay {
                    if latch == .locked {
                        Circle().strokeBorder(Color.white, lineWidth: 2)
                    }
                }
                .frame(width: itemSize, height: itemSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(key.spokenName))
        .accessibilityValue(Text(latch.spokenState))
        .accessibilityIdentifier(AXID.Ring.modifier(String(describing: key)))
        .accessibilityHint(Text("Tap for the next key, tap again to lock, a third time to release."))
    }

    // MARK: - Centre

    @ViewBuilder
    private func center(position: CGPoint, container: CGSize, margin: CGFloat) -> some View {
        if showsModifierRing {
            Button {
                poke()
                showsModifierRing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: centerSize, height: centerSize)
                    .background(Color(white: 0.2), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Modifier Keys")
            .accessibilityIdentifier(AXID.Ring.closeModifiers)
        } else {
            moveHandle(position: position, container: container, margin: margin)
        }
    }

    private func moveHandle(position: CGPoint, container: CGSize, margin: CGFloat) -> some View {
        let active = session.modifiers.active
        return ZStack {
            Circle().fill(Color(white: 0.16))
            Circle().strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
            if active.isEmpty {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Text(active.map(\.symbol).joined())
                    .font(.system(size: active.count > 2 ? 12 : 16, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: centerSize, height: centerSize)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let origin = dragOrigin ?? position
                    if dragOrigin == nil {
                        dragOrigin = origin
                        idleTask?.cancel()
                    }
                    dragPoint = CGPoint(x: origin.x + value.translation.width,
                                        y: origin.y + value.translation.height)
                }
                .onEnded { _ in
                    if let dragPoint {
                        let settled = clamp(dragPoint, in: container, margin: margin)
                        placementRaw = RingPlacement(point: settled, in: container).storageValue
                    }
                    dragPoint = nil
                    dragOrigin = nil
                    poke()
                }
        )
        .accessibilityElement()
        .accessibilityLabel(Text(active.isEmpty ? "Move Controls"
                                 : "Move Controls. Active modifiers: \(active.map(\.spokenName).joined(separator: ", "))"))
        .accessibilityHint(Text("Drag to move the controls."))
        .accessibilityIdentifier(AXID.Ring.moveHandle)
    }

    // MARK: - Idle

    /// Any interaction: wake the ring and restart the idle timer.
    private func poke() {
        idleTask?.cancel()
        if isIdle { isIdle = false }
        guard !voiceOverEnabled else { return }
        idleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.idleDelay)
            guard !Task.isCancelled, dragOrigin == nil else { return }
            isIdle = true
        }
    }

    private func clamp(_ point: CGPoint, in size: CGSize, margin: CGFloat) -> CGPoint {
        RingPlacement(point: point, in: size).point(in: size, margin: margin)
    }
}

/// A circle with a hole, so touches on the band do not reach the remote screen while touches
/// in the middle reach the centre control.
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

extension ModifierKey {
    var spokenName: String {
        switch self {
        case .shift: return "Shift"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        }
    }
}

extension ModifierState.Latch {
    var spokenState: String {
        switch self {
        case .off: return "Off"
        case .once: return "Next key"
        case .locked: return "Locked"
        }
    }
}
