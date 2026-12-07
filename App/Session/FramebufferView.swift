import SwiftUI
import UIKit
import PoltergeistCore

/// SwiftUI wrapper around `FramebufferCanvasView`.
struct FramebufferView: UIViewRepresentable {
    let session: RemoteSession

    func makeUIView(context: Context) -> FramebufferCanvasView {
        FramebufferCanvasView(session: session)
    }

    func updateUIView(_ uiView: FramebufferCanvasView, context: Context) {
        uiView.apply(controlMode: session.controlMode,
                     keyboardVisible: session.isKeyboardVisible,
                     framebufferSize: session.framebufferSize,
                     scalingRequest: session.scalingRequest)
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

    private var viewport: ViewportTransform?
    private var trackpadCursor: TrackpadCursor?
    private var controlMode: ControlMode
    private var softKeyboardVisible = false
    private var lastScalingRequestID = 0
    private var isTornDown = false
    private let hiddenInputView = UIView(frame: .zero)
    private var pointerInteraction: UIPointerInteraction?

    // Gesture recognizers
    private let touchTap = UITapGestureRecognizer()
    private let touchDoubleTap = UITapGestureRecognizer()
    private let touchLongPress = UILongPressGestureRecognizer()
    private let touchDrag = UIPanGestureRecognizer()
    private let trackpadTap = UITapGestureRecognizer()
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
    private var isTrackpadDragging = false
    private var isIndirectDragging = false
    private var pendingClickPoint: CGPoint?
    private var pendingClickTask: Task<Void, Never>?
    private var dragCandidate = false

    // Hardware keyboard state: keys currently held, and keys already sent as a full tap.
    private var pressedKeys: [UIKeyboardHIDUsage: UInt32] = [:]
    private var tappedKeys: Set<UIKeyboardHIDUsage> = []

    private static let scrollStep: CGFloat = 12
    private static let pendingClickDelay: UInt64 = 280_000_000
    private static let cursorEdgeInset: CGFloat = 24

    init(session: RemoteSession) {
        self.session = session
        self.controlMode = session.controlMode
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

        configureGestures()
        configureInputAssistant()

        let pointerInteraction = UIPointerInteraction(delegate: self)
        addInteraction(pointerInteraction)
        self.pointerInteraction = pointerInteraction

        session.onFramebufferUpdate = { [weak self] _ in
            self?.refreshImage()
        }
        session.onCursorUpdate = { [weak self] in
            self?.layoutCursor()
            // The remote cursor appeared or went away: re-ask whether to hide the local pointer.
            self?.pointerInteraction?.invalidate()
        }

        syncFramebufferSize(session.framebufferSize)
        refreshImage()
        applyModeToRecognizers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - SwiftUI bridge

    func apply(controlMode: ControlMode, keyboardVisible: Bool, framebufferSize: CGSize,
               scalingRequest: ScalingRequest) {
        guard !isTornDown else { return }

        syncFramebufferSize(framebufferSize)

        if controlMode != self.controlMode {
            self.controlMode = controlMode
            cancelPendingClick()
            if controlMode == .trackpad, var cursor = trackpadCursor {
                cursor.position = session.cursorPosition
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

    func tearDown() {
        guard !isTornDown else { return }
        releaseAllKeys()
        cancelPendingClick()
        if isTrackpadDragging || isIndirectDragging {
            session.pointerUp(.left, at: session.cursorPosition)
        }
        isTrackpadDragging = false
        isIndirectDragging = false
        isTornDown = true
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
        if window != nil, !isTornDown, canBecomeFirstResponder {
            becomeFirstResponder()
        }
    }

    private func syncFramebufferSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else {
            viewport = nil
            trackpadCursor = nil
            layoutLayers()
            pointerInteraction?.invalidate()
            return
        }
        if viewport?.framebufferSize != size {
            viewport = ViewportTransform(framebufferSize: size, viewSize: bounds.size)
            var cursor = TrackpadCursor(bounds: size)
            let current = session.cursorPosition
            if current.x < size.width, current.y < size.height, current != .zero {
                cursor.position = current
            }
            trackpadCursor = cursor
            layoutLayers()
            pointerInteraction?.invalidate()
        }
    }

    private func refreshImage() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.contents = session.image
        CATransaction.commit()
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let viewport {
            contentLayer.frame = viewport.displayRect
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
        guard let viewport, session.state == .connected, !session.isObserveOnly else {
            cursorLayer.isHidden = true
            indicatorLayer.isHidden = true
            return
        }

        let viewPoint = viewport.viewPoint(forFramebufferPoint: session.cursorPosition)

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

        touchDoubleTap.addTarget(self, action: #selector(handleTouchDoubleTap(_:)))
        touchDoubleTap.numberOfTapsRequired = 2
        touchDoubleTap.numberOfTouchesRequired = 1
        touchTap.require(toFail: touchDoubleTap)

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

        let all: [UIGestureRecognizer] = [
            touchTap, touchDoubleTap, touchLongPress, touchDrag,
            trackpadTap, trackpadMove,
            twoFingerTap, twoFingerPan, threeFingerPan, pinch,
            hover, secondaryClick, pointerScroll
        ]
        for recognizer in all {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    private func applyModeToRecognizers() {
        let observeOnly = session.isObserveOnly
        let touch = controlMode == .touch
        touchTap.isEnabled = touch && !observeOnly
        touchDoubleTap.isEnabled = touch && !observeOnly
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

    private func framebufferPoint(_ viewPoint: CGPoint) -> CGPoint? {
        guard let viewport else { return nil }
        return viewport.framebufferPoint(forViewPoint: viewPoint)
    }

    private func moveTrackpadCursor(byViewDelta delta: CGPoint) {
        guard let viewport, var cursor = trackpadCursor else { return }
        let scale = displayScale(viewport)
        guard scale > 0 else { return }
        cursor.move(by: CGSize(width: delta.x / scale, height: delta.y / scale))
        trackpadCursor = cursor
        session.pointerMove(to: cursor.position)
        followCursor()
        layoutCursor()
    }

    private func setCursorAbsolute(_ framebufferPoint: CGPoint) {
        if var cursor = trackpadCursor {
            cursor.position = framebufferPoint
            trackpadCursor = cursor
        }
    }

    /// While zoomed in, pans the view so the cursor stays visible.
    private func followCursor() {
        guard var viewport, viewport.zoom > 1 else { return }
        let point = viewport.viewPoint(forFramebufferPoint: session.cursorPosition)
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

    @objc private func handleTouchTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let point = framebufferPoint(recognizer.location(in: self)) else { return }
        setCursorAbsolute(point)
        session.click(at: point)
        layoutCursor()
    }

    @objc private func handleTouchDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let point = framebufferPoint(recognizer.location(in: self)) else { return }
        setCursorAbsolute(point)
        session.doubleClick(at: point)
        layoutCursor()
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
            guard let startPoint = framebufferPoint(start), let current = framebufferPoint(location) else { return }
            setCursorAbsolute(startPoint)
            session.pointerDown(.left, at: startPoint)
            session.pointerMove(to: current)
            setCursorAbsolute(current)
        case .changed:
            guard let current = framebufferPoint(location) else { return }
            setCursorAbsolute(current)
            session.pointerMove(to: current)
        case .ended, .cancelled, .failed:
            let current = framebufferPoint(location) ?? session.cursorPosition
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
            // A real mouse or trackpad click lands where the pointer is.
            guard let point = framebufferPoint(recognizer.location(in: self)) else { return }
            setCursorAbsolute(point)
            session.click(at: point)
            layoutCursor()
            return
        }
        let position = trackpadCursor?.position ?? session.cursorPosition
        if pendingClickPoint != nil {
            // Second tap of a double tap.
            cancelPendingClick()
            session.doubleClick(at: position)
        } else {
            schedulePendingClick(at: position)
        }
        layoutCursor()
    }

    @objc private func handleTrackpadMove(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            if lastTouchWasIndirect {
                let location = recognizer.location(in: self)
                guard let point = framebufferPoint(location) else { return }
                isIndirectDragging = true
                setCursorAbsolute(point)
                session.pointerDown(.left, at: point)
                layoutCursor()
                return
            }
            if dragCandidate, pendingClickPoint != nil {
                // Double tap and drag: the first tap becomes the start of a drag.
                cancelPendingClick()
                isTrackpadDragging = true
                session.pointerDown(.left, at: trackpadCursor?.position ?? session.cursorPosition)
            }
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            moveTrackpadCursor(byViewDelta: translation)
        case .changed:
            if isIndirectDragging {
                guard let point = framebufferPoint(recognizer.location(in: self)) else { return }
                setCursorAbsolute(point)
                session.pointerMove(to: point)
                layoutCursor()
                return
            }
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            moveTrackpadCursor(byViewDelta: translation)
        case .ended, .cancelled, .failed:
            if isIndirectDragging || isTrackpadDragging {
                session.pointerUp(.left, at: trackpadCursor?.position ?? session.cursorPosition)
            }
            isIndirectDragging = false
            isTrackpadDragging = false
            layoutCursor()
        default:
            break
        }
    }

    private func schedulePendingClick(at point: CGPoint) {
        cancelPendingClick()
        pendingClickPoint = point
        pendingClickTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.pendingClickDelay)
            guard !Task.isCancelled else { return }
            self?.flushPendingClick()
        }
    }

    private func flushPendingClick() {
        let point = pendingClickPoint
        pendingClickTask?.cancel()
        pendingClickTask = nil
        pendingClickPoint = nil
        dragCandidate = false
        if let point {
            session.click(at: point)
        }
    }

    private func cancelPendingClick() {
        pendingClickTask?.cancel()
        pendingClickTask = nil
        pendingClickPoint = nil
        dragCandidate = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if !isFirstResponder, canBecomeFirstResponder, !isTornDown {
            becomeFirstResponder()
        }
        let touchCount = event?.allTouches?.count ?? touches.count
        if controlMode == .trackpad, pendingClickPoint != nil, touchCount == 1 {
            // A finger came down soon after a tap: hold the click until we know whether this
            // is a second tap (double click) or the start of a drag.
            pendingClickTask?.cancel()
            pendingClickTask = nil
            dragCandidate = true
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        resolveDragCandidateLater()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        resolveDragCandidateLater()
    }

    private func resolveDragCandidateLater() {
        guard dragCandidate else { return }
        // Let the tap and pan recognizers act first; if neither claimed the held click, send it.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let self, self.dragCandidate, self.pendingClickPoint != nil, !self.isTrackpadDragging else { return }
            self.flushPendingClick()
        }
    }

    // MARK: - Shared gestures

    @objc private func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point: CGPoint
        if controlMode == .trackpad {
            point = trackpadCursor?.position ?? session.cursorPosition
        } else {
            guard let location = framebufferPoint(recognizer.location(in: self)) else { return }
            point = location
            setCursorAbsolute(location)
        }
        session.rightClick(at: point)
        layoutCursor()
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            scrollAccumulator = .zero
            scrollSuppressed = pinchActive
            if controlMode == .trackpad {
                scrollAnchor = trackpadCursor?.position ?? session.cursorPosition
            } else {
                scrollAnchor = framebufferPoint(recognizer.location(in: self)) ?? session.cursorPosition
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
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        panViewport(by: translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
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
        guard recognizer.state == .ended, let point = framebufferPoint(recognizer.location(in: self)) else { return }
        setCursorAbsolute(point)
        session.rightClick(at: point)
        layoutCursor()
    }

    @objc private func handlePointerScroll(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            scrollAccumulator = .zero
            fallthrough
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            emitScroll(translation: translation, at: session.cursorPosition)
        default:
            break
        }
    }

    // MARK: - UIPointerInteractionDelegate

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
