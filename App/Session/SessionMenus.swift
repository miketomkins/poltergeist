import SwiftUI
import UIKit
import PoltergeistCore

/// Contents of the session Options menu, shared by the floating ring and the docked bar.
/// Close Connection is the last, destructive item.
struct SessionOptionsMenuContent: View {
    @Bindable var session: RemoteSession
    let toolbarStyle: SessionToolbarStyle
    let onToolbarStyle: (SessionToolbarStyle) -> Void
    let onDisconnect: () -> Void
    var onAction: () -> Void = {}

    var body: some View {
        if session.canUseClipboard {
            Section("Clipboard") {
                Button {
                    onAction()
                    if let text = UIPasteboard.general.string {
                        session.sendClipboard(text)
                    }
                } label: {
                    Label("Send Clipboard to Mac", systemImage: "doc.on.clipboard")
                }
                if let text = session.remoteClipboardText {
                    Button {
                        onAction()
                        UIPasteboard.general.string = text
                    } label: {
                        Label("Copy \"\(Self.preview(text))\"", systemImage: "arrow.down.doc")
                    }
                }
            }
        }

        if !session.isObserveOnly {
            Picker(selection: binding(\.controlMode)) {
                Label("Touch", systemImage: "hand.tap").tag(ControlMode.touch)
                Label("Trackpad", systemImage: "rectangle.and.hand.point.up.left").tag(ControlMode.trackpad)
            } label: {
                Label("Cursor Mode", systemImage: "cursorarrow")
            }
            .pickerStyle(.menu)

            Menu {
                Toggle("Scroll Momentum", isOn: binding(\.scrollMomentum))
                if session.controlMode == .trackpad {
                    Toggle("Pointer Acceleration", isOn: binding(\.pointerAcceleration))
                }
            } label: {
                Label("Input Settings", systemImage: "hand.draw")
            }
        }

        Menu {
            ForEach(SessionScaling.allCases, id: \.self) { scaling in
                Button {
                    onAction()
                    session.requestScaling(scaling)
                } label: {
                    Label(scaling.title, systemImage: scaling.systemImage)
                }
            }
        } label: {
            Label("Scaling", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
        }

        Picker(selection: interactionBinding) {
            Label("Control", systemImage: "hand.point.up.left").tag(false)
            Label("Observe", systemImage: "eye").tag(true)
        } label: {
            Label("Interaction Mode", systemImage: session.isObserveOnly ? "eye" : "hand.point.up.left")
        }
        .pickerStyle(.menu)
        .disabled(!session.canTakeControl)

        Picker(selection: Binding(get: { toolbarStyle }, set: { onAction(); onToolbarStyle($0) })) {
            Label("Floating Ring", systemImage: "circle.circle").tag(SessionToolbarStyle.floating)
            Label("Docked Bar", systemImage: "dock.rectangle").tag(SessionToolbarStyle.docked)
        } label: {
            Label("Toolbar Style", systemImage: "slider.horizontal.below.rectangle")
        }
        .pickerStyle(.menu)

        Divider()

        Button(role: .destructive) {
            onDisconnect()
        } label: {
            Label("Close Connection", systemImage: "xmark.circle")
        }
    }

    private var interactionBinding: Binding<Bool> {
        Binding(get: { session.isObserveOnly }, set: { onAction(); session.isObserveOnly = $0 })
    }

    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<RemoteSession, Value>) -> Binding<Value> {
        Binding(get: { session[keyPath: keyPath] }, set: { onAction(); session[keyPath: keyPath] = $0 })
    }

    private static func preview(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.count > 24 ? String(line.prefix(24)) + "…" : line
    }
}

/// Contents of the Shortcuts menu: special keys, function keys and common macOS shortcuts.
struct SessionShortcutsMenuContent: View {
    let session: RemoteSession
    var onAction: () -> Void = {}

    private let navigationKeys: [ToolbarKey] = [.escape, .tab, .up, .down, .left, .right,
                                                .home, .end, .pageUp, .pageDown, .forwardDelete]
    private let functionKeys: [ToolbarKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]

    var body: some View {
        Section("macOS") {
            ForEach(SystemShortcut.allCases, id: \.self) { shortcut in
                Button {
                    onAction()
                    session.sendShortcut(shortcut)
                } label: {
                    Label("\(shortcut.title)  \(shortcut.keyLabel)", systemImage: shortcut.systemImage)
                }
            }
        }
        Menu {
            ForEach(navigationKeys, id: \.self) { key in
                keyButton(key)
            }
        } label: {
            Label("Keys", systemImage: "keyboard")
        }
        Menu {
            ForEach(functionKeys, id: \.self) { key in
                keyButton(key)
            }
        } label: {
            Label("Function Keys", systemImage: "f.cursive")
        }
    }

    private func keyButton(_ key: ToolbarKey) -> some View {
        Button {
            onAction()
            session.keyTap(key.keysym)
        } label: {
            if let systemImage = key.systemImage {
                Label(key.spokenName, systemImage: systemImage)
            } else {
                Text(key.spokenName)
            }
        }
    }
}

extension ToolbarKey {
    /// Menu and VoiceOver name, for example "Page Up".
    var spokenName: String {
        switch self {
        case .escape: return "Escape"
        case .tab: return "Tab"
        case .up: return "Up Arrow"
        case .down: return "Down Arrow"
        case .left: return "Left Arrow"
        case .right: return "Right Arrow"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        case .forwardDelete: return "Forward Delete"
        default: return label
        }
    }
}
