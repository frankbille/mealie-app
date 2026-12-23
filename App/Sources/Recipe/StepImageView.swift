import MealieKit
import SwiftUI

/// What pictures inside recipe text need. Set on the views that show a recipe's steps and notes.
struct RecipeImageContext {
    var images: RecipeImageStore
    var recipeID: UUID
    var updatedAt: Date?
    var maxHeight: CGFloat
}

extension EnvironmentValues {
    @Entry var recipeImages: RecipeImageContext?
}

extension View {
    func recipeImages(_ store: RecipeStore?, recipeID: UUID, maxHeight: CGFloat = 360) -> some View {
        environment(\.recipeImages, store.map {
            RecipeImageContext(images: $0.images, recipeID: recipeID, updatedAt: $0.summary(for: recipeID)?.updatedAt, maxHeight: maxHeight)
        })
    }
}

/// A picture in a step or note, as wide as the text but never taller than the context allows. Tap to view large.
struct StepImageView: View {
    let source: String
    let alt: String
    @Environment(\.recipeImages) private var context
    @State private var loaded: (source: String, image: CGImage)?
    @State private var unavailable = false
    @State private var enlarged = false

    var body: some View {
        if let context {
            let ref = StepImageRef(recipeID: context.recipeID, source: source, updatedAt: context.updatedAt)
            let image = (loaded?.source == source ? loaded?.image : nil) ?? context.images.cachedStepImage(ref)
            content(image, ref: ref, context: context)
                .task(id: ref) {
                    unavailable = false
                    if let image = await context.images.stepImage(ref) { loaded = (source, image) } else { unavailable = true }
                    if let newer = await context.images.refreshStepImage(ref) { loaded = (source, newer); unavailable = false }
                }
        }
    }

    private var label: String { alt.isEmpty ? String(localized: "Image") : alt }

    @ViewBuilder private func content(_ image: CGImage?, ref: StepImageRef, context: RecipeImageContext) -> some View {
        if let image {
            Button { enlarged = true } label: {
                FittedImageLayout(size: CGSize(width: image.width, height: image.height), maxHeight: context.maxHeight) {
                    Image(decorative: image, scale: 1).resizable()
                }
                .clipShape(.rect(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
            .accessibilityHint("Shows the image large")
            .accessibilityIdentifier("step-image")
            .fullScreenCover(isPresented: $enlarged) { ImageViewer(image: image, label: label) }
        } else if unavailable {
            Label(alt.isEmpty ? String(localized: "Image not available") : alt, systemImage: "photo")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 88)
                .background(.fill.tertiary, in: .rect(cornerRadius: 14))
        } else {
            // The right shape at once when the file is here; 4:3 until it has been downloaded.
            FittedImageLayout(size: context.images.stepImageSize(ref) ?? CGSize(width: 4, height: 3), maxHeight: context.maxHeight) {
                Rectangle().fill(.fill.tertiary).overlay { ProgressView() }
            }
            .clipShape(.rect(cornerRadius: 14))
            .accessibilityLabel(label)
        }
    }
}

/// The offered width, or less where the height limit requires it.
private struct FittedImageLayout: Layout {
    let size: CGSize
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ratio = max(0.05, size.width / max(1, size.height))
        let widest = maxHeight * ratio
        let width = min(proposal.width ?? widest, widest)
        return CGSize(width: width, height: width / ratio)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// Full screen with pinch and double-tap zoom.
private struct ImageViewer: View {
    let image: CGImage
    let label: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomableImage(image: UIImage(cgImage: image), label: label)
            .ignoresSafeArea()
            .background(.black)
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 30, height: 30) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).padding()
                    .accessibilityLabel("Close")
            }
            .environment(\.colorScheme, .dark)
            .accessibilityAction(.escape) { dismiss() }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let label: String

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image: image, label: label) }
    func updateUIView(_ view: ZoomScrollView, context: Context) {}
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView

    init(image: UIImage, label: String) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = label
        picture.accessibilityIdentifier = "enlarged-image"
        addSubview(picture)
        delegate = self
        maximumZoomScale = 5
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        let double = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1 { picture.frame = bounds; contentSize = bounds.size }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    @objc private func toggleZoom() { setZoomScale(zoomScale > 1 ? 1 : 2.5, animated: true) }
}
