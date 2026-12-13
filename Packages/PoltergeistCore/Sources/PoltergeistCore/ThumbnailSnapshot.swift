import CoreGraphics

/// A bounded, independent bitmap. A session's CGImage wraps mutable VNC surface
/// memory, so retaining the image or handing it to a background task is unsafe.
public enum ThumbnailSnapshot {
    public static func make(from frame: CGImage) -> CGImage? {
        let edge = max(frame.width, frame.height)
        guard frame.width > 0, frame.height > 0 else { return nil }
        let scale = min(1, 720.0 / Double(edge))
        let width = max(1, Int((Double(frame.width) * scale).rounded()))
        let height = max(1, Int((Double(frame.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
