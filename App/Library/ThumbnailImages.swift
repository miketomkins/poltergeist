import SwiftUI
import UIKit
import PoltergeistCore

/// Decoded last-frame thumbnails for the library, backed by `ThumbnailStore` files.
@MainActor
@Observable
final class ThumbnailImages {
    private(set) var images: [UUID: UIImage] = [:]
    @ObservationIgnored private let store: ThumbnailStore

    /// Longest edge of a stored thumbnail, in pixels. Enough for a sharp card on an iPad and
    /// for the blurred connecting background.
    static let maxPixelEdge: CGFloat = 720

    init(store: ThumbnailStore) {
        self.store = store
    }

    func image(for screenID: UUID) -> UIImage? {
        images[screenID]
    }

    /// Loads thumbnails for these screens that are not decoded yet.
    func preload(_ screenIDs: [UUID]) {
        for id in screenIDs where images[id] == nil {
            if let data = store.data(for: id), let image = UIImage(data: data) {
                images[id] = image
            }
        }
    }

    /// Re-reads one screen's thumbnail after a session wrote a new frame.
    func reload(_ screenID: UUID) {
        if let data = store.data(for: screenID), let image = UIImage(data: data) {
            images[screenID] = image
        } else {
            images[screenID] = nil
        }
    }

    // MARK: Capture

    /// Downscales a framebuffer frame and writes it as the screen's thumbnail.
    static func capture(_ frame: CGImage, for screenID: UUID, into store: ThumbnailStore) {
        guard let data = jpegData(from: frame) else { return }
        try? store.save(data, for: screenID)
    }

    /// Reads the stored thumbnail straight from disk, for the connecting overlay.
    static func load(for screenID: UUID, from store: ThumbnailStore) -> UIImage? {
        store.data(for: screenID).flatMap(UIImage.init(data:))
    }

    private static func jpegData(from frame: CGImage) -> Data? {
        let width = CGFloat(frame.width)
        let height = CGFloat(frame.height)
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, maxPixelEdge / max(width, height))
        let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: frame).draw(in: CGRect(origin: .zero, size: size))
        }
        return image.jpegData(compressionQuality: 0.7)
    }
}
