import Foundation

/// Sending cookings and ratings. The store writes while requests are under way, so each step reads the row again
/// and only writes what stays true if it did.
extension SyncEngine {
    func sendMadeAndRatings() async throws {
        let made = try database.madeRows(), ratings = try database.ratingOutbox()
        defer {
            try? database.pruneMade(before: Date().addingTimeInterval(-2 * 86_400))
            if !made.isEmpty || !ratings.isEmpty { publishLibrary() }
        }
        for row in made {
            do { try await send(made: row.id) } catch let error as MealieError where !error.stopsSync { continue }
        }
        for entry in ratings {
            guard let slug = database.slug(for: entry.id) else { try database.clearRating(entry.id, sent: entry.rating, store: false); continue }
            do {
                try await client.setRating(userID: userID, slug: slug, to: entry.rating)
                try database.clearRating(entry.id, sent: entry.rating, store: true)
            } catch MealieError.notFound {
                try database.clearRating(entry.id, sent: entry.rating, store: false)
            } catch let error as MealieError where !error.stopsSync {
                continue
            }
        }
    }

    private func send(made id: UUID) async throws {
        guard var row = try database.madeRow(id) else { return }
        guard let slug = database.slug(for: row.recipeID) else { return try database.removeMade(row) }
        if row.deleted { return try await takeBack(row, slug: slug) }

        if row.eventID == nil {
            let retry = row.attempted
            guard try database.markMadeAttempted(id), let current = try database.madeRow(id) else { return }
            // The response to an earlier attempt may have been lost.
            if retry, let found = try await client.madeEvent(recipeID: current.recipeID, madeAt: current.madeAt, userID: userID) {
                try database.setMadeEvent(id, eventID: found.id, sentNote: found.message)
            } else {
                let eventID = try await client.createMadeEvent(recipeID: current.recipeID, subject: current.subject,
                                                               message: current.note, madeAt: current.madeAt)
                try database.setMadeEvent(id, eventID: eventID, sentNote: current.note)
            }
        }

        guard let current = try database.madeRow(id), !current.deleted else { return }
        row = current
        if let eventID = row.eventID, row.note != row.sentNote {
            do { try await client.updateEvent(eventID, subject: row.subject, message: row.note) } catch MealieError.notFound {
                return try database.removeMade(row) // deleted in Mealie: don't bring it back
            }
            try database.setMadeEvent(id, eventID: eventID, sentNote: row.note)
        }

        guard let current = try database.madeRow(id), !current.deleted, !current.lastMadeSent else { return }
        let server: Date?, previous: Date?
        do {
            server = try await client.householdRecipe(slug: slug).lastMade
            previous = server
        } catch MealieError.notFound {
            // Older servers can't be asked.
            server = nil
            previous = database.serverLastMade(of: current.recipeID)
        }
        // A later date (Mealie's web page registers 23:59:59) is not moved back.
        if let server, server >= current.madeAt { return try database.markLastMadeSent(current, server: server) }
        try database.setPreviousLastMade(id, previous)
        do { try await client.setLastMade(slug: slug, to: current.madeAt) } catch MealieError.notFound {
            return try database.removeMade(current)
        }
        try database.markLastMadeSent(current, server: current.madeAt)
    }

    private func takeBack(_ row: AppDatabase.MadeRow, slug: String) async throws {
        var eventID = row.eventID
        if eventID == nil, row.attempted {
            eventID = try await client.madeEvent(recipeID: row.recipeID, madeAt: row.madeAt, userID: userID)?.id
        }
        if let eventID {
            do { try await client.deleteEvent(eventID) } catch MealieError.notFound {}
        }
        // The date is only put back if it is still ours. Asked even when not marked sent: that response may have been lost.
        var server: Date?? = .none
        var isOurs = false
        do {
            let date = try await client.householdRecipe(slug: slug).lastMade
            server = .some(date)
            isOurs = date == row.madeAt
        } catch MealieError.notFound {
            isOurs = row.lastMadeSent
        }
        if isOurs {
            do {
                try await client.setLastMade(slug: slug, to: row.previousLastMade)
                server = .some(row.previousLastMade)
            } catch let error as MealieError where !error.stopsSync {}
        }
        try database.removeMade(row, server: server)
    }
}
