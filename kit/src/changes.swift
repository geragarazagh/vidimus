import Foundation
import Observation

/// The changes made here that the site does not know of yet. They go one after another, in the order they were made: a
/// like and its taking back, two moves of one song, sent side by side could arrive the other way round.
///
/// There may be several lines of them, by account and by kind: a word in a chat does not wait behind fifty videos put
/// into a playlist.
@MainActor @Observable final class Changes {
    struct Failure {
        var what: String
        var error: Error
        /// As it is told: «Hello was not added to Songs. No connection.»
        var told: String { what.isEmpty ? error.localizedDescription : "\(what) \(error.localizedDescription)" }
    }
    private struct Change {
        var what: String
        var work: @MainActor () async throws -> Void
        var back: @MainActor () -> Void
    }
    private final class Line {
        var waiting: [Change] = []
        var under: Change?
        var run: Task<Void, Never>?
    }
    /// How many are not answered yet.
    private(set) var count = 0
    @ObservationIgnored private var lines: [String: Line] = [:]
    @ObservationIgnored private var failed: [Failure] = []
    @ObservationIgnored private var closing = false

    /// An error that the next changes of the same line would only meet again (its account is signed out): those are not
    /// sent any more. Any other failure stops nothing but itself.
    @ObservationIgnored var halts: (Error) -> Bool = { _ in false }
    /// Told when nothing is under way any more, with what has failed since the last time.
    @ObservationIgnored var done: ([Failure]) -> Void = { _ in }

    /// `what`: what is said of it if it fails; `line`: whose change it is, and of what kind; `back`: takes it off the
    /// screen again.
    func make(
        _ what: String, line name: String, back: @escaping @MainActor () -> Void = {},
        _ work: @escaping @MainActor () async throws -> Void
    ) {
        let l = lines[name] ?? Line()
        lines[name] = l
        l.waiting.append(Change(what: what, work: work, back: back))
        count += 1
        if l.run == nil { l.run = Task { await go(l) } }
    }
    private func go(_ l: Line) async {
        var shut: Error?
        var back: [@MainActor () -> Void] = []
        while !l.waiting.isEmpty {
            let c = l.waiting.removeFirst()
            l.under = c
            do {
                if let shut { throw shut }
                try await c.work()
            } catch {
                if halts(error) { shut = error }
                back.append(c.back)
                failed.append(Failure(what: c.what, error: error))
            }
            l.under = nil
            count -= 1
        }
        l.run = nil
        // From the last to the first, as Undo goes: a like and its taking back that both failed end where they began.
        back.reversed().forEach { $0() }
        if count > 0 || closing { return }  // who closes the app tells of them
        let f = failed
        failed = []
        done(f)
    }
    /// An account is signed out: what is still waiting in its name is not sent, and nothing is said of it.
    func forget(_ name: String) {
        guard let l = lines[name] else { return }
        count -= l.waiting.count
        l.waiting = []
    }
    /// Before the app closes: waited for so long, then what has not arrived.
    func settle(within seconds: Double) async -> [String] {
        closing = true
        defer { closing = false }
        _ = try? await within(seconds) { @MainActor [self] in
            while let r = lines.values.compactMap(\.run).first { await r.value }
        }
        let left = lines.values.flatMap { [$0.under].compactMap(\.self) + $0.waiting }
        return failed.map(\.told) + left.map { "\($0.what) No answer yet." }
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
