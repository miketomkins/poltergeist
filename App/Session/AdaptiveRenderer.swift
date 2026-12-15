import UIKit
import PoltergeistCore

/// One per canvas. The only asynchronous work is an idle timer. It never holds a VNC image.
@MainActor
final class AdaptiveRenderer {
    private var policy = AdaptiveResolution()
    private var restore: Task<Void, Never>?
    private var retryAfter: CFTimeInterval = 0

    func reset() {
        restore?.cancel()
        restore = nil
        policy = AdaptiveResolution()
        retryAfter = 0
    }

    func render(_ image: CGImage?, dirty: CGRect, enabled: Bool, on layer: CALayer,
                current: @escaping @MainActor () -> CGImage?) {
        guard enabled, let image else {
            reset()
            present(image, on: layer)
            return
        }
        let now = CACurrentMediaTime()
        guard now >= retryAfter else {
            present(image, on: layer)
            return
        }
        let size = CGSize(width: image.width, height: image.height)
        switch policy.update(size: size, dirty: dirty, at: now) {
        case .full:
            restore?.cancel()
            restore = nil
            present(image, on: layer)
        case .coalesce:
            break
        case let .reduced(width, height):
            PerformanceProbe.beginDraw()
            // The provider retains mutable engine pixels. Sample inline during the same
            // main-actor update as the ordinary layer assignment, never on a worker queue.
            let reduced = sample(image, width: width, height: height)
            if reduced == nil || CACurrentMediaTime() - now > 0.008 {
                // Allocation failure or an expensive sample must not punish every update.
                reset()
                retryAfter = now + 3
                assign(image, to: layer)
            } else {
                assign(reduced, to: layer)
                scheduleRestore(on: layer, current: current)
            }
            PerformanceProbe.endDraw()
        }
    }

    private func scheduleRestore(on layer: CALayer, current: @escaping @MainActor () -> CGImage?) {
        guard restore == nil else { return }
        restore = Task { @MainActor [weak self, weak layer] in
            while !Task.isCancelled {
                guard let delay = self?.policy.timeUntilFull(at: CACurrentMediaTime()) else { return }
                if delay <= 0 { break }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.restore = nil
            self.policy = AdaptiveResolution()
            if let layer { self.present(current(), on: layer) }
        }
    }

    private func present(_ image: CGImage?, on layer: CALayer) {
        PerformanceProbe.beginDraw()
        assign(image, to: layer)
        PerformanceProbe.endDraw()
    }

    private func assign(_ image: CGImage?, to layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    private func sample(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let bitmap = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        bitmap.interpolationQuality = .low
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bitmap.makeImage()
    }
}
