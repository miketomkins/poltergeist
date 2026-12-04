import SwiftUI
import UIKit
import PoltergeistCore

/// Docked bar at the bottom of a session: modifier keys, special keys, keyboard toggle,
/// paste to remote and the actions menu.
struct SessionToolbar: View {
    @Bindable var session: RemoteSession
    let onDisconnect: () -> Void
    let onFloat: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if session.isObserveOnly {
                    Label("View only", systemImage: "eye")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                    Spacer(minLength: 0)
                } else {
                    modifierKeys
                    Divider().frame(height: 24)
                    specialKeys
                    keyboardButton
                    pasteButton
                }
                actionsMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }

    // MARK: - Modifiers

    private var modifierKeys: some View {
        HStack(spacing: 4) {
            ForEach(ModifierKey.allCases, id: \.self) { key in
                ModifierKeyButton(key: key, latch: session.modifiers.latch(for: key)) {
                    session.modifiers.tap(key)
                }
            }
        }
    }

    // MARK: - Special keys

    private var specialKeys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(ToolbarKey.allCases, id: \.self) { key in
                    Button {
                        session.keyTap(key.keysym)
                    } label: {
                        ToolbarKeyLabel(key: key)
                    }
                    .buttonStyle(KeyCapButtonStyle(isHighlighted: false))
                    .accessibilityLabel(Text(key.label))
                }
            }
            .padding(.vertical, 2)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Keyboard and clipboard

    private var keyboardButton: some View {
        Button {
            session.isKeyboardVisible.toggle()
        } label: {
            Image(systemName: session.isKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard")
                .frame(minWidth: 30, minHeight: 30)
        }
        .buttonStyle(KeyCapButtonStyle(isHighlighted: session.isKeyboardVisible))
        .accessibilityLabel(Text(session.isKeyboardVisible ? "Hide keyboard" : "Show keyboard"))
    }

    private var pasteButton: some View {
        // PasteButton reads the local clipboard without the system paste permission alert.
        PasteButton(payloadType: String.self) { strings in
            let text = strings.joined(separator: "\n")
            Task { @MainActor in
                session.sendClipboard(text)
            }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.roundedRectangle)
        .controlSize(.small)
        .tint(Color.gray)
        .accessibilityLabel(Text("Paste to remote clipboard"))
    }

    // MARK: - Actions

    private var actionsMenu: some View {
        Menu {
            Picker("Control", selection: $session.controlMode) {
                Label("Touch", systemImage: "hand.tap").tag(ControlMode.touch)
                Label("Trackpad", systemImage: "rectangle.and.hand.point.up.left").tag(ControlMode.trackpad)
            }
            .disabled(session.isObserveOnly)

            Button {
                session.requestFit()
            } label: {
                Label("Fit to Screen", systemImage: "arrow.down.right.and.arrow.up.left")
            }

            Button {
                onFloat()
            } label: {
                Label("Floating Controls", systemImage: "circle.grid.cross")
            }

            if let text = session.remoteClipboardText {
                Section("Remote clipboard") {
                    Text(text.count > 60 ? String(text.prefix(60)) + "..." : text)
                }
            }

            Divider()

            Button(role: .destructive) {
                onDisconnect()
            } label: {
                Label("Disconnect", systemImage: "xmark.circle")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(Text("Actions"))
    }
}

// MARK: - Pieces

struct ModifierKeyButton: View {
    let key: ModifierKey
    let latch: ModifierState.Latch
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(key.symbol)
                .font(.system(size: 17, weight: isActive ? .bold : .regular))
                .underline(isLocked)
                .frame(minWidth: 30, minHeight: 30)
        }
        .buttonStyle(KeyCapButtonStyle(isHighlighted: isActive))
        .accessibilityLabel(Text(accessibilityName))
        .accessibilityValue(Text(accessibilityState))
    }

    private var isActive: Bool {
        switch latch {
        case .off: return false
        case .once, .locked: return true
        }
    }

    private var isLocked: Bool {
        switch latch {
        case .locked: return true
        case .off, .once: return false
        }
    }

    private var accessibilityName: String {
        switch key {
        case .shift: return "Shift"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        }
    }

    private var accessibilityState: String {
        switch latch {
        case .off: return "Off"
        case .once: return "Next key"
        case .locked: return "Locked"
        }
    }
}

struct ToolbarKeyLabel: View {
    let key: ToolbarKey

    var body: some View {
        Group {
            if let systemImage = key.systemImage {
                Image(systemName: systemImage)
            } else {
                Text(key.label)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
            }
        }
        .frame(minWidth: 30, minHeight: 30)
    }
}

struct KeyCapButtonStyle: ButtonStyle {
    let isHighlighted: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 4)
            .foregroundStyle(isHighlighted ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHighlighted ? Color.accentColor : Color(uiColor: .tertiarySystemFill))
            )
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}
