import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import PoltergeistCore

/// Timestamp direct contact before UIKit arbitrates this recognizer's result.
/// A recognizer sees the end even when UIKit cancels delivery to the UIView.
private final class CanvasTapRecognizer: UITapGestureRecognizer {
    private var sampling = false

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.count == 1, touches.first?.type == .direct, event.allTouches?.count == 1 {
            sampling = true
            PerformanceProbe.fingerUp()
        }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        if sampling && (state == .cancelled || state == .failed) {
            PerformanceProbe.cancelTap()
        }
        sampling = false
        super.reset()
    }
}

/// SwiftUI wrapper around `FramebufferCanvasView`.
struct FramebufferView: UIViewRepresentable {
    let session: RemoteSession

    func makeUIView(context: Context) -> FramebufferCanvasView {
        FramebufferCanvasView(session: session)
    }

    func updateUIView(_ uiView: FramebufferCanvasView, context: Context) {
        uiView.apply(controlMode: session.controlMode, observeOnly: session.isObserveOnly,
                     keyboardVisible: session.isKeyboardVisible,
                     framebufferSize: session.framebufferSize,
                     displayRegion: session.displayRegion, followsCursor: session.followsCursor,
                     adaptiveResolution: session.adaptiveResolution, scalingRequest: session.scalingRequest)
    }

    static func dismantleUIView(_ uiView: FramebufferCanvasView, coordinator: ()) {
        uiView.tearDown()
    }
}

/// Draws the remote framebuffer and turns touches, pointer, scroll and key events into
/// remote input. It is also the first responder for hardware keys and, through `UIKeyInput`,
/// for the on-screen keyboard.
final class FramebufferCanvasView: UIView, UIKeyInput, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
    private let session: RemoteSession

    private let contentLayer = CALayer()
    private let cursorLayer = CALayer()
    private let indicatorLayer = CAShapeLayer()

    // The viewport is local to the displayed pixels. Pointer events and the trackpad
    // cursor always use the whole desktop's coordinates, including during a drag.
    private var framebufferSize = CGSize.zero
    private var displayRegion = CGRect.zero
    private var followsCursor = false
    private let adaptiveRenderer = AdaptiveRenderer()
    private var adaptiveResolution = false
    private var viewport: ViewportTransform?
    private var trackpadCursor: TrackpadCursor?
    private var controlMode: ControlMode
    private var observeOnly: Bool
    private var softKeyboardVisible = false
    private var lastScalingRequestID = 0
    private var isTornDown = false
    private let hiddenInputView = UIView(frame: .zero)
    private var pointerInteraction: UIPointerInteraction?

    // Gesture recognizers
    private let touchTap = CanvasTapRecognizer()
    private let touchLongPress = UILongPressGestureRecognizer()
    private let touchDrag = UIPanGestureRecognizer()
    private let trackpadTap = CanvasTapRecognizer()
    private let trackpadMove = UIPanGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()
    private let twoFingerPan = UIPanGestureRecognizer()
    private let threeFingerPan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    private let secondaryClick = UITapGestureRecognizer()
    private let pointerScroll = UIPanGestureRecognizer()

    // Gesture state
    private var lastTouchWasIndirect = false
    private var pinchActive = false
    private var lastPinchCenter = CGPoint.zero
    private var scrollSuppressed = false
    private var scrollAccumulator = CGPoint.zero
    private var scrollAnchor = CGPoint.zero
    private var isTouchDragging = false
    private var isIndirectDragging = false
    private var taps = TrackpadTapSequence()
    private var releaseTask: Task<Void, Never>?
    private let feedback = CAShapeLayer()

    // Hardware keyboard state: keys currently held, and keys already sent as a full tap.
    private var pressedKeys: [UIKeyboardHIDUsage: UInt32] = [:]
    private var tappedKeys: Set<UIKeyboardHIDUsage> = []

    private static let scrollStep: CGFloat = 12
    private static let dragWindow: UInt64 = 280_000_000
    private static let cursorEdgeInset: CGFloat = 24

    init(session: RemoteSession) {
        self.session = session
        self.controlMode = session.controlMode
        self.observeOnly = session.isObserveOnly
        super.init(frame: .zero)

        backgroundColor = .black
        isMultipleTouchEnabled = true
        clipsToBounds = true

        contentLayer.contentsGravity = .resize
        contentLayer.magnificationFilter = .linear
        contentLayer.minificationFilter = .linear
        contentLayer.isOpaque = true
        contentLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(contentLayer)

        cursorLayer.contentsGravity = .resize
        cursorLayer.magnificationFilter = .nearest
        cursorLayer.isHidden = true
        layer.addSublayer(cursorLayer)

        let indicatorSize: CGFloat = 18
        indicatorLayer.bounds = CGRect(x: 0, y: 0, width: indicatorSize, height: indicatorSize)
        indicatorLayer.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: indicatorSize, height: indicatorSize)).cgPath
        indicatorLayer.fillColor = UIColor.white.withAlphaComponent(0.35).cgColor
        indicatorLayer.strokeColor = UIColor.white.cgColor
        indicatorLayer.lineWidth = 2
        indicatorLayer.shadowColor = UIColor.black.cgColor
        indicatorLayer.shadowOpacity = 0.6
        indicatorLayer.shadowRadius = 2
        indicatorLayer.shadowOffset = .zero
        indicatorLayer.isHidden = true
        layer.addSublayer(indicatorLayer)

        feedback.path = UIBezierPath(ovalIn: CGRect(x: -12, y: -12, width: 24, height: 24)).cgPath
        feedback.strokeColor = UIColor.white.cgColor
        feedback.lineWidth = 2
        feedback.fillColor = UIColor.black.withAlphaComponent(0.25).cgColor
        feedback.opacity = 0
        layer.addSublayer(feedback)

        configureGestures()
        configureInputAssistant()

        let pointerInteraction = UIPointerInteraction(delegate: self)
        addInteraction(pointerInteraction)
        self.pointerInteraction = pointerInteraction

        session.onControlEnding = { [weak self] in self?.endInput() }
        session.onBeforeNonPointerInput = { [weak self] in self?.finishTapUnlessDragging() }
        session.onFramebufferUpdate = { [weak self] dirty in
            guard let self, !self.isTornDown, self.window != nil else { return }
            if self.framebufferSize != self.session.framebufferSize || self.displayRegion != self.session.displayRegion {
                self.syncDisplay(size: self.session.framebufferSize, region: self.session.displayRegion,
                                 followsCursor: self.session.followsCursor)
            }
            self.refreshImage(dirty: dirty)
        }
        session.onCursorUpdate = { [weak self] in
            self?.layoutCursor()
            // The remote cursor appeared or went away: re-ask whether to hide the local pointer.
            self?.pointerInteraction?.invalidate()
        }

        adaptiveResolution = session.adaptiveResolution
        syncDisplay(size: session.framebufferSize, region: session.displayRegion, followsCursor: session.followsCursor)
        applyModeToRecognizers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - SwiftUI bridge

    func apply(controlMode: ControlMode, observeOnly: Bool, keyboardVisible: Bool, framebufferSize: CGSize,
               displayRegion: CGRect, followsCursor: Bool, adaptiveResolution: Bool, scalingRequest: ScalingRequest) {
        guard !isTornDown else { return }

        syncDisplay(size: framebufferSize, region: displayRegion, followsCursor: followsCursor)
        if adaptiveResolution != self.adaptiveResolution {
            self.adaptiveResolution = adaptiveResolution
            if window != nil { refreshImage() }
        }

        if controlMode != self.controlMode || observeOnly != self.observeOnly {
            endInput()
            self.controlMode = controlMode
            self.observeOnly = observeOnly
            if observeOnly {
                softKeyboardVisible = false
                if isFirstResponder { resignFirstResponder() }
            } else if window != nil && !isFirstResponder {
                becomeFirstResponder()
            }
            pointerInteraction?.invalidate()
            if controlMode == .trackpad, var cursor = trackpadCursor {
                cursor.position = initialCursorPosition
                trackpadCursor = cursor
            }
            applyModeToRecognizers()
            layoutCursor()
        }

        if scalingRequest.id != lastScalingRequestID {
            lastScalingRequestID = scalingRequest.id
            if var viewport {
                switch scalingRequest.scaling {
                case .fit: viewport.apply(.fit)
                case .fill: viewport.apply(.fill)
                case .actualSize: viewport.apply(.actualSize(screenScale: traitCollection.displayScale))
                }
                self.viewport = viewport
                layoutLayers()
            }
        }

        let wantsKeyboard = keyboardVisible && !session.isObserveOnly
        if wantsKeyboard != softKeyboardVisible {
            softKeyboardVisible = wantsKeyboard
            if !isFirstResponder {
                becomeFirstResponder()
            }
            reloadInputViews()
        }
    }

    private func endInput() {
        releaseAllKeys()
        finishTap()
        if isTouchDragging || isIndirectDragging {
            session.pointerUp(.left, at: session.cursorPosition)
        }
        isTouchDragging = false
        isIndirectDragging = false
        feedback.removeAllAnimations()
        // Cancel in-flight gestures even if both modes reuse a recognizer.
        for recognizer in canvasRecognizers { recognizer.isEnabled = false }
        pinchActive = false
        scrollSuppressed = false
        scrollAccumulator = .zero
    }

    func tearDown() {
        guard !isTornDown else { return }
        endInput()
        session.onControlEnding = nil
        session.onBeforeNonPointerInput = nil
        isTornDown = true
        adaptiveRenderer.reset()
        contentLayer.contents = nil
        session.onFramebufferUpdate = nil
        session.onCursorUpdate = nil
        if isFirstResponder {
            resignFirstResponder()
        }
    }

    // MARK: - Layout and drawing

    override func layoutSubviews() {
        super.layoutSubviews()
        if var viewport, viewport.viewSize != bounds.size {
            viewport.viewSize = bounds.size
            viewport.pan(by: .zero)
            self.viewport = viewport
        }
        layoutLayers()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !isTornDown else { return }
        guard window != nil else {
            adaptiveRenderer.reset()
            contentLayer.contents = nil
            return
        }
        refreshImage()
        if canBecomeFirstResponder { becomeFirstResponder() }
    }

    private var initialCursorPosition: CGPoint {
        let point = session.cursorPosition
        return displayRegion.contains(point) ? point : CGPoint(x: displayRegion.midX, y: displayRegion.midY)
    }

    private func syncDisplay(size: CGSize, region: CGRect, followsCursor: Bool, crossing: Bool = false) {
        let desktop = CGRect(origin: .zero, size: size)
        let visible = desktop.intersection(region)
        let next = visible.isEmpty ? CGRect.zero : visible
        guard size != framebufferSize || next != displayRegion || followsCursor != self.followsCursor else { return }
        // Release held buttons in the old coordinate space before a manual switch.
        // A crossing during a continuous trackpad drag must retain its button.
        let resetInput = viewport != nil && !crossing
        if resetInput { endInput() }
        if size != framebufferSize { adaptiveRenderer.reset() }
        framebufferSize = size
        displayRegion = next
        self.followsCursor = followsCursor
        if next.isEmpty {
            viewport = nil
            trackpadCursor = nil
        } else {
            let previousZoom = viewport?.zoom ?? 1
            var updated = ViewportTransform(framebufferSize: next.size, viewSize: bounds.size)
            if crossing && previousZoom > 1 {
                updated.zoom(by: previousZoom, around: CGPoint(x: bounds.midX, y: bounds.midY))
            }
            viewport = updated
            if !crossing {
                var cursor = TrackpadCursor(bounds: size)
                cursor.position = initialCursorPosition
                trackpadCursor = cursor
            }
        }
        if resetInput { applyModeToRecognizers() }
        layoutLayers()
        pointerInteraction?.invalidate()
    }

    private func refreshImage(dirty: CGRect = .zero) {
        adaptiveRenderer.render(session.image, dirty: dirty, enabled: adaptiveResolution, on: contentLayer) { [weak self] in
            self?.session.image
        }
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let viewport {
            contentLayer.contentsRect = CGRect(x: displayRegion.minX / framebufferSize.width,
                                               y: displayRegion.minY / framebufferSize.height,
                                               width: displayRegion.width / framebufferSize.width,
                                               height: displayRegion.height / framebufferSize.height)
            if contentLayer.frame != viewport.displayRect {
                contentLayer.frame = viewport.displayRect
                pointerInteraction?.invalidate()
            }
            contentLayer.isHidden = false
            // Crisp pixels once the remote screen is shown larger than 1:1.
            let scale = displayScale(viewport)
            contentLayer.magnificationFilter = scale * traitCollection.displayScale >= 2 ? .nearest : .linear
        } else {
            contentLayer.isHidden = true
        }
        CATransaction.commit()
        layoutCursor()
    }

    /// View points per framebuffer pixel.
    private func displayScale(_ viewport: ViewportTransform) -> CGFloat {
        guard viewport.framebufferSize.width > 0 else { return 1 }
        return viewport.displayRect.width / viewport.framebufferSize.width
    }

    private func layoutCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Observe only sends no pointer events, so the position of the remote pointer is
        // unknown; the cursor pseudo encoding only tells us its shape.
        let cursor = controlMode == .trackpad ? trackpadCursor?.position ?? session.cursorPosition : session.cursorPosition
        guard let viewport, displayRegion.contains(cursor), session.state == .connected, !session.isObserveOnly else {
            cursorLayer.isHidden = true
            indicatorLayer.isHidden = true
            return
        }

        let viewPoint = viewport.viewPoint(forFramebufferPoint: localPoint(cursor))

        if let image = session.cursorImage {
            // Keep small cursors legible when the whole remote screen is scaled down.
            let scale = max(displayScale(viewport), 0.6)
            let hotspot = session.cursorHotspot
            cursorLayer.contents = image
            cursorLayer.frame = CGRect(x: viewPoint.x - hotspot.x * scale,
                                       y: viewPoint.y - hotspot.y * scale,
                                       width: CGFloat(image.width) * scale,
                                       height: CGFloat(image.height) * scale)
            cursorLayer.isHidden = false
            indicatorLayer.isHidden = true
        } else {
            cursorLayer.isHidden = true
            indicatorLayer.position = viewPoint
            indicatorLayer.isHidden = controlMode != .trackpad
        }
    }

    // MARK: - Gesture configuration

    private func configureGestures() {
        touchTap.addTarget(self, action: #selector(handleTouchTap(_:)))
        touchTap.numberOfTapsRequired = 1
        touchTap.numberOfTouchesRequired = 1

        touchLongPress.addTarget(self, action: #selector(handleTouchLongPress(_:)))
        touchLongPress.minimumPressDuration = 0.5

        touchDrag.addTarget(self, action: #selector(handleTouchDrag(_:)))
        touchDrag.minimumNumberOfTouches = 1
        touchDrag.maximumNumberOfTouches = 1

        trackpadTap.addTarget(self, action: #selector(handleTrackpadTap(_:)))
        trackpadTap.numberOfTapsRequired = 1
        trackpadTap.numberOfTouchesRequired = 1

        trackpadMove.addTarget(self, action: #selector(handleTrackpadMove(_:)))
        trackpadMove.minimumNumberOfTouches = 1
        trackpadMove.maximumNumberOfTouches = 1

        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2

        twoFingerPan.addTarget(self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2

        threeFingerPan.addTarget(self, action: #selector(handleThreeFingerPan(_:)))
        threeFingerPan.minimumNumberOfTouches = 3
        threeFingerPan.maximumNumberOfTouches = 3

        pinch.addTarget(self, action: #selector(handlePinch(_:)))

        hover.addTarget(self, action: #selector(handleHover(_:)))

        secondaryClick.addTarget(self, action: #selector(handleSecondaryClick(_:)))
        secondaryClick.buttonMaskRequired = .secondary
        // Only a real mouse or trackpad. Without this, iOS 27 delivers ordinary finger taps to
        // this recognizer, so every tap became a right-click at the finger and the Touch and
        // Trackpad tap handlers never ran.
        secondaryClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]

        // Mouse wheels and trackpad scrolling from an attached pointer device. No touch types,
        // so this recognizer only ever sees scroll events.
        pointerScroll.addTarget(self, action: #selector(handlePointerScroll(_:)))
        pointerScroll.allowedScrollTypesMask = .all
        pointerScroll.allowedTouchTypes = []

        for recognizer in canvasRecognizers {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    private var canvasRecognizers: [UIGestureRecognizer] {
        [
            touchTap, touchLongPress, touchDrag,
            trackpadTap, trackpadMove,
            twoFingerTap, twoFingerPan, threeFingerPan, pinch,
            hover, secondaryClick, pointerScroll
        ]
    }

    private func applyModeToRecognizers() {
        let observeOnly = session.isObserveOnly
        let touch = controlMode == .touch
        touchTap.isEnabled = touch && !observeOnly
        touchLongPress.isEnabled = touch && !observeOnly
        // In observe only mode a one finger drag pans the zoomed view instead.
        touchDrag.isEnabled = touch || observeOnly
        trackpadTap.isEnabled = !touch && !observeOnly
        trackpadMove.isEnabled = !touch && !observeOnly
        twoFingerTap.isEnabled = !observeOnly
        twoFingerPan.isEnabled = true
        threeFingerPan.isEnabled = true
        pinch.isEnabled = true
        hover.isEnabled = !observeOnly
        secondaryClick.isEnabled = !observeOnly
        pointerScroll.isEnabled = !observeOnly
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        lastTouchWasIndirect = touch.type == .indirectPointer
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === hover || otherGestureRecognizer === hover {
            return true
        }
        let pair: Set<ObjectIdentifier> = [ObjectIdentifier(gestureRecognizer), ObjectIdentifier(otherGestureRecognizer)]
        if pair == [ObjectIdentifier(pinch), ObjectIdentifier(twoFingerPan)] {
            return true
        }
        return false
    }

    // MARK: - Coordinate helpers

    private func localPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - displayRegion.minX, y: point.y - displayRegion.minY)
    }

    private func constrainedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, displayRegion.minX), displayRegion.maxX - 1),
                y: min(max(point.y, displayRegion.minY), displayRegion.maxY - 1))
    }

    private func framebufferPoint(_ viewPoint: CGPoint, dragging: Bool = false) -> CGPoint? {
        guard let viewport, !viewport.displayRect.isEmpty,
              dragging || viewport.displayRect.contains(viewPoint) else { return nil }
        let point = viewport.framebufferPoint(forViewPoint: viewPoint)
        // Offset first, then clamp. Adding a large display origin can round nextDown
        // back up to the first pixel on the neighboring display.
        return constrainedPoint(CGPoint(x: point.x + displayRegion.minX, y: point.y + displayRegion.minY))
    }

    private func moveTrackpadCursor(byViewDelta delta: CGPoint) {
        guard let viewport, var cursor = trackpadCursor else { return }
        let scale = displayScale(viewport)
        guard scale > 0 else { return }
        cursor.move(by: CGSize(width: delta.x / scale, height: delta.y / scale))
        if followsCursor {
            followDisplay(at: cursor.position)
        } else if !displayRegion.contains(cursor.position) {
            cursor.position = constrainedPoint(cursor.position)
        }
        trackpadCursor = cursor
        session.pointerMove(to: cursor.position)
        followCursor()
        layoutCursor()
    }

    private func followDisplay(at point: CGPoint) {
        // The initial cursor can be in a gap, with no previously selected monitor.
        // In that case the whole desktop stays visible until a monitor is reached.
        guard followsCursor, displayRegion.size == framebufferSize || !displayRegion.contains(point) else { return }
        session.followCursor(at: point)
        syncDisplay(size: framebufferSize, region: session.displayRegion, followsCursor: session.followsCursor,
                    crossing: true)
    }

    private func setCursorAbsolute(_ framebufferPoint: CGPoint) {
        if !isTouchDragging && !isIndirectDragging { followDisplay(at: framebufferPoint) }
        if var cursor = trackpadCursor {
            cursor.position = framebufferPoint
            trackpadCursor = cursor
        }
    }

    /// While zoomed in, pans the view so the cursor stays visible.
    private func followCursor() {
        guard var viewport, viewport.zoom > 1, displayRegion.contains(session.cursorPosition) else { return }
        let point = viewport.viewPoint(forFramebufferPoint: localPoint(session.cursorPosition))
        let visible = bounds.insetBy(dx: Self.cursorEdgeInset, dy: Self.cursorEdgeInset)
        guard visible.width > 0, visible.height > 0 else { return }
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if point.x < visible.minX { dx = visible.minX - point.x }
        if point.x > visible.maxX { dx = visible.maxX - point.x }
        if point.y < visible.minY { dy = visible.minY - point.y }
        if point.y > visible.maxY { dy = visible.maxY - point.y }
        guard dx != 0 || dy != 0 else { return }
        viewport.pan(by: CGSize(width: dx, height: dy))
        self.viewport = viewport
        layoutLayers()
    }

    private func panViewport(by delta: CGPoint) {
        guard var viewport else { return }
        viewport.pan(by: CGSize(width: delta.x, height: delta.y))
        self.viewport = viewport
        layoutLayers()
    }

    private func emitScroll(translation: CGPoint, at point: CGPoint) {
        guard displayRegion.contains(point) else { return }
        scrollAccumulator.x += translation.x
        scrollAccumulator.y += translation.y
        let stepsX = Int(scrollAccumulator.x / Self.scrollStep)
        let stepsY = Int(scrollAccumulator.y / Self.scrollStep)
        guard stepsX != 0 || stepsY != 0 else { return }
        scrollAccumulator.x -= CGFloat(stepsX) * Self.scrollStep
        scrollAccumulator.y -= CGFloat(stepsY) * Self.scrollStep
        session.scroll(dx: stepsX, dy: stepsY, at: point)
    }

    // MARK: - Touch Mode

    // Send each recognized tap once. The remote desktop applies its own
    // double-click interval, just as it does for an attached mouse.
    @objc private func handleTouchTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        guard let point = framebufferPoint(recognizer.location(in: self)) else {
            PerformanceProbe.cancelTap()
            return
        }
        setCursorAbsolute(point)
        if !lastTouchWasIndirect { acknowledgeTap(at: point) }
        session.click(at: point)
        if !lastTouchWasIndirect {
            PerformanceProbe.enqueue()
            PerformanceProbe.released()
        }
        layoutCursor()
    }

    private func acknowledgeTap(at point: CGPoint) {
        guard let viewport else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feedback.position = viewport.viewPoint(forFramebufferPoint: localPoint(point))
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.16
        feedback.add(fade, forKey: "tap")
        CATransaction.commit()
        PerformanceProbe.acknowledge()
    }

    @objc private func handleTouchLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let point = framebufferPoint(recognizer.location(in: self)) else { return }
        setCursorAbsolute(point)
        session.rightClick(at: point)
        layoutCursor()
    }

    @objc private func handleTouchDrag(_ recognizer: UIPanGestureRecognizer) {
        if session.isObserveOnly {
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            panViewport(by: translation)
            return
        }
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            let translation = recognizer.translation(in: self)
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            guard let startPoint = framebufferPoint(start),
                  let current = framebufferPoint(location, dragging: true) else { return }
            isTouchDragging = true
            setCursorAbsolute(startPoint)
            session.pointerDown(.left, at: startPoint)
            session.pointerMove(to: current)
            setCursorAbsolute(current)
        case .changed:
            guard isTouchDragging, let current = framebufferPoint(location, dragging: true) else { return }
            setCursorAbsolute(current)
            session.pointerMove(to: current)
        case .ended, .cancelled, .failed:
            guard isTouchDragging else { return }
            isTouchDragging = false
            let current = framebufferPoint(location, dragging: true) ?? session.cursorPosition
            setCursorAbsolute(current)
            session.pointerUp(.left, at: current)
        default:
            break
        }
        layoutCursor()
    }

    // MARK: - Trackpad Mode

    @objc private func handleTrackpadTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        if lastTouchWasIndirect {
            finishTapUnlessDragging()
            // A real mouse or trackpad click lands where the pointer is.
            guard let point = framebufferPoint(recognizer.location(in: self)) else { return }
            setCursorAbsolute(point)
            session.click(at: point)
            layoutCursor()
            return
        }
        guard let position = trackpadCursor?.position, displayRegion.contains(position) else {
            PerformanceProbe.cancelTap()
            return
        }
        releaseTask?.cancel()
        releaseTask = nil
        switch taps.tapped() {
        case .press:
            acknowledgeTap(at: position)
            session.pointerDown(.left, at: position)
            PerformanceProbe.enqueue()
            // Keep the same down through a tap-then-drag. Only the up waits.
            releaseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.dragWindow)
                guard !Task.isCancelled, let self, self.taps.timeout() else { return }
                self.session.pointerUp(.left, at: self.session.cursorPosition)
                PerformanceProbe.released()
            }
        case .releaseThenClick:
            acknowledgeTap(at: position)
            session.pointerUp(.left, at: position)
            session.click(at: position)
            PerformanceProbe.enqueue()
            PerformanceProbe.released()
        case .ignore:
            PerformanceProbe.cancelTap()
        }
        layoutCursor()
    }

    @objc private func handleTrackpadMove(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            if lastTouchWasIndirect {
                let location = recognizer.location(in: self)
                guard let point = framebufferPoint(location) else { return }
                finishTap()
                isIndirectDragging = true
                setCursorAbsolute(point)
                session.pointerDown(.left, at: point)
                layoutCursor()
                return
            }
            taps.panBegan()
            finishTapUnlessDragging()
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            moveTrackpadCursor(byViewDelta: translation)
        case .changed:
            if isIndirectDragging {
                guard let point = framebufferPoint(recognizer.location(in: self), dragging: true) else { return }
                setCursorAbsolute(point)
                session.pointerMove(to: point)
                layoutCursor()
                return
            }
            // An indirect drag that started in a letterbox never pressed a button.
            guard !lastTouchWasIndirect else { return }
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            moveTrackpadCursor(byViewDelta: translation)
        case .ended, .cancelled, .failed:
            finishTap()
            if isIndirectDragging {
                session.pointerUp(.left, at: trackpadCursor?.position ?? session.cursorPosition)
            }
            isIndirectDragging = false
            layoutCursor()
        default:
            break
        }
    }

    private func finishTapUnlessDragging() {
        if !taps.isDragging { finishTap() }
    }

    private func finishTap() {
        releaseTask?.cancel()
        releaseTask = nil
        if taps.finish() {
            session.pointerUp(.left, at: session.cursorPosition)
            PerformanceProbe.released()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if !isFirstResponder, canBecomeFirstResponder, !isTornDown {
            becomeFirstResponder()
        }
        let touchCount = event?.allTouches?.count ?? touches.count
        if controlMode == .trackpad, touchCount == 1, touches.first?.type == .direct {
            taps.secondContactBegan()
        } else {
            finishTapUnlessDragging()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        finishUnclaimedContact()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        finishUnclaimedContact()
    }

    private func finishUnclaimedContact() {
        guard taps.awaitingGesture else { return }
        // UIKit may deliver cancellation before the pan or tap action.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.taps.awaitingGesture else { return }
            self.finishTap()
        }
    }

    // MARK: - Shared gestures

    @objc private func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        finishTapUnlessDragging()
        guard recognizer.state == .ended else { return }
        let point: CGPoint
        if controlMode == .trackpad {
            guard let cursor = trackpadCursor?.position, displayRegion.contains(cursor) else { return }
            point = cursor
        } else {
            guard let location = framebufferPoint(recognizer.location(in: self)) else { return }
            point = location
            setCursorAbsolute(location)
        }
        session.rightClick(at: point)
        layoutCursor()
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        finishTapUnlessDragging()
        switch recognizer.state {
        case .began:
            scrollAccumulator = .zero
            scrollSuppressed = pinchActive
            if controlMode == .trackpad {
                scrollAnchor = trackpadCursor?.position ?? session.cursorPosition
            } else {
                if let anchor = framebufferPoint(recognizer.location(in: self)) {
                    scrollAnchor = anchor
                } else {
                    scrollSuppressed = true
                }
            }
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            handleTwoFingerTranslation(translation)
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            handleTwoFingerTranslation(translation)
        default:
            scrollSuppressed = false
        }
    }

    private func handleTwoFingerTranslation(_ translation: CGPoint) {
        if pinchActive {
            scrollSuppressed = true
        }
        if session.isObserveOnly {
            if !pinchActive {
                panViewport(by: translation)
            }
            return
        }
        guard !scrollSuppressed else { return }
        emitScroll(translation: translation, at: scrollAnchor)
    }

    @objc private func handleThreeFingerPan(_ recognizer: UIPanGestureRecognizer) {
        finishTapUnlessDragging()
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        panViewport(by: translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        finishTapUnlessDragging()
        switch recognizer.state {
        case .began:
            pinchActive = true
            lastPinchCenter = recognizer.location(in: self)
            recognizer.scale = 1
        case .changed:
            guard var viewport else { return }
            let center = recognizer.location(in: self)
            if recognizer.numberOfTouches >= 2 {
                viewport.pan(by: CGSize(width: center.x - lastPinchCenter.x, height: center.y - lastPinchCenter.y))
                viewport.zoom(by: recognizer.scale, around: center)
                self.viewport = viewport
                layoutLayers()
            }
            lastPinchCenter = center
            recognizer.scale = 1
        default:
            pinchActive = false
        }
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        finishTapUnlessDragging()
        switch recognizer.state {
        case .began, .changed:
            guard let point = framebufferPoint(recognizer.location(in: self)) else { return }
            setCursorAbsolute(point)
            session.pointerMove(to: point)
            layoutCursor()
        default:
            break
        }
    }

    @objc private func handleSecondaryClick(_ recognizer: UITapGestureRecognizer) {
        finishTapUnlessDragging()
        guard recognizer.state == .ended, let point = framebufferPoint(recognizer.location(in: self)) else { return }
        setCursorAbsolute(point)
        session.rightClick(at: point)
        layoutCursor()
    }

    @objc private func handlePointerScroll(_ recognizer: UIPanGestureRecognizer) {
        finishTapUnlessDragging()
        switch recognizer.state {
        case .began:
            scrollAccumulator = .zero
            fallthrough
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            guard let point = framebufferPoint(recognizer.location(in: self)) else { return }
            setCursorAbsolute(point)
            emitScroll(translation: translation, at: point)
            layoutCursor()
        default:
            break
        }
    }

    // MARK: - UIPointerInteractionDelegate

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        guard let viewport, viewport.displayRect.contains(request.location) else { return nil }
        return UIPointerRegion(rect: viewport.displayRect.intersection(bounds), identifier: nil)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        // The remote cursor is drawn instead of the local pointer, but only when the server
        // sent one. Otherwise keep the iPadOS pointer so a mouse or trackpad is never invisible.
        let hide = PointerVisibility.hidesSystemPointer(observeOnly: session.isObserveOnly,
                                                        hasViewport: viewport != nil,
                                                        hasRemoteCursorImage: session.cursorImage != nil)
        return hide ? UIPointerStyle.hidden() : nil
    }

    // MARK: - First responder and on-screen keyboard

    override var canBecomeFirstResponder: Bool {
        !session.isObserveOnly && !isTornDown
    }

    override var inputView: UIView? {
        softKeyboardVisible ? nil : hiddenInputView
    }

    override var inputAccessoryView: UIView? {
        nil
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        // Three finger gestures pan the view; keep the system undo and copy gestures away.
        .none
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        guard resigned else { return resigned }
        releaseAllKeys()
        if softKeyboardVisible, !isTornDown {
            // The keyboard's own dismiss key resigns us. Keep hardware keys flowing by taking
            // first responder back with the on-screen keyboard hidden.
            softKeyboardVisible = false
            session.isKeyboardVisible = false
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown, self.window != nil, !self.isFirstResponder else { return }
                self.becomeFirstResponder()
            }
        }
        return resigned
    }

    private func configureInputAssistant() {
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
    }

    // UITextInputTraits: send exactly what was typed.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default

    // UIKeyInput
    var hasText: Bool { true }

    func insertText(_ text: String) {
        // A hardware key already sent this through pressesBegan.
        guard pressedKeys.isEmpty else { return }
        if text == "\n" {
            session.keyTap(X11Keysym.returnKey)
            return
        }
        session.typeText(text)
    }

    func deleteBackward() {
        guard pressedKeys.isEmpty else { return }
        session.keyTap(X11Keysym.backspace)
    }

    // MARK: - Hardware keyboard

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if let key = press.key, handleKeyDown(key) {
                continue
            }
            unhandled.insert(press)
        }
        if !unhandled.isEmpty {
            super.pressesBegan(unhandled, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if let key = press.key, handleKeyUp(key) {
                continue
            }
            unhandled.insert(press)
        }
        if !unhandled.isEmpty {
            super.pressesEnded(unhandled, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if let key = press.key, handleKeyUp(key) {
                continue
            }
            unhandled.insert(press)
        }
        if !unhandled.isEmpty {
            super.pressesCancelled(unhandled, with: event)
        }
    }

    private func handleKeyDown(_ key: UIKey) -> Bool {
        guard !session.isObserveOnly, !isTornDown, let keysym = Self.keysym(for: key) else { return false }
        finishTapUnlessDragging()
        let usage = key.keyCode
        if pressedKeys[usage] != nil {
            return true
        }
        pressedKeys[usage] = keysym
        if !Self.modifierUsages.contains(usage), !session.modifiers.active.isEmpty {
            // Toolbar modifiers are latched: send a complete chord now.
            tappedKeys.insert(usage)
            session.keyTap(keysym)
        } else {
            session.keyDown(keysym)
        }
        return true
    }

    private func handleKeyUp(_ key: UIKey) -> Bool {
        let usage = key.keyCode
        guard let keysym = pressedKeys.removeValue(forKey: usage) else { return false }
        if tappedKeys.remove(usage) == nil {
            session.keyUp(keysym)
        }
        return true
    }

    private func releaseAllKeys() {
        for (usage, keysym) in pressedKeys where !tappedKeys.contains(usage) {
            session.keyUp(keysym)
        }
        pressedKeys.removeAll()
        tappedKeys.removeAll()
    }

    private static let modifierUsages: Set<UIKeyboardHIDUsage> = [
        .keyboardLeftShift, .keyboardRightShift,
        .keyboardLeftControl, .keyboardRightControl,
        .keyboardLeftAlt, .keyboardRightAlt,
        .keyboardLeftGUI, .keyboardRightGUI,
        .keyboardCapsLock
    ]

    /// Maps a hardware key to an X11 keysym. Modifiers use the left/right keysyms macOS
    /// Screen Sharing expects; printable keys use the unmodified character so the remote
    /// side applies its own modifier state.
    private static func keysym(for key: UIKey) -> UInt32? {
        switch key.keyCode {
        case .keyboardLeftShift: return ModifierKey.shift.keysym
        case .keyboardRightShift: return 0xFFE2
        case .keyboardLeftControl: return ModifierKey.control.keysym
        case .keyboardRightControl: return 0xFFE4
        case .keyboardLeftAlt: return ModifierKey.option.keysym
        case .keyboardRightAlt: return 0xFFEA
        case .keyboardLeftGUI: return ModifierKey.command.keysym
        case .keyboardRightGUI: return 0xFFEC
        case .keyboardCapsLock: return 0xFFE5
        case .keyboardReturnOrEnter: return X11Keysym.returnKey
        case .keypadEnter: return 0xFF8D
        case .keyboardEscape: return X11Keysym.escape
        case .keyboardDeleteOrBackspace: return X11Keysym.backspace
        case .keyboardDeleteForward: return X11Keysym.forwardDelete
        case .keyboardTab: return X11Keysym.tab
        case .keyboardSpacebar: return 0x0020
        case .keyboardUpArrow: return ToolbarKey.up.keysym
        case .keyboardDownArrow: return ToolbarKey.down.keysym
        case .keyboardLeftArrow: return ToolbarKey.left.keysym
        case .keyboardRightArrow: return ToolbarKey.right.keysym
        case .keyboardHome: return ToolbarKey.home.keysym
        case .keyboardEnd: return ToolbarKey.end.keysym
        case .keyboardPageUp: return ToolbarKey.pageUp.keysym
        case .keyboardPageDown: return ToolbarKey.pageDown.keysym
        case .keyboardInsert: return 0xFF63
        case .keyboardF1: return ToolbarKey.f1.keysym
        case .keyboardF2: return ToolbarKey.f2.keysym
        case .keyboardF3: return ToolbarKey.f3.keysym
        case .keyboardF4: return ToolbarKey.f4.keysym
        case .keyboardF5: return ToolbarKey.f5.keysym
        case .keyboardF6: return ToolbarKey.f6.keysym
        case .keyboardF7: return ToolbarKey.f7.keysym
        case .keyboardF8: return ToolbarKey.f8.keysym
        case .keyboardF9: return ToolbarKey.f9.keysym
        case .keyboardF10: return ToolbarKey.f10.keysym
        case .keyboardF11: return ToolbarKey.f11.keysym
        case .keyboardF12: return ToolbarKey.f12.keysym
        default:
            let characters = key.charactersIgnoringModifiers
            guard characters.count == 1, let character = characters.first else { return nil }
            return X11Keysym.keysym(for: character)
        }
    }
}
