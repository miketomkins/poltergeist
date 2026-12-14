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

/// Static synthetic desktop. Count only events delivered inside this view.
final class InputTarget: NSView {
    var hits = 0
    var misses = 0
    var vertical: CGFloat = 0
    var horizontal: CGFloat = 0
    var peak: CGFloat = 0
    var events = 0
    let goal: CGFloat = 12

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var target: CGRect {
        let x = bounds.width * (hits.isMultiple(of: 2) ? 0.1 : 0.9)
        let y = bounds.height * [0.5, 0.35, 0.65, 0.5][hits % 4]
        return CGRect(x: x - 16, y: y - 16, width: 32, height: 32)
    }

    override func mouseDown(with event: NSEvent) {
        if target.contains(convert(event.locationInWindow, from: nil)) {
            hits += 1
        } else {
            misses += 1
        }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        events += 1
        vertical += event.deltaY
        horizontal += event.deltaX
        peak = max(peak, abs(vertical))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.1, alpha: 1).setFill()
        bounds.fill()
        NSColor.systemMint.setFill()
        target.fill()
        let lines = [
            "Alternate targets      Hits  \(hits)      Misses  \(misses)",
            String(format: "Scroll to ±12     Y %+.1f     X %+.1f", Double(vertical), Double(horizontal)),
            String(format: "Peak overshoot %.1f     Events %d", Double(max(0, peak - goal)), events)
        ]
        for (i, line) in lines.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 20, y: bounds.height - 34 - CGFloat(i) * 25),
                                    withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .medium),
                                                     .foregroundColor: NSColor.white])
        }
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
        if mode == "input" {
            window.setFrame(area, display: false)
            window.contentView = InputTarget(frame: CGRect(origin: .zero, size: area.size))
        } else {
            window.contentView = target
        }
        window.hasShadow = false
        window.orderFrontRegardless()
        if mode == "drag" || mode == "small" {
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
      ["drag", "small", "tap", "input"].contains(mode) else {
    print("Usage: motion_fixture drag|small|tap|input")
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
