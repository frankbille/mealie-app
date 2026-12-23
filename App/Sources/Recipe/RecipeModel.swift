import Foundation
import MealieKit
import Observation

/// View state for the recipe page. The detail is read once and again only when the store reports a change.
@MainActor @Observable
final class RecipeModel {
    enum Loading { case idle, loading, failed }

    private(set) var detail: RecipeDetail? { didSet { prepare() } }
    private(set) var summary: RecipeSummary?
    private(set) var loading = Loading.idle
    private(set) var sections: [IngredientSection] = []
    private(set) var stepTimers: [[StepTimerParser.Match]] = []
    var checked: Set<UUID> = []
    var descriptionExpanded = false
    /// 1 = as written.
    var scale: Double = 1 {
        didSet {
            Self.rememberedScales[recipeID] = scale
            // A cooking session in progress must follow, or "Continue cooking" would show other quantities than this page.
            let store = CookingProgressStore()
            if var progress = store.load(recipeID) { progress.scale = scale; store.save(progress) }
        }
    }

    @ObservationIgnored private var recipeID = UUID()
    @ObservationIgnored private var bound = false
    private static var rememberedScales: [UUID: Double] = [:]

    static let steppedScales: [Double] = [0.5, 1, 2, 3, 4, 6]

    /// Called from the first body evaluation so the first frame already has content.
    func bind(store: RecipeStore, id: UUID) {
        guard !bound else { return }
        bound = true
        recipeID = id
        scale = CookingProgressStore().load(id)?.scale ?? Self.rememberedScales[id] ?? 1
        summary = store.summary(for: id)
        detail = store.detail(for: id)
    }

    /// Re-reads after the store's `updatedAt` changes, and downloads a recipe that is not stored yet.
    func refresh(store: RecipeStore) async {
        summary = store.summary(for: recipeID)
        if let local = store.detail(for: recipeID) {
            if local != detail { detail = local }
            return
        }
        guard detail == nil else { return }
        loading = .loading
        do { detail = try await store.loadDetail(for: recipeID); loading = .idle } catch { loading = .failed }
    }

    var title: String { detail?.name ?? summary?.name ?? "" }
    var hasPhoto: Bool { (detail?.imageVersion ?? summary?.imageVersion) != nil }
    var imageVersion: String? { detail?.imageVersion ?? summary?.imageVersion }
    var baseServings: Double? { (detail?.servings ?? summary?.servings).flatMap { $0 > 0 ? $0 : nil } }
    var scaledServings: Double? { baseServings.map { $0 * scale } }

    func stepUp() { move(+1) }
    func stepDown() { move(-1) }

    var canStepDown: Bool { baseServings != nil ? (scaledServings ?? 1) > 1.01 : Self.steppedScales.contains { $0 < scale - 0.001 } }

    private func move(_ direction: Int) {
        if let base = baseServings {
            let next = ((scaledServings ?? base).rounded() + Double(direction))
            scale = max(1, next) / base
        } else if let target = direction > 0 ? Self.steppedScales.first(where: { $0 > scale + 0.001 })
                    : Self.steppedScales.last(where: { $0 < scale - 0.001 }) {
            scale = target
        } else if direction > 0 { scale += 1 }
    }

    var shareText: String {
        guard let detail else { return title }
        let lines = detail.ingredients.map { "• " + IngredientFormatter.parts(for: $0, scale: 1).flatText }
        return ([detail.name, ""] + lines).joined(separator: "\n")
    }

    private func prepare() {
        sections = IngredientSection.group(detail?.ingredients ?? [])
        stepTimers = (detail?.steps ?? []).map {
            var seen = Set<Int>()
            return StepTimerParser.timers(in: MarkdownBlocks.clean($0.text)).filter { seen.insert($0.seconds).inserted }
        }
    }
}

extension IngredientFormatter.Parts {
    var flatText: String { [quantity, name].compactMap { $0 }.joined(separator: " ") + (note.map { ", \($0)" } ?? "") }
}
