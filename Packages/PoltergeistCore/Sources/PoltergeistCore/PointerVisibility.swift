import Foundation

/// Decides whether the iPadOS pointer (mouse or trackpad) is hidden over the remote screen.
public enum PointerVisibility {
    /// The local pointer is hidden only while the remote cursor image is drawn in its place.
    /// Without a remote image (the server sent none, or an empty one), hiding it would leave
    /// nothing on screen to show where the pointer is.
    public static func hidesSystemPointer(observeOnly: Bool,
                                          hasViewport: Bool,
                                          hasRemoteCursorImage: Bool) -> Bool {
        !observeOnly && hasViewport && hasRemoteCursorImage
    }
}
