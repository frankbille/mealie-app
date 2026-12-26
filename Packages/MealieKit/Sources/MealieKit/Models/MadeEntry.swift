import Foundation

/// One time a recipe was cooked, registered on this device. On the server it is an event on the recipe's timeline
/// plus the household's "last made" date, the same as "I Made This" on Mealie's own pages.
public struct MadeEntry: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var recipeID: UUID
    /// Whole seconds, so it compares equal to what the server returns.
    public var madeAt: Date
    public var note: String

    /// How long an entry can be changed or undone here. Finishing the recipe again within this time is the same cooking.
    public static let lifetime: TimeInterval = 12 * 3600

    public init(id: UUID = UUID(), recipeID: UUID, madeAt: Date = .now, note: String = "") {
        self.id = id; self.recipeID = recipeID; self.note = note
        self.madeAt = Date(timeIntervalSince1970: madeAt.timeIntervalSince1970.rounded(.down))
    }
}
