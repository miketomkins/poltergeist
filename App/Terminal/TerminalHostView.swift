import SwiftUI
import UIKit
import SwiftTerm
import PoltergeistCore

/// The SwiftTerm terminal view, wired to a `TerminalSession`: typed bytes go to SSH, output
/// from SSH is fed back, and size changes become SSH window-change requests.
struct TerminalHostView: UIViewRepresentable {
    let session: TerminalSession
    @Binding var fontSize: Double

    static let fontRange: ClosedRange<Double> = 9...28

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, fontSize: $fontSize)
    }

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero, font: Self.font(fontSize))
        view.terminalDelegate = context.coordinator
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        view.keyboardAppearance = .dark
        view.optionAsMetaKey = true
        view.accessibilityIdentifier = AXID.Terminal.view
        view.inputAccessoryView = TerminalKeyBar(terminal: view)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.pinched(_:)))
        view.addGestureRecognizer(pinch)

        context.coordinator.view = view
        session.output = { [weak view] bytes in
            view?.feed(byteArray: bytes[...])
        }
        return view
    }

    func updateUIView(_ view: TerminalView, context: Context) {
        let wanted = Self.font(fontSize)
        if view.font.pointSize != wanted.pointSize {
            view.font = wanted
        }
        context.coordinator.updateFocus(connected: session.isConnected)
    }

    static func dismantleUIView(_ view: TerminalView, coordinator: Coordinator) {
        coordinator.session.output = nil
        _ = view.resignFirstResponder()
    }

    static func font(_ size: Double) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: CGFloat(size.clamped(to: fontRange)), weight: .regular)
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        let session: TerminalSession
        var fontSize: Binding<Double>
        weak var view: TerminalView?
        private var wasConnected = false
        private var pinchStart: Double = 13

        init(session: TerminalSession, fontSize: Binding<Double>) {
            self.session = session
            self.fontSize = fontSize
        }

        /// Shows the keyboard when the shell starts; hides it when the session ends.
        func updateFocus(connected: Bool) {
            guard connected != wasConnected, let view else { return }
            wasConnected = connected
            if connected {
                if let terminal = Optional(view.getTerminal()) {
                    session.resize(columns: terminal.cols, rows: terminal.rows)
                }
                _ = view.becomeFirstResponder()
            } else {
                _ = view.resignFirstResponder()
            }
        }

        @objc func pinched(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                pinchStart = fontSize.wrappedValue
            case .changed:
                let size = (pinchStart * Double(gesture.scale)).rounded().clamped(to: TerminalHostView.fontRange)
                if size != fontSize.wrappedValue { fontSize.wrappedValue = size }
            default:
                break
            }
        }

        // MARK: TerminalViewDelegate

        nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
            let bytes = Array(data)
            MainActor.assumeIsolated { session.send(bytes) }
        }

        nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            MainActor.assumeIsolated { session.resize(columns: newCols, rows: newRows) }
        }

        nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
        nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        nonisolated func scrolled(source: TerminalView, position: Double) {}
        nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        nonisolated func bell(source: TerminalView) {}
        // The remote side may not write the clipboard (OSC 52); copying is the user's choice.
        nonisolated func clipboardCopy(source: TerminalView, content: Data) {}
        nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

/// The accessory bar above the keyboard: esc, a sticky ctrl, tab, arrows (repeating while
/// held), a few symbols that are awkward on the iOS keyboard, and a hide-keyboard key.
final class TerminalKeyBar: UIInputView {
    private weak var terminal: TerminalView?
    private let ctrlButton = UIButton(type: .system)
    private var repeatTimer: Timer?
    private var observer: NSObjectProtocol?

    init(terminal: TerminalView) {
        self.terminal = terminal
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        build()
        observer = NotificationCenter.default.addObserver(
            forName: .terminalViewControlModifierReset, object: terminal, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCtrl() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 44)
    }

    private func build() {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Centred when the keys fit; scrolls when they don't (narrow phones).
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
            stack.centerXAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerXAnchor),
            scroll.contentLayoutGuide.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
            {
                let snug = scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: 12)
                snug.priority = .defaultLow
                return snug
            }(),
            scroll.contentLayoutGuide.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            stack.centerYAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 34),
        ])

        stack.addArrangedSubview(keyButton(.escape))
        configure(ctrlButton, title: "ctrl", name: "Control", id: AXID.Terminal.ctrl, width: Self.wordKeyWidth)
        ctrlButton.addTarget(self, action: #selector(toggleCtrl), for: .touchUpInside)
        stack.addArrangedSubview(ctrlButton)
        for key in TerminalKey.barOrder {
            stack.addArrangedSubview(keyButton(key))
        }
        let hide = UIButton(type: .system)
        configure(hide, title: nil, name: "Hide Keyboard", id: AXID.Terminal.hideKeyboard, width: 38)
        var hideConfig = hide.configuration ?? .gray()
        hideConfig.image = UIImage(systemName: "keyboard.chevron.compact.down",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        hide.configuration = hideConfig
        hide.addTarget(self, action: #selector(hideKeyboard), for: .touchUpInside)
        stack.addArrangedSubview(hide)
        updateCtrl()
    }

    private func keyButton(_ key: TerminalKey) -> UIButton {
        let button = KeyButton(type: .system)
        button.key = key
        let isWord = key == .escape || key == .tab
        configure(button, title: key.title, name: key.accessibilityName, id: AXID.Terminal.key(key.rawValue),
                  width: isWord ? Self.wordKeyWidth : Self.symbolKeyWidth)
        if key.repeats {
            button.addTarget(self, action: #selector(keyDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(keyUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        } else {
            button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        }
        return button
    }

    /// Sized so all twelve keys fit a 6.1" phone in portrait (about 385 pt); narrower
    /// screens scroll the bar.
    static let wordKeyWidth: CGFloat = 38
    static let symbolKeyWidth: CGFloat = 26

    private func configure(_ button: UIButton, title: String?, name: String, id: String, width: CGFloat) {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
        if let title {
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([
                .font: UIFont.systemFont(ofSize: 14, weight: .semibold)
            ]))
        }
        config.titleLineBreakMode = .byClipping
        config.baseForegroundColor = .label
        button.configuration = config
        button.accessibilityLabel = name
        button.accessibilityIdentifier = id
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func send(_ key: TerminalKey) {
        guard let terminal else { return }
        let bytes = key.bytes(applicationCursor: terminal.getTerminal().applicationCursor)
        terminal.send(bytes)
        // A sticky ctrl applies to typed letters only; bar keys clear it so it doesn't linger.
        if terminal.controlModifier { terminal.controlModifier = false }
        UIDevice.current.playInputClick()
    }

    @objc private func keyTapped(_ sender: KeyButton) {
        guard let key = sender.key else { return }
        send(key)
    }

    @objc private func keyDown(_ sender: KeyButton) {
        guard let key = sender.key else { return }
        send(key)
        repeatTimer?.invalidate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                    MainActor.assumeIsolated { self?.send(key) }
                }
            }
        }
    }

    @objc private func keyUp(_ sender: KeyButton) {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    @objc private func toggleCtrl() {
        guard let terminal else { return }
        terminal.controlModifier.toggle()
        updateCtrl()
    }

    @objc private func hideKeyboard() {
        _ = terminal?.resignFirstResponder()
    }

    private func updateCtrl() {
        let armed = terminal?.controlModifier ?? false
        var config = ctrlButton.configuration ?? .gray()
        config.baseBackgroundColor = armed ? .tintColor : nil
        config.baseForegroundColor = armed ? .black : .label
        ctrlButton.configuration = config
        ctrlButton.accessibilityValue = armed ? "On" : "Off"
        ctrlButton.accessibilityTraits = armed ? [.button, .selected] : .button
    }
}

/// A bar button that remembers which key it sends.
final class KeyButton: UIButton {
    var key: TerminalKey?
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
