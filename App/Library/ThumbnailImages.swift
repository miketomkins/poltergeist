import SwiftUI
import UIKit
import PoltergeistCore

/// Decoded last-frame thumbnails for the library, backed by `ThumbnailStore` files.
@MainActor
@Observable
final class ThumbnailImages {
    private(set) var images: [UUID: UIImage] = [:]
    @ObservationIgnored private let library: LibraryStore
    private var store: ThumbnailStore { library.thumbnails }

    init(library: LibraryStore) {
        self.library = library
    }

    func image(for screenID: UUID) -> UIImage? {
        images[library.previewCacheKey(for: screenID)]
    }

    /// SwiftUI cancels this task when the library changes. An in-flight read
    /// cannot repopulate a deleted entry or overwrite a newly published frame.
    func preload(_ screenIDs: [UUID]) async {
        guard !Task.isCancelled else { return }
        let keep = Set(screenIDs.map { library.previewCacheKey(for: $0) })
        images = images.filter { keep.contains($0.key) }
        for id in screenIDs {
            let key = library.previewCacheKey(for: id)
            guard images[key] == nil else { continue }
            guard !Task.isCancelled else { return }
            let image = await Self.read(key, from: store)
            guard !Task.isCancelled else { return }
            if key == library.previewCacheKey(for: id), images[key] == nil, let image {
                images[key] = image
            }
        }
    }

    private nonisolated static func read(_ id: UUID, from store: ThumbnailStore) async -> UIImage? {
        guard let data = store.data(for: id) else { return nil }
        return UIImage(data: data)
    }

    func beginCapture(for screenID: UUID) -> ThumbnailStore.Capture {
        store.beginCapture(for: library.previewCacheKey(for: screenID))
    }

    func capture(_ frame: CGImage, for capture: ThumbnailStore.Capture) {
        guard let snapshot = ThumbnailSnapshot.make(from: frame) else { return }

        // Keep only the small immutable bitmap alive past disconnect. JPEG encoding and
        // protected writes can finish after dismissal without rereading the file on main.
        Task.detached(priority: .utility) { [weak self, store] in
            guard store.isCurrent(capture),
                  let data = UIImage(cgImage: snapshot).jpegData(compressionQuality: 0.7),
                  (try? store.save(data, ifCurrent: capture)) == true,
                  let image = UIImage(data: data) else { return }
            await self?.publish(image, for: capture)
        }
    }

    private func publish(_ image: UIImage, for capture: ThumbnailStore.Capture) {
        guard store.isLastWritten(capture) else { return }
        images[capture.screenID] = image
    }
}
