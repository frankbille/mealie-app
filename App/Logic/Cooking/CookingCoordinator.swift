import Foundation
import Observation

struct CookingTarget: Identifiable, Hashable {
    let id = UUID()
    var recipeID: UUID
    var scale: Double = 1
    /// Ignore saved progress and begin at the ingredient checklist.
    var fresh = false
    var page: Int?
}

/// Presents the preparation view from anywhere in the app.
@MainActor @Observable
final class CookingCoordinator {
    var target: CookingTarget?
    /// A page for the preparation view that is already open to turn to.
    var requestedPage: Int?

    /// Opens cooking where the timer was started.
    func show(_ timer: CookTimer) {
        if target?.recipeID == timer.recipeID { requestedPage = timer.stepIndex + 1 }
        else { cook(timer.recipeID, page: timer.stepIndex + 1) }
    }

    func cook(_ recipeID: UUID, scale: Double = 1, fresh: Bool = false, page: Int? = nil) {
        target = CookingTarget(recipeID: recipeID, scale: scale, fresh: fresh, page: page)
    }
}
