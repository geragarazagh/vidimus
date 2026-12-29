import SwiftUI

/// What is one for all windows: the accounts, their lists, the changes on their way to YouTube.
@MainActor @Observable final class Store {
    static let shared = Store()
    var feeds: [Screen: Feed] = [:]
    fileprivate(set) var signed: Set<Person> = Set(Person.all.filter { Session.read($0) != nil })
    /// Every account, in the order of the sidebar; one Google has signed out stands there too, until it is signed in
    /// anew or taken away.
    private(set) var people: [Person.Card] = Person.cards
    // comments begun and not sent, by video
    struct Draft: Codable { var text: String, to: Comment?, who: Person? }
    @ObservationIgnored var drafts: [String: Draft] = Disk.read([String: Draft].self, draftsFile) ?? [:] {
        didSet { Disk.write(drafts, Self.draftsFile) }
    }
    private static let draftsFile = Session.folder.appending(path: "drafts.json")
    let undo = UndoManager()
    private let cache = Session.folder.appending(path: "lists.json")
    private struct Kept: Codable { var who: Person, liked: Bool, videos: [Video] }
    /// The tabs of all windows.
    var tabs: [Leaf] { Library.all.flatMap(\.leaves) }

    private init() {
        // What the lists held last time stands there at once; the fresh ones take their place.
        for k in Disk.read([Kept].self, cache) ?? []
        where people.contains(where: { $0.id == k.who.id }) {
            feed(.list(k.who, k.liked ? .liked : .later)).items = k.videos.map(Item.video)
        }
        Shelf.shared.told = { Library.front.notice = $0 }
        changes.halts = { if case .signedOut = $0 as? Fault { true } else { false } }
        changes.done = { [weak self] failed in
            guard let self else { return }
            var say: [String] = []
            for f in failed where !(f.error is CancellationError) {
                if case .signedOut(let p) = f.error as? Fault { lost(p) }  // its own question is asked
                if !say.contains(f.told) { say.append(f.told) }
            }
            if !say.isEmpty {
                let more = say.count > 8 ? "\nAnd \(say.count - 8) more." : ""
                Library.front.notice = say.prefix(8).joined(separator: "\n") + more
            }
            let w = waiting
            waiting = []
            w.forEach { self.load($0) }
            let p = resurvey
            resurvey = []
            p.forEach { self.survey($0) }
        }
        undo.levelsOfUndo = 100  // a closed tab is kept whole in it
    }
    func begin() {
        pulse()
        Player.listen()
        // Nobody here keeps a history any more. (`has` empty: it is not known yet, or could not be read.)
        if !has.isEmpty, !has.values.contains(where: \.records) { Places.shared.clear() }
        signed.forEach {
            meet($0)
            survey($0)
        }
    }
    /// An app left in front is told of nothing by coming back to it: asked as seldom as the site asks.
    private func pulse() {
        Task {
            while true {
                try? await Task.sleep(for: .seconds(1800))
                if NSApp.isActive { signed.forEach { survey($0, after: 1700) } }
            }
        }
    }
    func close() {
        tabs.forEach {
            $0.own.player.keep()
            $0.own.watching?.keepDraft()
        }
        keep()
    }
    func card(_ p: Person?) -> Person.Card? { p.flatMap { p in people.first { $0.id == p.id } } }
    /// How Google shows the account to others may have changed; its name here stays as it was at the sign-in.
    private func meet(_ p: Person) {
        Task {
            if let a = try? await YouTube.shared.account(p), var c = card(p), c.handle != a.handle || c.face != a.face {
                c.handle = a.handle
                c.face = a.face
                Person.put(c)
                people = Person.cards
            }
        }
    }

    // MARK: what each account has, for the sidebar

    /// Kept, so that the sidebar stands whole at the launch and nothing in it moves unless something has changed.
    private(set) var has: [Person: Has] = (Disk.read([String: Has].self, sections) ?? [:])
        .reduce(into: [:]) { $0[Person($1.key)] = $1.value }
    private static let sections = Session.folder.appending(path: "sections.json")
    @ObservationIgnored var surveyed: [Person: Date] = [:]
    @ObservationIgnored private var gaps: [Person: Int] = [:]
    @ObservationIgnored private var resurvey: Set<Person> = []
    func survey(_ p: Person, after s: TimeInterval = 0) {
        guard signed.contains(p), surveyed[p] ?? .distantPast < .now - s else { return }
        surveyed[p] = .now
        let began = Date.now
        Task {
            let h: (has: Has, whole: Bool)
            do { h = try await YouTube.shared.has(p, was: has[p] ?? Has()) } catch {
                surveyed[p] = nil
                if case Fault.signedOut = error { lost(p) }
                return
            }
            // Something is being changed: what was told is older than that. Asked again when it has its answer.
            guard signed.contains(p), changing == 0 else {
                surveyed[p] = nil
                resurvey.insert(p)
                return
            }
            // The list of notifications read meanwhile knows better than the number asked for before it.
            let seen = (feeds[.part(p, .notifications)]?.read ?? .distantPast) > began
            note(p) { was in
                let bell = was.bell
                was = h.has
                if seen { was.bell = bell }
            }
            // Some of it did not come: asked again, ever more seldom.
            if h.whole {
                gaps[p] = nil
            } else {
                gaps[p, default: 0] += 1
                try? await Task.sleep(for: .seconds(30 * pow(2, Double(min(7, gaps[p] ?? 1) - 1))))
                if signed.contains(p) {
                    surveyed[p] = nil
                    survey(p)
                }
            }
        }
    }
    func note(_ p: Person, _ f: (inout Has) -> Void) {
        var h = has[p] ?? Has()
        f(&h)
        guard h != has[p] else { return }
        withAnimation(Motion.move) { has[p] = h }
        written()
    }
    func written() {
        Disk.write(Dictionary(uniqueKeysWithValues: has.map { ($0.key.id, $0.value) }), Self.sections)
    }
    /// What the person has taken out of the sidebar, and the folders left open there.
    var hidden = Set(settings.stringArray(forKey: "hidden") ?? []) {
        didSet { settings.set(hidden.sorted(), forKey: "hidden") }
    }
    var open = Set(settings.stringArray(forKey: "open") ?? []) {
        didSet { settings.set(open.sorted(), forKey: "open") }
    }
    /// Whether what YouTube recommends stands beside a video. Nobody has said: as the account's watch history, which
    /// they are made of.
    var beside = settings.object(forKey: "beside") as? Bool {
        didSet { settings.set(beside, forKey: "beside") }
    }
    func recommends(_ p: Person?) -> Bool { beside ?? p.flatMap { has[$0]?.records } ?? false }

    /// The account and all that is kept of it here; at Google nothing changes.
    func remove(_ p: Person) {
        changes.forget(p.id)
        changes.forget(p.id + " talk")
        signed.remove(p)
        if !Session.remove(p) { Library.front.notice = "The Keychain has kept the sign-in of \(p.name)." }
        Jar.forget(p)
        Person.remove(p)
        people = Person.cards
        has[p] = nil
        written()
        surveyed[p] = nil
        feeds = feeds.filter {
            switch $0.key {
            case .list(p, _), .part(p, _): false
            default: true
            }
        }
        hidden = hidden.filter { !$0.hasPrefix(p.id + " ") }
        open = open.filter { !$0.hasPrefix(p.id + " ") }
        keep()
        drafts = drafts.filter { $0.value.who != p }
        if !has.values.contains(where: \.records) { Places.shared.clear() }
        Library.all.forEach { $0.gone(p) }
    }
    func keep() {
        let k = people.map { Person($0.id) }.flatMap { p in
            [YouTube.List.later, .liked].compactMap { l in
                feeds[.list(p, l)].map { Kept(who: p, liked: l == .liked, videos: Array($0.videos.prefix(60))) }
            }
        }
        Disk.write(k, cache)
    }

    func feed(_ s: Screen) -> Feed {
        if let f = feeds[s] { return f }
        let f = Feed()
        f.again = { if let l = Library.all.first(where: { $0.screen == s || $0.queue == s }) { l.more(s) } }
        f.known = { [weak self] in self?.known(s, $0) ?? $0 }
        feeds[s] = f
        return f
    }
    /// Asked in an account's name; if Google has signed it out, that is told, and what a guest may see too is asked for
    /// as a guest.
    private func through<T: Sendable>(_ p: Person?, guest: Bool, _ ask: (Person?) async throws -> T) async throws -> T {
        do { return try await ask(p) } catch Fault.signedOut(let p) {
            lost(p)
            guard guest else { throw Fault.signedOut(p) }
            return try await ask(nil)
        }
    }
    /// Who asks for a search and a channel: the one meant, or whoever is signed in.
    private func asker(_ who: Person?) -> Person? { who ?? Person.all.first { signed.contains($0) } }
    func load(_ s: Screen, by who: Person? = nil) {
        let f = feed(s)
        let y = YouTube.shared
        switch s {
        case .list(let p, _), .part(let p, _):
            guard signed.contains(p) else { return }
            // Asked now, the list would come without the change YouTube has not answered yet.
            // One never read is asked for at once all the same, and once more after it.
            if changing > 0, s != .part(p, .shorts) {
                waiting.insert(s)
                if f.read != .distantPast { return }
            }
        case .blank, .downloads, .watch: return
        default: break
        }
        f.load { [weak self] in
            guard let self else { throw CancellationError() }
            switch s {
            case .list(let p, let l): return try await through(p, guest: false) { _ in try await y.list(l, who: p) }
            case .part(let p, .shorts): return try await through(p, guest: false) { _ in try await y.shorts(who: p) }
            case .part(let p, let part):
                let r = try await through(p, guest: false) { _ in try await y.part(part, who: p) }
                if part == .notifications { note(p) { $0.bell = r.items.isEmpty ? nil : 0 } }
                return r
            case .playlist(let id): return try await y.list(.other(id), who: nil)
            case .search(let q):
                let sieve = f.sieve
                return try await through(asker(who), guest: true) { try await y.search(q, sieve: sieve, who: $0) }
            case .channel(let id): return try await channel(id, f, who)
            case .blank, .downloads, .watch: return Rows()
            }
        } failed: {
            if case .signedOut = $0 { return }
            if Library.all.contains(where: { $0.screen == s }) { Word.shared.say($0.localizedDescription) }
        }
    }
    /// A channel's shelf, in the order chosen. Through the account, which alone is told whether it follows the channel.
    private func channel(_ id: String, _ f: Feed, _ who: Person?) async throws -> Rows {
        let y = YouTube.shared
        let (shelf, sort, find) = (f.tab, f.sort, f.find)
        let r = try await through(who, guest: true) { try await y.channel(id, shelf, find: find, who: $0) }
        /// The rows of another answer under the head of the first.
        func under(_ o: Rows, sorts: Bool) -> Rows {
            var o = o
            o.head = r.head
            o.tabs = r.tabs
            o.follow = r.follow
            if sorts { o.sorts = r.sorts }
            return o
        }
        // It has no such shelf: the first it has is shown.
        if find == nil, r.head != nil, !r.tabs.isEmpty, !r.tabs.contains(shelf),
            let other = Tab.allCases.first(where: r.tabs.contains)
        {
            f.tab = other
            return under(try await y.channel(id, other, who: who), sorts: false)
        }
        if f.about == nil, let k = r.head?.more { Task { f.about = try? await y.about(k) } }
        guard sort != "Latest", let k = r.sorts[sort] else { return r }
        return under(try await y.channel(id, shelf, who: who, next: k), sorts: true)
    }
    func more(_ s: Screen, by who: Person? = nil) {
        guard let f = feeds[s] else { return }
        let y = YouTube.shared
        f.more { [weak self] n in
            guard let self else { throw CancellationError() }
            switch s {
            case .list(let p, let l):
                return try await through(p, guest: false) { _ in try await y.list(l, who: p, next: n) }
            case .part(let p, .shorts):
                return try await through(p, guest: false) { _ in try await y.shorts(who: p, next: n) }
            case .part(let p, let part):
                return try await through(p, guest: false) { _ in try await y.part(part, who: p, next: n) }
            case .playlist(let id): return try await y.list(.other(id), who: nil, next: n)
            case .search(let q):
                return try await through(asker(who), guest: true) { try await y.search(q, who: $0, next: n) }
            case .channel(let id):
                let shelf = f.tab
                return try await through(who, guest: true) { try await y.channel(id, shelf, who: $0, next: n) }
            case .blank, .downloads, .watch: return Rows()
            }
        }
    }
    /// YouTube no longer sees this one: told once, and until a new sign-in everything goes on as a guest.
    func lost(_ p: Person?) {
        guard let p, signed.remove(p) != nil else { return }
        Library.front.dead = p
    }
    func signed(in p: Person) {
        signed.insert(p)
        people = Person.cards
        survey(p)
        for l in [YouTube.List.later, .liked] { load(.list(p, l)) }
    }
    func holds(_ l: YouTube.List, _ id: String, _ p: Person) -> Bool {
        feeds[.list(p, l)]?.items.contains { $0.id == id } == true
    }
    /// How many times a playlist has been filled or emptied: which of them hold a video is then to be read again.
    var decked = 0
    /// Everything that is changed at YouTube, one after another.
    let changes = Changes()
    var changing: Int { changes.count }
    /// What was watched here in the last minutes, by account and video.
    @ObservationIgnored var late: [String: (part: Double, at: Double, when: Date)] = [:]
    @ObservationIgnored var gathering: Set<String> = []  // playlists being read to their end
    /// Lists to be read once the changes under way have their answers.
    @ObservationIgnored var waiting: Set<Screen> = []
    /// The languages were changed: every list is told anew, the ones on the screen at once.
    func reread() {
        for (_, f) in feeds { f.read = .distantPast }
        for l in Library.all {
            if l.watching == nil { load(l.screen, by: l.acting) } else { l.watching?.retitle() }
            if let q = l.queue { load(q, by: l.acting) }
        }
    }

    /// Another account acts: whether it follows a channel is not known until the channel is asked for anew.
    func strange() {
        for (s, f) in feeds {
            if case .channel = s {
                f.read = .distantPast
                f.follow = nil
            }
        }
    }
}
