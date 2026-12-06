import Foundation
import CoreGraphics

public struct ViewportTransform: Equatable, Sendable {
    public var framebufferSize: CGSize
    public var viewSize: CGSize
    public private(set) var zoom: CGFloat
    public private(set) var offset: CGPoint

    public static let minZoom: CGFloat = 1
    public static let maxZoom: CGFloat = 8

    public init(framebufferSize: CGSize, viewSize: CGSize) {
        self.framebufferSize = framebufferSize
        self.viewSize = viewSize
        self.zoom = 1
        self.offset = .zero
    }

    private var isDegenerate: Bool {
        return framebufferSize.width <= 0 || framebufferSize.height <= 0
            || viewSize.width <= 0 || viewSize.height <= 0
    }

    /// Points in the view per framebuffer pixel at zoom 1 (aspect fit).
    private var fitScale: CGFloat {
        if isDegenerate { return 0 }
        return min(viewSize.width / framebufferSize.width, viewSize.height / framebufferSize.height)
    }

    private func contentSize(forZoom z: CGFloat) -> CGSize {
        let s = fitScale * z
        return CGSize(width: framebufferSize.width * s, height: framebufferSize.height * s)
    }

    private func clampedOffset(_ proposed: CGPoint, content: CGSize) -> CGPoint {
        let limitX = max(0, (content.width - viewSize.width) / 2)
        let limitY = max(0, (content.height - viewSize.height) / 2)
        return CGPoint(x: min(max(proposed.x, -limitX), limitX),
                       y: min(max(proposed.y, -limitY), limitY))
    }

    public var displayRect: CGRect {
        if isDegenerate { return .zero }
        let content = contentSize(forZoom: zoom)
        let pan = clampedOffset(offset, content: content)
        let originX = (viewSize.width - content.width) / 2 + pan.x
        let originY = (viewSize.height - content.height) / 2 + pan.y
        return CGRect(x: originX, y: originY, width: content.width, height: content.height)
    }

    public func framebufferPoint(forViewPoint p: CGPoint) -> CGPoint {
        let rect = displayRect
        if rect.width <= 0 || rect.height <= 0 { return .zero }
        let scaleX = rect.width / framebufferSize.width
        let scaleY = rect.height / framebufferSize.height
        let x = (p.x - rect.minX) / scaleX
        let y = (p.y - rect.minY) / scaleY
        return CGPoint(x: min(max(x, 0), framebufferSize.width.nextDown),
                       y: min(max(y, 0), framebufferSize.height.nextDown))
    }

    public func viewPoint(forFramebufferPoint p: CGPoint) -> CGPoint {
        let rect = displayRect
        if rect.width <= 0 || rect.height <= 0 { return .zero }
        let scaleX = rect.width / framebufferSize.width
        let scaleY = rect.height / framebufferSize.height
        return CGPoint(x: rect.minX + p.x * scaleX, y: rect.minY + p.y * scaleY)
    }

    public mutating func pan(by delta: CGSize) {
        if isDegenerate {
            offset = .zero
            return
        }
        let current = clampedOffset(offset, content: contentSize(forZoom: zoom))
        let proposed = CGPoint(x: current.x + delta.width, y: current.y + delta.height)
        offset = clampedOffset(proposed, content: contentSize(forZoom: zoom))
    }

    public mutating func zoom(by scale: CGFloat, around anchor: CGPoint) {
        let newZoom = min(max(zoom * scale, ViewportTransform.minZoom), ViewportTransform.maxZoom)
        if isDegenerate {
            zoom = newZoom
            offset = .zero
            return
        }
        let oldRect = displayRect
        let fractionX = (anchor.x - oldRect.minX) / oldRect.width
        let fractionY = (anchor.y - oldRect.minY) / oldRect.height

        let newContent = contentSize(forZoom: newZoom)
        let newOriginX = anchor.x - fractionX * newContent.width
        let newOriginY = anchor.y - fractionY * newContent.height
        let proposed = CGPoint(x: newOriginX - (viewSize.width - newContent.width) / 2,
                               y: newOriginY - (viewSize.height - newContent.height) / 2)
        zoom = newZoom
        offset = clampedOffset(proposed, content: newContent)
    }

    public mutating func reset() {
        zoom = 1
        offset = .zero
    }

    /// How the remote screen is scaled into the view.
    public enum Scaling: Equatable, Sendable {
        /// The whole remote screen is visible (zoom 1).
        case fit
        /// The remote screen covers the view; the overflow can be panned.
        case fill
        /// One framebuffer pixel per device pixel on a display with this scale (for example 3).
        case actualSize(screenScale: CGFloat)
    }

    /// Applies a scaling mode, centring the remote screen.
    public mutating func apply(_ scaling: Scaling) {
        offset = .zero
        guard !isDegenerate else {
            zoom = 1
            return
        }
        let target: CGFloat
        switch scaling {
        case .fit:
            target = 1
        case .fill:
            target = max(viewSize.width / framebufferSize.width,
                         viewSize.height / framebufferSize.height) / fitScale
        case .actualSize(let screenScale):
            target = (1 / max(screenScale, 1)) / fitScale
        }
        zoom = min(max(target, ViewportTransform.minZoom), ViewportTransform.maxZoom)
    }
}
