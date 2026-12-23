import CoreGraphics
import Foundation

public enum RecipeImageSize: Sendable { case thumbnail, full }

/// Memory + disk cache for recipe photos, decoded and downsampled off the main thread.
/// STUB: public signatures are the contract; the core agent replaces the internals.
public final class RecipeImageStore: Sendable {
    init() {}

    /// Already-decoded image, for flicker-free first frames while scrolling.
    public func cachedImage(for id: UUID, version: String?, size: RecipeImageSize) -> CGImage? { nil }

    /// Memory, then disk, then network. Nil if there is no photo or it is unavailable offline;
    /// `.full` falls back to the thumbnail when only that is available.
    public func image(for id: UUID, version: String?, size: RecipeImageSize) async -> CGImage? { nil }
}
