import SwiftUI

/// One list on the screen, read page by page.
@MainActor @Observable final class Feed {
    var items: [Item] = []
    var next: String?
    var sorts: [String: String] = [:]
    var sort = "Latest"
    var head: Channel?
    var about: About?
    var title: String?
    var tabs: Set<Tab> = []
    var tab = Tab.videos
    var find: String?  // the words this channel is searched for, instead of a shelf of it
    var sieves: [Sieves] = []  // how these words may be narrowed, and the key of what is on
    var sieve: String?
    var notes: [String: Note] = [:]
    var follow: Follow?
    var own = false  // a playlist that may be changed
    var loading = false
    var fault: Fault?
    var read = Date.distantPast
    /// The end of the list is close to the eye; if it still is a moment after a page has come or was given up, the next
    /// is asked for.
    @ObservationIgnored var near = false
    @ObservationIgnored var again: (() -> Void)?
    private func look() {
        Task {
            try? await Task.sleep(for: .seconds(0.4))
            if near, next != nil, fault == nil, !loading { again?() }
        }
    }
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var sorted = "Latest"  // the order the rows now stand in
    var videos: [Video] { items.compactMap(\.video) }
    /// What was watched here a moment ago is laid over what YouTube says of it.
    @ObservationIgnored var known: ([Item]) -> [Item] = { $0 }

    /// The first page takes the place of what is shown only when it has come, so a list never blinks.
    /// The pages read further down stay: what follows the last row of the fresh page is still what followed it before.
    func load(_ ask: @escaping () async throws -> Rows, failed: @escaping (Fault) -> Void = { _ in }) {
        turn += 1
        let mine = turn
        loading = true
        fault = nil
        Task {
            do {
                let r = try await ask()
                guard mine == turn else { return }
                if next != nil, r.next != nil, let last = r.items.last,
                    let i = items.lastIndex(where: { $0.id == last.id }), i + 1 < items.count, sorted == sort
                {
                    let have = Set(r.items.map(\.id))
                    items = r.items + items[(i + 1)...].filter { !have.contains($0.id) }
                } else {
                    items = r.items
                    next = r.next
                }
                items = known(items)
                read = .now
                sorted = sort
                if !r.sorts.isEmpty { sorts = r.sorts }
                if let h = r.head {
                    head = h
                    tabs = r.tabs
                    follow = r.follow
                }
                if let t = r.title { title = t }
                if !r.sieves.isEmpty { sieves = r.sieves }
                notes.merge(r.notes) { _, b in b }
                if r.title != nil { own = r.mine }
            } catch is CancellationError {} catch {
                if mine == turn {
                    let f = error as? Fault ?? .offline
                    if items.isEmpty { fault = f } else { failed(f) }
                }
            }
            if mine == turn {
                loading = false
                look()
            }
        }
    }
    /// The answers still on their way no longer count: the list has been changed by hand since they were asked. True,
    /// if there were any.
    func interrupt() -> Bool {
        let was = loading
        turn += 1
        loading = false
        return was
    }
    func more(_ ask: @escaping (String) async throws -> Rows) {
        guard let n = next, !loading else { return }
        fault = nil
        let mine = turn
        loading = true
        Task {
            do {
                // A page may bring nothing new; then the one after it is asked at once, for the list has not grown and
                // nobody would ask again.
                var n = n
                for _ in 0..<4 {
                    let r = try await ask(n)
                    guard mine == turn else { return }
                    let have = Set(items.map(\.id))
                    let new = r.items.filter { !have.contains($0.id) }
                    items += new
                    next = r.next
                    notes.merge(r.notes) { _, b in b }
                    guard new.isEmpty, let m = r.next else { break }
                    n = m
                }
            } catch { if mine == turn { fault = error as? Fault ?? .offline } }
            if mine == turn {
                loading = false
                look()
            }
        }
    }
}
