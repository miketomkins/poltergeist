// macOS 14+. Draw only our own test content. No Accessibility permission or input injection.
import AppKit
import QuartzCore

final class Target: NSView {
    var alternate = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        alternate.toggle()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        (alternate ? NSColor.systemOrange : NSColor.systemBlue).setFill()
        bounds.fill()
        NSColor.white.setFill()
        for x in stride(from: CGFloat(0), to: bounds.width, by: 48) {
            NSRect(x: x, y: 0, width: 5, height: bounds.height).fill()
        }
        NSRect(x: 0, y: bounds.midY - 5, width: bounds.width, height: 10).fill()
    }
}

@MainActor
final class Fixture: NSObject {
    let target = Target()
    let window: NSWindow
    let width: CGFloat
    let travel: CGFloat
    let origin: NSPoint
    var link: CADisplayLink?
    var start: Double?
    var lastStep = -1
    var moves = 0

    init(screen: NSScreen, mode: String) {
        let area = screen.visibleFrame
        let scale = screen.backingScaleFactor
        let small = mode == "small"
        width = min((small ? 300 : 1200) / scale, area.width * 0.8)
        let height = min((small ? 300 : 800) / scale, area.height * 0.9)
        travel = area.width - width
        origin = NSPoint(x: area.minX, y: area.midY - height / 2)
        window = NSWindow(contentRect: NSRect(x: area.midX - width / 2, y: origin.y,
                                              width: width, height: height),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.contentView = target
        window.hasShadow = false
        window.orderFrontRegardless()
        if mode != "tap" {
            let display = target.displayLink(target: self, selector: #selector(step(_:)))
            link = display
            display.add(to: .main, forMode: .common)
        }
    }

    @objc func step(_ display: CADisplayLink) {
        if start == nil { start = display.timestamp }
        guard let start else { return }
        let elapsed = display.timestamp - start
        if elapsed >= 30 {
            print("PG_FIXTURE seconds=\(elapsed) moves=\(moves) moves_per_second=\(Double(moves) / elapsed)")
            display.invalidate()
            NSApp.terminate(nil)
            return
        }
        let index = Int((elapsed * 60).rounded())
        guard index != lastStep else { return }
        lastStep = index
        moves += 1
        let fraction = (1 - cos(elapsed * Double.pi)) / 2
        window.setFrameOrigin(NSPoint(x: origin.x + fraction * travel, y: origin.y))
    }
}

guard CommandLine.arguments.count == 2, let mode = CommandLine.arguments.last,
      ["drag", "small", "tap"].contains(mode) else {
    print("Usage: motion_fixture drag|small|tap")
    exit(2)
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    guard let screen = NSScreen.main else { exit(1) }
    app.setActivationPolicy(.regular)
    let menu = NSMenu()
    let item = menu.addItem(withTitle: "Fixture", action: nil, keyEquivalent: "")
    item.submenu = NSMenu()
    item.submenu?.addItem(withTitle: "Quit Fixture", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    app.mainMenu = menu
    let fixture = Fixture(screen: screen, mode: mode)
    app.activate()
    withExtendedLifetime(fixture) { app.run() }
}
