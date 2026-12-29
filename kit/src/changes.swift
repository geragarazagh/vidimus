import Foundation
import Observation

/// The changes made here that the site does not know of yet. They go one after another, in the order they were made: a
/// like and its taking back, two moves of one song, sent side by side could arrive the other way round.
@MainActor @Observable final class Changes {
    struct Failure {
        var what: String
        var error: Error
        /// As it is told: «Hello was not added to Songs. No connection.»
        var told: String { what.isEmpty ? error.localizedDescription : "\(what) \(error.localizedDescription)" }
    }
    private struct Change {
        var what: String
        var by: String
        var work: @MainActor () async throws -> Void
        var back: @MainActor () -> Void
    }
    /// How many are not answered yet.
    private(set) var count = 0
    @ObservationIgnored private var line: [Change] = []
    @ObservationIgnored private var under: Change?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var failed: [Failure] = []
    @ObservationIgnored private var closing = false

    /// Errors that the next changes of the same account would only meet again (it is signed out, no answer comes):
    /// those
    /// are not sent any more. Any other failure stops nothing but itself.
    @ObservationIgnored var halts: (Error) -> Bool = { _ in false }
    /// Told after the last one of a row, with those that failed.
    @ObservationIgnored var done: ([Failure]) -> Void = { _ in }

    /// `what`: what is said of it if it fails; `by`: whose change it is; `back`: takes it off the screen again.
    func make(
        _ what: String = "", by: String = "", back: @escaping @MainActor () -> Void = {},
        _ work: @escaping @MainActor () async throws -> Void
    ) {
        line.append(Change(what: what, by: by, work: work, back: back))
        count += 1
        if running == nil { running = Task { await run() } }
    }
    private func run() async {
        var shut: [String: Error] = [:]
        while !line.isEmpty {
            let c = line.removeFirst()
            under = c
            do {
                if let e = shut[c.by] { throw e }
                try await c.work()
            } catch {
                if halts(error) { shut[c.by] = error }
                c.back()
                failed.append(Failure(what: c.what, error: error))
            }
            under = nil
            count -= 1
        }
        running = nil
        if closing { return }  // who closes the app tells of them
        let f = failed
        failed = []
        done(f)
    }
    /// Before the app closes: waited for so long, then what has not arrived.
    func settle(within seconds: Double) async -> [String] {
        closing = true
        _ = try? await within(seconds) { @MainActor [self] in while let r = running { await r.value } }
        let l = failed.map(\.told) + ([under].compactMap(\.self) + line).map { "\($0.what) No answer yet." }
        closing = false
        return l
    }
}

/// The work, or `Late` after so many seconds. A task group would wait for work that does not hear a cancel.
func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let once = Once()
    let t = Task<T, any Error> { try await work() }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { c in
            Task {
                let r = await t.result
                if once.take() { c.resume(with: r) }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if once.take() {
                    t.cancel()
                    c.resume(throwing: Late())
                }
            }
        }
    } onCancel: {
        t.cancel()
    }
}
struct Late: Error {}
private final class Once: @unchecked Sendable {  // @unchecked: its one flag is behind the lock
    private var done = false
    private let lock = NSLock()
    func take() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}
