import Foundation
import os

/// Shared data-protection policy for files the app writes (library, thumbnails).
public enum StorageProtection {
    /// Atomic writes with complete file protection: the file is unreadable while the device is locked.
    public static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtection]

    static let logger = Logger(subsystem: "com.miketomkins.poltergeist", category: "storage")

    /// Raises an existing file written by an older build to complete protection. Best effort:
    /// a missing file or a platform without data protection is not an error.
    public static func protectExisting(_ url: URL) {
        #if os(iOS)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return }
        do {
            try fileManager.setAttributes([.protectionKey: FileProtectionType.complete],
                                          ofItemAtPath: url.path)
        } catch {
            logger.error("Could not raise file protection on \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }
}
