import Foundation
import Network
import os

/// What the up-front download of images is doing.
public enum ImageSyncState: Equatable, Sendable {
    case idle
    case downloading(done: Int, total: Int)
    /// Only large images are left and the connection is expensive; resumes by itself.
    case waitingForWiFi
}

/// Outcome of fetching one image.
enum ImageFetch: Sendable {
    case stored, missing, failed
    /// The server cannot be reached; there is no point in trying the others.
    case unreachable
}

/// Where the sync learns which pictures the stored recipes refer to.
struct StepImageIndex: Sendable {
    /// Every recipe that has pictures in its text.
    var all: @Sendable () -> [UUID: [String]]
    /// Nil if the recipe's text is not stored, so nothing can be said.
    var recipe: @Sendable (UUID) -> [String]?
}

private enum ImageJob: Sendable {
    case photo(UUID, String, RecipeImageSize)
    case step(StepImageRef)
}

extension RecipeImageStore {
    /// Cleans up after deleted and edited recipes, then, if `downloads`, fetches every missing image: thumbnails on any
    /// network, full photos and step pictures when the connection is cheap. Replaces a run already going on.
    /// Resumable: existing files are skipped.
    func startSync(_ recipes: [RecipeSummary], downloads: Bool, steps: StepImageIndex) {
        guard directory != nil else { return }
        state.withLock { s in
            s.sync?.cancel()
            s.generation += 1
            let generation = s.generation
            s.sync = Task(priority: .utility) { [weak self] in await self?.run(recipes, downloads: downloads, steps: steps, generation: generation) }
        }
    }

    func stopSync() {
        state.withLock { s in
            s.sync?.cancel(); s.sync = nil
            s.generation += 1
            syncContinuation.yield(.idle)
        }
    }

    /// For tests: returns when the current run has ended.
    func waitForSync() async { await state.withLock { $0.sync }?.value }

    private func report(_ value: ImageSyncState, _ generation: Int) {
        state.withLock { s in if s.generation == generation { syncContinuation.yield(value) } }
    }

    private func run(_ recipes: [RecipeSummary], downloads: Bool, steps: StepImageIndex, generation: Int) async {
        cleanUp(keeping: recipes, steps: steps)
        guard downloads, !Task.isCancelled else { return report(.idle, generation) }

        var thumbnails: [ImageJob] = [], large: [ImageJob] = []
        for r in recipes {
            guard let version = r.imageVersion else { continue }
            if needsPhoto(r.id, version, .thumbnail) { thumbnails.append(.photo(r.id, version, .thumbnail)) }
            if needsPhoto(r.id, version, .full) { large.append(.photo(r.id, version, .full)) }
        }
        let sources = steps.all()
        for r in recipes {
            var seen = Set<String>()
            for source in sources[r.id] ?? [] where seen.insert(source).inserted {
                let ref = StepImageRef(recipeID: r.id, source: source, updatedAt: r.updatedAt)
                if needsDownload(ref) { large.append(.step(ref)) }
            }
        }
        let total = thumbnails.count + large.count
        var done = 0
        var reported = Date.distantPast

        /// Returns the jobs not started; nil if the run should end.
        func fetch(_ jobs: [ImageJob], requireCheapNetwork: Bool) async -> [ImageJob]? {
            report(.downloading(done: done, total: total), generation)
            var next = 0, unreachable = false
            await withTaskGroup(of: ImageFetch.self) { group in
                func launch() {
                    guard !Task.isCancelled, !unreachable, !(requireCheapNetwork && network.isExpensive), next < jobs.count else { return }
                    let job = jobs[next]; next += 1
                    group.addTask { [self] in await perform(job) }
                }
                for _ in 0..<4 { launch() }
                while let result = await group.next() {
                    done += 1
                    if result == .unreachable { unreachable = true }
                    if Date().timeIntervalSince(reported) > 0.25, !(requireCheapNetwork && network.isExpensive) {
                        reported = Date()
                        report(.downloading(done: done, total: total), generation)
                    }
                    launch()
                }
            }
            return unreachable || Task.isCancelled ? nil : Array(jobs.dropFirst(next))
        }

        if !thumbnails.isEmpty, await fetch(thumbnails, requireCheapNetwork: false) == nil { return report(.idle, generation) }
        while !large.isEmpty, !Task.isCancelled {
            if network.isExpensive {
                report(.waitingForWiFi, generation)
                await network.waitUntilCheap()
                continue
            }
            guard let rest = await fetch(large, requireCheapNetwork: true) else { break }
            large = rest
        }
        report(.idle, generation)
    }

    private func perform(_ job: ImageJob) async -> ImageFetch {
        switch job {
        case .photo(let id, let version, let size): await download(id, version, size)
        case .step(let ref): await downloadStep(ref)
        }
    }

    private func cleanUp(keeping recipes: [RecipeSummary], steps: StepImageIndex) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let ids = Set(recipes.map(\.id))
        var withSteps = Set<UUID>()
        for name in names {
            guard let id = UUID(uuidString: String(name.prefix(36))) else { continue }
            if !ids.contains(id) { try? FileManager.default.removeItem(at: directory.appending(path: name)) }
            else if name.dropFirst(36).hasPrefix("_step-") { withSteps.insert(id) }
        }
        for id in withSteps {
            if let sources = steps.recipe(id) { removeStepImages(of: id, keeping: sources) }
        }
    }
}

/// Tracks whether the current network is expensive (cellular, hotspot) or in Low Data Mode.
final class NetworkPolicy: Sendable {
    private struct State: Sendable {
        var expensive = false
        var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]
    }
    private let monitor: NWPathMonitor?
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Without `monitoring`, tests set the state themselves.
    init(monitoring: Bool = true) {
        monitor = monitoring ? NWPathMonitor() : nil
        monitor?.pathUpdateHandler = { [state] path in Self.update(state, path.isExpensive || path.isConstrained) }
        monitor?.start(queue: DispatchQueue(label: "mealie.network-policy", qos: .utility))
    }

    var isExpensive: Bool { state.withLock(\.expensive) }
    func set(expensive: Bool) { Self.update(state, expensive) }
    func stop() { monitor?.cancel() }

    private static func update(_ state: OSAllocatedUnfairLock<State>, _ expensive: Bool) {
        state.withLock { s in
            s.expensive = expensive
            guard !expensive else { return }
            for waiter in s.waiting.values { waiter.finish() }
            s.waiting = [:]
        }
    }

    /// Returns at once on a cheap network, and when the calling task is cancelled.
    func waitUntilCheap() async {
        let id = UUID()
        let stream = AsyncStream<Void> { continuation in
            state.withLock { s in
                if s.expensive { s.waiting[id] = continuation } else { continuation.finish() }
            }
        }
        for await _ in stream {}
        state.withLock { _ = $0.waiting.removeValue(forKey: id) }
    }
}
