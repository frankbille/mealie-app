import MealieKit
import SwiftUI

/// Recipe photo that fills its container, with a warm placeholder. Never flickers for cached photos.
struct RecipeImage: View {
    let id: UUID
    let version: String?
    var size: RecipeImageSize = .thumbnail
    @Environment(RecipeStore.self) private var store
    @State private var loaded: (key: String, image: CGImage)?

    private var key: String { "\(id)\(version ?? "")\(size)" }

    var body: some View {
        let image = loaded?.key == key ? loaded?.image : nil
        Color.clear
            .overlay {
                if let image = image ?? store.images.cachedImage(for: id, version: version, size: size)
                    ?? store.images.cachedImage(for: id, version: version, size: .thumbnail) {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay { Image(systemName: "fork.knife").font(.title).foregroundStyle(Theme.accent.opacity(0.6)) }
                }
            }
            .clipped()
            .task(id: key) {
                let key = key
                if let image = await store.images.image(for: id, version: version, size: size) { loaded = (key, image) }
            }
    }
}
