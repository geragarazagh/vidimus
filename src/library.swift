import SwiftUI
import Observation

/// A video opened from a list keeps the list with it (`from`): it stands beside the video, with a way to the next and
/// the one before.
/// `blank`: a new tab or window, nothing in it but the search field that waits.
/// `list(p, .other)`: an account's own playlist, read and changed through it; `playlist`: anybody else's.
indirect enum Screen: Codable, Hashable {
    case blank
    case list(Person, YouTube.List)
    case part(Person, Part)
    case playlist(String)
    case search(String)
    case channel(String)
    case downloads
    case watch(Video, from: Screen?)
}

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

/// What a tab keeps besides its way: its own video. Opened aside it asks for nothing until it is looked at.
@MainActor @Observable final class Own {
    fileprivate(set) var watching: Watching?
    fileprivate(set) var spot = 0  // where in its list the open video stands, or stood until it was taken out
    let player = Player()
    fileprivate var at: Double?  // where the video about to be shown is to stand
    /// How its video was being watched, for a closed tab brought back.
    struct Kept { var speed: Float, track: String?, at: Double? }
    var kept: Kept? {
        get {
            player.video == nil
                ? was ?? player.chosen.map { Kept(speed: $0, track: nil, at: nil) }
                : Kept(
                    speed: player.pace, track: player.track,
                    at: player.live || player.ended || player.place.seconds < 1 ? nil : player.place.seconds)
        }
        set { was = newValue }
    }
    fileprivate var was: Kept?
}

/// What is one for all windows: the two accounts, their lists, the changes on their way to YouTube, the files being
/// made.
@MainActor @Observable final class Store {
    static let shared = Store()
    private(set) var feeds: [Screen: Feed] = [:]
    fileprivate(set) var signed: Set<Person> = Set(Person.all.filter { Session.read($0) != nil })
    /// Every account, in the order of the sidebar; one Google has signed out stands there too, until it is signed in
    /// anew or taken away.
    private(set) var people: [Person.Card] = Person.cards
    // comments begun and not sent, by video
    @ObservationIgnored var drafts: [String: (text: String, to: Comment?, who: Person?)] = [:]
    private(set) var saving: (done: Int, of: Int)?
    let undo = UndoManager()
    private let cache = Session.folder.appending(path: "lists.json")
    private struct Kept: Codable { var who: Person, liked: Bool, videos: [Video] }
    /// The tabs of all windows.
    var tabs: [Leaf] { Library.all.flatMap(\.leaves) }

    private init() {
        // What the lists held last time stands there at once; the fresh ones take their place.
        for k in (try? JSONDecoder().decode([Kept].self, from: Data(contentsOf: cache))) ?? []
        where people.contains(where: { $0.id == k.who.id }) {
            feed(.list(k.who, k.liked ? .liked : .later)).items = k.videos.map(Item.video)
        }
        Shelf.shared.told = { Library.front.notice = $0 }
    }
    func begin() {
        Player.listen()
        if !has.values.contains(where: \.records) { Places.shared.clear() }
        signed.forEach {
            meet($0)
            survey($0)
        }
    }
    func close() {
        tabs.forEach { $0.own.player.keep() }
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
    private(set) var has: [Person: Has] = {
        ((try? JSONDecoder().decode(
            [String: Has].self, from: Data(contentsOf: Session.folder.appending(path: "sections.json")))) ?? [:])
            .reduce(into: [:]) { $0[Person($1.key)] = $1.value }
    }()
    @ObservationIgnored private var surveyed: [Person: Date] = [:]
    func survey(_ p: Person, after s: TimeInterval = 0) {
        guard signed.contains(p), surveyed[p] ?? .distantPast < .now - s else { return }
        surveyed[p] = .now
        Task {
            guard let h = try? await YouTube.shared.has(p, was: has[p] ?? Has()), signed.contains(p), changing == 0
            else {
                surveyed[p] = nil
                return
            }
            note(p) { $0 = h.has }
            if !h.whole {
                surveyed[p] = nil
                try? await Task.sleep(for: .seconds(30))
                survey(p)
            }
        }
    }
    private func note(_ p: Person, _ f: (inout Has) -> Void) {
        var h = has[p] ?? Has()
        f(&h)
        guard h != has[p] else { return }
        withAnimation(Motion.move) { has[p] = h }
        written()
    }
    private func written() {
        try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: has.map { ($0.key.id, $0.value) })).write(
            to: Session.folder.appending(path: "sections.json"), options: .atomic)
    }
    /// What the person has taken out of the sidebar, and the folders left open there.
    var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? []) {
        didSet { UserDefaults.standard.set(hidden.sorted(), forKey: "hidden") }
    }
    var open = Set(UserDefaults.standard.stringArray(forKey: "open") ?? []) {
        didSet { UserDefaults.standard.set(open.sorted(), forKey: "open") }
    }
    /// Whether what YouTube recommends stands beside a video. Nobody has said: as the account's watch history, which
    /// they are made of.
    var beside = UserDefaults.standard.object(forKey: "beside") as? Bool {
        didSet { UserDefaults.standard.set(beside, forKey: "beside") }
    }
    func recommends(_ p: Person?) -> Bool { beside ?? p.flatMap { has[$0]?.records } ?? false }

    /// The account and all that is kept of it here; at Google nothing changes.
    func remove(_ p: Person) {
        signed.remove(p)
        Session.remove(p)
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
        Library.all.forEach { $0.gone(p) }
    }
    private func keep() {
        let k = people.map { Person($0.id) }.flatMap { p in
            [YouTube.List.later, .liked].compactMap { l in
                feeds[.list(p, l)].map { Kept(who: p, liked: l == .liked, videos: Array($0.videos.prefix(60))) }
            }
        }
        try? FileManager.default.createDirectory(at: Session.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(k).write(to: cache, options: .atomic)
    }

    func feed(_ s: Screen) -> Feed {
        if let f = feeds[s] { return f }
        let f = Feed()
        f.again = { if let l = Library.all.first(where: { $0.screen == s || $0.queue == s }) { l.more(s) } }
        f.known = { [weak self] in self?.known(s, $0) ?? $0 }
        feeds[s] = f
        return f
    }
    func load(_ s: Screen, by who: Person? = nil) {
        let f = feed(s)
        let y = YouTube.shared
        let failed: (Fault) -> Void = {
            if case .signedOut = $0 { return }
            if Library.all.contains(where: { $0.screen == s }) { Word.shared.say($0.localizedDescription) }
        }
        switch s {
        case .list(let p, let l):
            guard signed.contains(p) else { return }
            // Asked now, the list would come without the change YouTube has not answered yet.
            if changing > 0 {
                waiting.insert(s)
                return
            }
            f.load(
                { [weak self] in
                    do { return try await y.list(l, who: p) } catch let e as Fault {
                        if case .signedOut = e { self?.lost(p) }
                        throw e
                    }
                }, failed: failed)
        case .part(let p, let part):
            guard signed.contains(p) else { return }
            if changing > 0, part != .shorts {
                waiting.insert(s)
                return
            }
            f.load(
                { [weak self] in
                    do { return try await part == .shorts ? y.shorts(who: p) : y.part(part, who: p) } catch let e
                        as Fault
                    {
                        if case .signedOut = e { self?.lost(p) }
                        throw e
                    }
                }, failed: failed)
        case .playlist(let id): f.load({ try await y.list(.other(id), who: nil) }, failed: failed)
        case .search(let q):
            let p = who ?? Person.all.first { signed.contains($0) }
            let k = f.sieve
            f.load(
                { [weak self] in
                    do { return try await y.search(q, sieve: k, who: p) } catch Fault.signedOut(let p) {
                        self?.lost(p)
                        return try await y.search(q, sieve: k, who: nil)
                    }
                }, failed: failed)
        case .channel(let id):
            // Through the account, which alone is told whether it follows the channel.
            let t = f.tab
            let sort = f.sort
            let find = f.find
            f.load(
                { [weak self] in
                    let r: Rows
                    do { r = try await y.channel(id, t, find: find, who: who) } catch Fault.signedOut(let p) {
                        self?.lost(p)
                        r = try await y.channel(id, t, find: find)
                    }
                    if find == nil, r.head != nil, !r.tabs.isEmpty, !r.tabs.contains(t),
                        let other = Tab.allCases.first(where: r.tabs.contains)
                    {
                        f.tab = other
                        var o = try await y.channel(id, other, who: who)
                        o.head = r.head
                        o.tabs = r.tabs
                        o.follow = r.follow
                        return o
                    }
                    if f.about == nil, let k = r.head?.more { Task { f.about = try? await y.about(k) } }
                    guard sort != "Latest", let k = r.sorts[sort] else { return r }
                    var o = try await y.channel(id, t, who: who, next: k)
                    o.head = r.head
                    o.tabs = r.tabs
                    o.sorts = r.sorts
                    o.follow = r.follow
                    return o
                }, failed: failed)
        case .blank, .downloads, .watch: break
        }
    }
    func more(_ s: Screen, by who: Person? = nil) {
        guard let f = feeds[s] else { return }
        let y = YouTube.shared
        switch s {
        case .list(let p, let l):
            f.more { [weak self] n in
                do { return try await y.list(l, who: p, next: n) } catch let e as Fault {
                    if case .signedOut = e { self?.lost(p) }
                    throw e
                }
            }
        case .part(let p, let part):
            f.more { [weak self] n in
                do {
                    return try await part == .shorts ? y.shorts(who: p, next: n) : y.part(part, who: p, next: n)
                } catch let e as Fault {
                    if case .signedOut = e { self?.lost(p) }
                    throw e
                }
            }
        case .playlist(let id): f.more { try await y.list(.other(id), who: nil, next: $0) }
        case .search(let q):
            let p = who ?? Person.all.first { signed.contains($0) }
            f.more { [weak self] n in
                do { return try await y.search(q, who: p, next: n) } catch Fault.signedOut(let p) {
                    self?.lost(p)
                    return try await y.search(q, who: nil, next: n)
                }
            }
        case .channel(let id):
            let t = f.tab
            f.more { try await y.channel(id, t, who: who, next: $0) }
        default: break
        }
    }
    /// YouTube no longer sees this one: told once, and until a new sign-in everything goes on as a guest.
    func lost(_ p: Person) {
        signed.remove(p)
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
    private(set) var decked = 0
    fileprivate(set) var changing = 0 {
        didSet {
            if changing == 0 {
                let w = waiting
                waiting = []
                w.forEach { load($0) }
            }
        }
    }  // changes YouTube has not answered yet
    @ObservationIgnored private var waiting: Set<Screen> = []
    /// While something is undone its name stays that of what was done.
    private func call(_ name: String) { if !undo.isUndoing, !undo.isRedoing { undo.setActionName(name) } }
    func set(_ l: YouTube.List, _ v: Video, _ on: Bool, _ p: Person, at old: Int? = nil) {
        // A playlist never looked at is changed at YouTube alone, and read when it is opened.
        if case .other = l, feeds[.list(p, l)]?.read ?? .distantPast == .distantPast {
            quiet(l, v, on, p)
            return
        }
        let f = feed(.list(p, l))
        let place = f.items.firstIndex { $0.id == v.id } ?? old
        let stale = f.interrupt()
        func put(_ on: Bool) {
            withAnimation(Motion.move) {
                if on, !f.items.contains(where: { $0.id == v.id }) {
                    f.items.insert(.video(v), at: min(place ?? (l.last ? f.items.count : 0), f.items.count))
                } else if !on {
                    f.items.removeAll { $0.id == v.id }
                }
            }
            if l == .liked {
                for t in tabs where t.own.watching?.video.id == v.id && t.own.watching?.who == p {
                    t.own.watching?.liked = on
                    if on { t.own.watching?.disliked = false }
                }
            }
        }
        // The video being watched is taken out of its list: the next one is then the one that came into its place.
        if !on, let place {
            for t in tabs { if case .watch(let x, .list(p, l)?) = t.screen, x.id == v.id { t.own.spot = place } }
        }
        put(on)
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.set(l, v, !on, p, at: place) } }
        call(l.named(on))
        if stale || l.last { waiting.insert(.list(p, l)) }  // the row's own number at YouTube comes only with the list
        changing += 1
        Task {
            defer { changing -= 1 }
            do {
                let row = try await send(l, v.id, on, p)
                keep()
                if l.last { decked += 1 }
                // Its number is a new one now; by the old one YouTube would find nothing.
                if let row {
                    var n = f.notes[v.id] ?? Note()
                    n.set = row
                    f.notes[v.id] = n
                }
                // Back into a playlist it goes to its own place, not to the end where YouTube puts it.
                // (Watch Later takes what is added at its beginning, so there the first is in its place and the last is
                // not.)
                if !on { f.notes[v.id]?.set = nil }
                if on, l.last || l == .later, let row, let old, old > 0 || (l.last && f.items.count > 1),
                    let i = f.items.firstIndex(where: { $0.id == v.id }), l == .later ? i > 0 : i + 1 < f.items.count,
                    i == 0 || f.notes[f.items[i - 1].id]?.set != nil
                {
                    try await YouTube.shared.move(
                        row, after: i == 0 ? nil : f.notes[f.items[i - 1].id]?.set, in: l.id, who: p)
                }
            } catch {
                put(!on)
                Library.front.failed(error)
            }
        }
    }
    @discardableResult private func send(_ l: YouTube.List, _ id: String, _ on: Bool, _ p: Person) async throws
        -> String?
    {
        switch l {
        case .liked:
            try await YouTube.shared.like(id, on ? true : nil, who: p)
            return nil
        case .later: return try await YouTube.shared.later(id, on, who: p)
        case .other(let s): return try await YouTube.shared.put(id, on, in: s, who: p)
        }
    }
    private func quiet(_ l: YouTube.List, _ v: Video, _ on: Bool, _ p: Person) {
        func note() {
            undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.set(l, v, !on, p) } }
            call(l.named(on))
        }
        // What it holds is not known here. One that is in it already is not added, and then there is nothing to undo
        // either: Undo would take that one out.
        guard on, case .other(let s) = l, !undo.isUndoing, !undo.isRedoing else {
            note()
            change {
                try await self.send(l, v.id, on, p)
                self.decked += 1
            }
            return
        }
        change {
            guard try await !YouTube.shared.holders(v.id, who: p).contains(s) else { return }
            try await self.send(l, v.id, on, p)
            note()
            self.decked += 1
        }
    }
    /// A change already seen on the screen; if YouTube does not take it, `back` undoes it there and it is told.
    private func change(_ f: @escaping () async throws -> Void, back: @escaping () -> Void = {}) {
        changing += 1
        Task {
            defer { changing -= 1 }
            do { try await f() } catch {
                back()
                Library.front.failed(error)
            }
        }
    }
    /// A dislike takes the like away, as at YouTube.
    func dislike(_ v: Video, _ on: Bool, _ p: Person) {
        let liked =
            holds(.liked, v.id, p)
            || tabs.contains {
                $0.own.watching?.video.id == v.id && $0.own.watching?.who == p && $0.own.watching?.liked == true
            }
        func put(_ on: Bool, _ like: Bool) {
            for t in tabs where t.own.watching?.video.id == v.id && t.own.watching?.who == p {
                t.own.watching?.disliked = on
                t.own.watching?.liked = like
            }
        }
        put(on, false)
        if liked { withAnimation(Motion.move) { feed(.list(p, .liked)).items.removeAll { $0.id == v.id } } }
        undo.registerUndo(withTarget: self) { t in
            MainActor.assumeIsolated { if liked { t.set(.liked, v, true, p) } else { t.dislike(v, !on, p) } }
        }
        call(on ? "Dislike" : "Remove Dislike")
        change({ try await YouTube.shared.like(v.id, on ? false : nil, who: p) }) {
            put(!on, liked)
            if liked { self.load(.list(p, .liked)) }
        }
    }

    /// The languages were changed: every list is told anew, the ones on the screen at once.
    func reread() {
        for (_, f) in feeds { f.read = .distantPast }
        for l in Library.all {
            if l.watching == nil { load(l.screen, by: l.acting) } else { l.watching?.retitle() }
            if let q = l.queue { load(q, by: l.acting) }
        }
    }

    private(set) var gathering: Set<String> = []  // playlists being read to their end
    func gather(_ name: String, _ want: Want, _ ask: @escaping (String?) async throws -> Rows) {
        guard gathering.insert(name).inserted else { return }
        Task {
            defer { gathering.remove(name) }
            do {
                var all: [Video] = []
                var next: String?
                repeat {
                    let r = try await ask(next)
                    all += r.items.compactMap(\.video).filter { v in !v.live && !all.contains { $0.id == v.id } }
                    next = r.next
                } while next != nil && all.count < 5000
                var w = want
                w.folder = name
                Shelf.shared.want(all, w)
            } catch { Library.front.failed(error) }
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

    // MARK: channels followed, playlists, what is not wanted

    /// Watched here a moment ago: the covers say so before the lists are read anew.
    func saw(_ id: String, _ part: Double, _ at: Double, _ p: Person) {
        late["\(p.id) \(id)"] = (part, at, .now)
        of(p) { v in
            if v.id == id {
                v.seen = part
                v.from = at > 0 ? at : nil
            }
        }
    }
    @ObservationIgnored private var late: [String: (part: Double, at: Double, when: Date)] = [:]
    /// The videos in the lists of one account.
    private func of(_ p: Person, _ f: (inout Video) -> Void) {
        for (s, l) in feeds {
            switch s {
            case .list(p, _), .part(p, _), .search, .channel, .playlist:
                for (i, x) in l.items.enumerated() {
                    if case .video(var v) = x {
                        f(&v)
                        if .video(v) != x { l.items[i] = .video(v) }
                    }
                }
            default: break
            }
        }
    }
    /// A list read in the first minutes after may not know it yet.
    func known(_ s: Screen, _ l: [Item]) -> [Item] {
        guard !late.isEmpty else { return l }
        switch s {
        case .list(let p, _), .part(let p, _):
            return l.map { x in
                guard case .video(var v) = x, let w = late["\(p.id) \(v.id)"], w.when > .now - 120 else { return x }
                v.seen = w.part
                v.from = w.at > 0 ? w.at : nil
                return .video(v)
            }
        default: return l
        }
    }
    private func forget(_ p: Person, _ id: String? = nil) {
        for k in late.keys where id.map({ k == "\(p.id) \($0)" }) ?? k.hasPrefix(p.id + " ") { late[k] = nil }
        if let id { Places.shared[id] = 0 } else { Places.shared.clear() }
        of(p) { v in
            if id == nil || v.id == id {
                v.seen = nil
                v.from = nil
            }
        }
    }
    /// Its page is opened: the dot of something new goes.
    func seen(_ id: String) {
        for p in has.keys {
            note(p) { h in if let i = h.follows.firstIndex(where: { $0.id == id }) { h.follows[i].fresh = false } }
        }
    }
    func follows(_ id: String, _ p: Person?) -> Bool {
        p.flatMap { has[$0]?.follows.contains { $0.id == id } } ?? false
    }
    func follow(_ id: String, _ name: String, _ art: String?, _ on: Bool, key: String?, _ p: Person) {
        let was = has[p]?.follows ?? []
        func put(_ on: Bool) {
            note(p) { h in
                if on {
                    if !h.follows.contains(where: { $0.id == id }) {
                        h.follows.append(.init(id: id, name: name, art: art))
                        h.follows.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    }
                } else {
                    h.follows.removeAll { $0.id == id }
                }
            }
            feeds[.channel(id)]?.follow?.on = on
            for t in tabs { t.own.watching?.follows(id, on) }
        }
        put(on)
        undo.registerUndo(withTarget: self) { t in
            MainActor.assumeIsolated { t.follow(id, name, art, !on, key: nil, p) }
        }
        call(on ? "Subscribe" : "Unsubscribe")
        change({ try await YouTube.shared.follow(id, on, key: key, who: p) }) {
            self.note(p) { $0.follows = was }
            put(!on)
        }
    }
    func ring(_ b: Follow.Bell, of id: String, _ p: Person) {
        func put(_ f: Follow?) -> Follow? {
            var f = f
            if let n = f?.bells {
                f?.bells = n.map {
                    var x = $0
                    x.on = x.name == b.name
                    return x
                }
            }
            return f
        }
        feeds[.channel(id)]?.follow = put(feeds[.channel(id)]?.follow)
        for t in tabs { t.own.watching?.rang(id, put) }
        change { try await YouTube.shared.ring(b.key, who: p) }
    }
    func create(_ name: String, _ videos: [Video], _ p: Person) {
        change { [self] in
            let id = try await YouTube.shared.create(name, videos.map(\.id), who: p)
            note(p) {
                $0.decks.insert(
                    Deck(
                        id: id, name: name, art: nil, count: "\(videos.count) video\(videos.count == 1 ? "" : "s")",
                        first: videos.first?.id, mine: true), at: 0)
            }
            decked += 1
            if feeds[.part(p, .playlists)] != nil { waiting.insert(.part(p, .playlists)) }
        }
    }
    func rename(_ d: Deck, _ name: String, _ p: Person) {
        guard name != d.name else { return }
        func put(_ n: String) {
            note(p) { h in if let i = h.decks.firstIndex(where: { $0.id == d.id }) { h.decks[i].name = n } }
            feeds[.list(p, .other(d.id))]?.title = n
            if let f = feeds[.part(p, .playlists)] {
                f.items = f.items.map {
                    if case .deck(var x) = $0, x.id == d.id {
                        x.name = n
                        return .deck(x)
                    } else {
                        return $0
                    }
                }
            }
        }
        put(name)
        var new = d
        new.name = name
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.rename(new, d.name, p) } }
        call("Rename Playlist")
        change({ try await YouTube.shared.rename(d.id, name, who: p) }) { put(d.name) }
    }
    /// Asked first: YouTube gives a deleted playlist back to nobody.
    func delete(_ d: Deck, _ p: Person) {
        let was = has[p]?.decks ?? []
        note(p) { $0.decks.removeAll { $0.id == d.id } }
        let f = feeds[.part(p, .playlists)]
        let items = f?.items ?? []
        withAnimation(Motion.move) { f?.items.removeAll { $0.id == d.id } }
        Library.all.forEach { l in
            let mine = Screen.list(p, .other(d.id))
            let was = l.screen
            l.nav.change(
                { s in
                    if s == mine { return nil }
                    if case .watch(let v, mine) = s { return .watch(v, from: nil) }
                    return s
                }, or: .list(p, .later))
            // An open video stays as it is; only a page that is gone gives way to another.
            if was == mine { l.shown(l.screen) }
        }
        feeds[.list(p, .other(d.id))] = nil
        change({ try await YouTube.shared.delete(d.id, who: p) }) {
            self.note(p) { $0.decks = was }
            f?.items = items
        }
    }
    /// The videos to the place before `next` (nil: the end), at once here and one after another at YouTube.
    func move(_ ids: [String], before next: String?, in l: YouTube.List, _ p: Person) {
        let f = feed(.list(p, l))
        let old = f.items
        let moved = old.filter { ids.contains($0.id) }
        guard !moved.isEmpty, next.map({ !ids.contains($0) }) ?? true else { return }
        var new = old.filter { !ids.contains($0.id) }
        new.insert(contentsOf: moved, at: next.flatMap { n in new.firstIndex { $0.id == n } } ?? new.count)
        guard new != old, moved.allSatisfy({ f.notes[$0.id]?.set != nil }) else { return }
        let stale = f.interrupt()
        withAnimation(Motion.move) { f.items = new }
        if stale { waiting.insert(.list(p, l)) }
        let after = old.firstIndex { $0.id == moved.last?.id }.flatMap { i in
            old[(i + 1)...].first { !ids.contains($0.id) }?.id
        }
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.move(ids, before: after, in: l, p) } }
        call(moved.count == 1 ? "Move Video" : "Move Videos")
        change({
            for m in moved {
                // The one before it may have come a moment ago and have no number yet: without it YouTube would put the
                // video at the very top.
                guard let i = new.firstIndex(of: m), let row = f.notes[m.id]?.set,
                    i == 0 || f.notes[new[i - 1].id]?.set != nil
                else { throw Fault.odd() }
                try await YouTube.shared.move(row, after: i == 0 ? nil : f.notes[new[i - 1].id]?.set, in: l.id, who: p)
            }
        }) { withAnimation(Motion.move) { f.items = old } }
    }
    /// A video that is not to be shown, or its whole channel; one row out of the history.
    enum Away { case video, channel, past }
    func send(away v: Video, _ how: Away, in s: Screen, _ p: Person) {
        guard let f = feeds[s], let n = f.notes[v.id],
            let key =
                switch how {
                case .video: n.hide
                case .channel: n.mute
                case .past: n.forget
                }
        else { return }
        let old = f.items
        withAnimation(Motion.move) {
            f.items.removeAll {
                $0.id == v.id || (how == .channel && v.channelID != nil && $0.video?.channelID == v.channelID)
            }
        }
        if how == .past {
            f.items = f.items.enumerated().filter { i, x in
                if case .day = x { return i + 1 < f.items.count && f.items[i + 1].video != nil }
                return true
            }.map(\.element)
        }  // a day with nothing left in it
        if how == .past { forget(p, v.id) }
        change({ try await YouTube.shared.tell(key, who: p) }) { withAnimation(Motion.move) { f.items = old } }
    }
    func pastTurn(_ p: Person) {
        change { [self] in
            guard let k = try await YouTube.shared.past(p).turn else { throw Fault.odd() }
            try await YouTube.shared.tell(k, who: p)
            surveyed[p] = nil
            Task {
                try? await Task.sleep(for: .seconds(1))
                survey(p)
            }
        }
    }
    func pastClear(_ p: Person) {
        change { [self] in
            guard let k = try await YouTube.shared.past(p).clear else {
                throw Fault.refused("YouTube offered nothing to clear.")
            }
            try await YouTube.shared.tell(k, who: p)
            forget(p)
            if let f = feeds[.part(p, .history)] {
                withAnimation(Motion.move) {
                    f.items = []
                    f.next = nil
                }
            }
        }
    }

    // MARK: Markdown

    /// Pressed again while files are being made, it adds to them; all of them come onto the clipboard together.
    func markdown(_ videos: [Video], of from: Screen) {
        guard !videos.isEmpty else { return }
        let all = saveLine + videos.filter { !making($0.id) }
        for v in videos { saveFrom[v.id] = from }
        saveLine = all
        if saving != nil {
            saving?.of = all.count
            return
        }
        saving = (0, all.count)
        Task {
            var files: [Int: URL] = [:]
            var lost: [String] = []
            var thin: [String] = []
            var n = 0
            // Three videos at a time: more, and YouTube begins to take the asker for a robot.
            await withTaskGroup(of: (Int, Result<Markdown.Made, Error>).self) { g in
                var on = 0
                @MainActor func ask() {
                    while on < 3, n < saveLine.count {
                        let i = n
                        let v = saveLine[i]
                        n += 1
                        on += 1
                        g.addTask {
                            do { return (i, .success(try await Markdown.file(v))) } catch {
                                return (i, .failure(error))
                            }
                        }
                    }
                }
                ask()
                while let (i, r) = await g.next() {
                    on -= 1
                    saveDone.insert(i)
                    let v = saveLine[i]
                    switch r {
                    case .success(let m):
                        files[i] = m.file
                        if !m.lacks.isEmpty { thin.append("“\(m.title)”: \(m.lacks.joined(separator: ", "))") }
                        if let s = saveFrom[v.id] { Library.all.forEach { $0.unmark(v.id, in: s) } }
                    case .failure(let e): lost.append("“\(v.title)”: \(e.localizedDescription)")
                    }
                    saving?.done += 1
                    ask()
                }
            }
            let made = files.sorted { $0.key < $1.key }.map(\.value)
            saving = nil
            saveLine = []
            saveDone = []
            saveFrom = [:]
            if !made.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(made as [NSURL])
                ticked = true
                Task {
                    try? await Task.sleep(for: .seconds(Motion.tick))
                    ticked = false
                }
            }
            let say =
                (lost.isEmpty ? [] : ["Not saved:"] + lost)
                + (thin.isEmpty ? [] : ["Saved, but this did not come:"] + thin)
            if !say.isEmpty { Library.front.notice = say.joined(separator: "\n") }
        }
    }
    private(set) var ticked = false  // the files have just come onto the clipboard
    func making(_ id: String) -> Bool {
        saving != nil && saveLine.indices.contains { saveLine[$0].id == id && !saveDone.contains($0) }
    }
    private var saveDone: Set<Int> = []
    private var saveLine: [Video] = []
    @ObservationIgnored private var saveFrom: [String: Screen] = [:]
}

extension YouTube.List {
    /// What is put into it stands at its end; in the two lists of every account, at the beginning.
    var last: Bool { if case .other = self { true } else { false } }
    func named(_ on: Bool) -> String {
        switch self {
        case .later: on ? "Add to Watch Later" : "Remove from Watch Later"
        case .liked: on ? "Like" : "Remove Like"
        case .other: on ? "Add to Playlist" : "Remove from Playlist"
        }
    }
}
/// What cannot be undone, asked about first.
enum Doom: Hashable, Identifiable {
    case deck(Deck, Person)
    case account(Person)
    case past(Person)
    var id: Self { self }
}

/// One window: its tabs, what is marked in it, whose account it works with. What all of them share is the store's.
@MainActor @Observable final class Library {
    /// The window of the launch. The others are made by Desk (player-kit).
    static let first = {
        let who = known(UserDefaults.standard.string(forKey: "active")) ?? Person.all.first
        return Library(Nav(fresh(who)), who)
    }()
    private static func known(_ id: String?) -> Person? { Person.all.first { $0.id == id } }
    nonisolated static let folder = AppFolder.url
    var person: String? {
        get { active?.id }
        set { if let p = Self.known(newValue) { active = p } }
    }
    private var store: Store { .shared }
    let nav: Nav
    var player: Player { leaf.own.player }
    private(set) var watching: Watching? {
        get { leaf.own.watching }
        set { leaf.own.watching = newValue }
    }
    /// Whose list was opened last: likes, Watch Later and comments are theirs.
    private(set) var active: Person?
    /// Who acts here, if signed in.
    var acting: Person? { active.flatMap { signed.contains($0) ? $0 : nil } }
    var signed: Set<Person> { store.signed }
    var people: [Person.Card] { store.people }
    func askOut(_ p: Person) { doomed = .account(p) }
    var saving: (done: Int, of: Int)? { store.saving }
    var ticked: Bool { store.ticked }
    func making(_ id: String) -> Bool { store.making(id) }
    var undo: UndoManager { store.undo }
    var changing: Int { store.changing }
    /// The marked videos, each screen's own: they are there again on coming back.
    var picked: Set<String> {
        get { marks[screen] ?? [] }
        set { marks[screen] = newValue.isEmpty ? nil : newValue }
    }
    private var marks: [Screen: Set<String>] = [:]
    func unmark(_ id: String, in s: Screen) {
        marks[s]?.remove(id)
        if marks[s]?.isEmpty == true { marks[s] = nil }
    }
    @ObservationIgnored private var lastPick: String?
    @ObservationIgnored var tops: [Screen: CGFloat] = [:]  // how far each list was scrolled
    var side = false  // the comments over the picture on the whole screen
    var query = ""
    var askSearch = 0
    var whole = false  // the video on the whole screen
    // the playlist whose name is being typed in the sidebar, as a row's key; one not made yet: NewDeck
    var naming: String?
    @ObservationIgnored private var bringing: [Video] = []  // the videos that wait for the name of their new playlist
    @ObservationIgnored var drawn: [Video] = []  // drawn by the mouse
    var here = false  // the search field looks through what is shown, not through YouTube
    var doomed: Doom?  // what is asked about before it is done
    var notice: String?
    var dead: Person?  // YouTube no longer sees this one's account

    init(_ n: Nav, _ who: Person?) {
        nav = n
        active = who
        n.lib = self
    }
    /// Another window: with the same person, and the lists scrolled as they were in the one it came from.
    convenience init(_ n: Nav, like l: Library) {
        self.init(n, l.active)
        tops = l.tops
    }
    func begin() {
        store.begin()
        refresh()
        if screen == .blank { askSearch += 1 }
    }
    /// An account was taken away: its screens go from every tab, and another one acts.
    func gone(_ p: Person) {
        if active == p {
            active = Person.all.first
            UserDefaults.standard.set(active?.id, forKey: "active")
            store.strange()
            watching?.change(acting)
        }
        func own(_ s: Screen) -> Bool {
            switch s {
            case .list(p, _), .part(p, _): true
            case .watch(_, let q?): own(q)
            default: false
            }
        }
        let was = screen
        nav.change(
            { s in
                guard own(s) else { return s }
                if case .watch(let v, _) = s { return .watch(v, from: nil) }
                return nil
            }, or: active.map { .list($0, .later) } ?? .blank)
        if screen != was { shown(screen) }
    }

    // MARK: going about

    func feed(_ s: Screen) -> Feed { store.feed(s) }
    var shown: Feed? {
        switch screen {
        case .watch, .blank: nil
        default: store.feeds[screen]
        }
    }
    func go(_ s: Screen, at: Double? = nil) {
        if case .watch(let v, _) = s, case .watch(let old, _) = screen, old.id == v.id {
            if let at { player.seek(at) }
            return
        }
        leaf.own.at = at
        nav.go(s)
    }
    /// A link from outside or in a text always comes in a tab of its own and never takes the place of what is open:
    /// in front, or behind while a video plays.
    @ObservationIgnored private var apart = false
    @ObservationIgnored private var behind = false
    private func land(_ s: Screen, at: Double? = nil) {
        guard apart else {
            go(s, at: at)
            return
        }
        let t = nav.aside(s)
        t.own.at = at
        if !behind, !leaves.contains(where: { $0.own.player.playing }) { select(t) }
    }
    @discardableResult func arrive(_ u: URL, behind: Bool = false) -> Bool {
        apart = true
        self.behind = behind
        defer {
            apart = false
            self.behind = false
        }
        return open(u)
    }
    /// A press on a link in a text.
    func follow(_ u: URL, aside: Bool) {
        if u.scheme == "vidimus-time" {
            if let t = Double(u.absoluteString.dropFirst("vidimus-time:".count)) {
                player.seek(t)
                player.play()
            }
        } else if u.scheme == "vidimus-channel" {
            let s = Screen.channel(String(u.absoluteString.dropFirst("vidimus-channel:".count)))
            if aside { self.aside(s) } else { nav.go(s) }
        } else if !arrive(u, behind: aside), ["http", "https", "mailto"].contains(u.scheme?.lowercased()) {
            NSWorkspace.shared.open(u)
        }
    }
    /// It leads to a place in this app.
    func leads(_ u: URL) -> Bool {
        u.scheme != "vidimus-time"
            && ["youtube.com", "youtu.be", "www.youtube.com", "m.youtube.com"].contains(u.host())
    }
    /// As it is to be copied: a time is an address too, of the video at that second.
    func address(_ u: URL) -> String {
        u.scheme == "vidimus-time"
            ? "https://youtu.be/\(watching?.video.id ?? "")?t=\(Int(Double(u.absoluteString.dropFirst("vidimus-time:".count)) ?? 0))"
            : u.absoluteString
    }
    func address(_ s: Screen) -> String? {
        switch s {
        case .watch(let v, _): "https://youtu.be/\(v.id)"
        case .channel(let c): "https://www.youtube.com/channel/\(c)"
        case .playlist(let p): "https://www.youtube.com/playlist?list=\(p)"
        case .search(let q):
            URL(string: "https://www.youtube.com/results")?.appending(queryItems: [
                URLQueryItem(name: "search_query", value: q)
            ]).absoluteString
        case .list(_, .other(let i)): "https://www.youtube.com/playlist?list=\(i)"
        case .blank, .list, .part, .downloads: nil
        }
    }
    // MARK: the list a video was opened from

    /// The list beside the open video.
    var queue: Screen? { if case .watch(_, let q) = screen { q } else { nil } }
    /// Whose next and previous a video opened here will have: a list's. A channel and a search are no lists, and
    /// nothing is suggested from them.
    private var source: Screen? {
        switch screen {
        case .list, .playlist, .downloads: screen
        case .watch(_, let q): q
        case .blank, .search, .channel, .part: nil
        }
    }
    /// The Shorts one after another: a list that is not shown, for nobody made it.
    var reeling: Bool { if case .part(_, .shorts)? = queue { true } else { false } }
    /// Within one list a video takes the place of the other, so Back always leads to the list itself.
    func watch(_ v: Video) {
        let s = Screen.watch(v, from: source)
        if case .watch(let old, let q?) = screen, old.id != v.id, q == source {
            nav.put(s, afresh: true)
        } else {
            go(s)
        }
    }
    func aside(_ v: Video) { aside(.watch(v, from: source), name: v.title) }
    /// The pointer stands on a video: the middle button opens it in a tab; ⌘ too where nothing is marked, beside an
    /// open video.
    func point(_ v: Video, marks: Bool = true, _ on: Bool) {
        let s = Screen.watch(v, from: source)
        nav.point(marks ? .thing(s, v.title) : .screen(s, v.title), on)
    }
    func videos(_ s: Screen) -> [Video] {
        s == .downloads
            ? Shelf.shared.saved.filter(\.film).map(\.video).reduce(into: []) { l, v in
                if !l.contains(where: { $0.id == v.id }) { l.append(v) }
            } : store.feeds[s]?.videos ?? []
    }
    /// Of a list where the open video no longer is, the next is the one that came into its place.
    func neighbour(_ d: Int) -> Video? {
        guard case .watch(let v, let q?) = screen else { return nil }
        let all = videos(q)
        let i = all.firstIndex { $0.id == v.id }.map { $0 + d } ?? (d > 0 ? leaf.own.spot : leaf.own.spot - 1)
        return all.indices.contains(i) ? all[i] : nil
    }
    /// To the next chapter, or the one before; from further than three seconds into one, first to its beginning.
    func step(chapter d: Int) { if let c = chapter(d) { player.seek(c.at) } }
    func chapter(_ d: Int) -> Chapter? {
        guard let all = watching?.chapters, !all.isEmpty else { return nil }
        let now = player.place.seconds
        return d > 0 ? all.first { $0.at > now + 0.5 } : all.last { $0.at < now - 3 }
    }
    /// From one Short to the next what plays goes on playing, and each begins again at its end, as on the site;
    /// anywhere else a video waits to be played.
    func step(video d: Int) {
        guard let v = neighbour(d) else { return }
        let on = reeling && player.wants
        watch(v)
        if on { player.play() }
    }
    /// At its end, if it is wanted so, the list goes on by itself, in a tab behind too.
    private func next(_ t: Leaf, _ d: Int) -> Video? {
        guard case .watch(let v, let q?) = t.screen, case let all = videos(q) else { return nil }
        // Taken out of the list meanwhile: the one that came into its place.
        let i = all.firstIndex { $0.id == v.id }.map { $0 + d } ?? (d > 0 ? t.own.spot : t.own.spot - 1)
        return all.indices.contains(i) ? all[i] : nil
    }
    private func onwards(_ t: Leaf, _ d: Int, play: Bool) {
        guard let n = next(t, d), case .watch(_, let q?) = t.screen else { return }
        if t === leaf {
            nav.put(.watch(n, from: q), afresh: true)
        } else {
            nav.put(.watch(n, from: q), behind: t)
            watch(n, in: t)
        }
        if play { t.own.player.play() }
    }
    private func settle(_ leaf: Leaf) {
        guard case .watch(let v, let q?) = leaf.screen else { return }
        if q != .downloads, feed(q).read == .distantPast { if !feed(q).loading { load(q) } }
        let all = videos(q)
        if let i = all.firstIndex(where: { $0.id == v.id }) { leaf.own.spot = i }
        if leaf.own.spot > all.count - 10 { more(q) }
    }

    // MARK: tabs

    func visit(_ id: String) { nav.go(.channel(id)) }
    func sounds(_ t: Leaf) -> Bool { t.own.player.playing }
    /// Another tab has come to the front. What plays in the one left goes on playing.
    func selected(_ t: Leaf, first: Bool) {
        whole = false
        looking = nil
        lastPick = nil
        reach = nil
        greet(t.screen)
        // The likes, Watch Later and comments of a tab are one account's, whoever's list was opened in another tab
        // meanwhile.
        // One chosen by hand since then is this tab's as well.
        if handed.remove(t.id) != nil {
            if let w = t.own.watching, w.who != acting { w.change(acting) }
        } else if case .watch = t.screen, let w = t.own.watching?.who, w != active, signed.contains(w) {
            active = w
            UserDefaults.standard.set(w.id, forKey: "active")
            store.strange()
        }
        guard first else { return }
        if case .watch(let v, _) = t.screen {
            watch(v, in: t)
        } else if case .part(_, .shorts) = t.screen {
            reel(t.screen)
        } else {
            if case .channel(let id) = t.screen { Store.shared.seen(id) }
            load(t.screen)
        }
    }
    func closed(_ t: Leaf) {
        undo.removeAllActions(withTarget: t.own.player)
        t.own.watching?.stop()
        t.own.player.leave()
    }
    /// The search field has the words of the screen, and whose list is seen, by any way, theirs are the likes.
    private func greet(_ s: Screen) {
        if case .search(let q) = s { query = q } else { query = "" }
        here = false
        switch s {
        case .list(let p, _), .part(let p, _):
            if p != active {
                active = p
                UserDefaults.standard.set(p.id, forKey: "active")
                store.strange()
            }
        default: break
        }
    }
    func unask() { greet(screen) }
    /// What the search fields are named by; what a new tab begins with; what stands in a tab's own field.
    static let site = "YouTube"
    var fresh: Screen { Self.fresh(acting) }
    /// Home, where YouTube has one for the account and it is not taken out of the sidebar; else an empty sheet, as
    /// YouTube's own Home is without a history.
    private static func fresh(_ p: Person?) -> Screen {
        p.flatMap {
            Store.shared.signed.contains($0) && Store.shared.has[$0]?.home == true
                && !Store.shared.hidden.contains(Key.key($0, .home)) ? .part($0, .home) : nil
        } ?? .blank
    }
    func typed(_ s: Screen) -> String { if case .search(let q) = s { q } else { address(s) ?? "" } }
    private func watch(_ v: Video, in t: Leaf) {
        t.own.watching?.stop()
        t.own.watching = Watching(v, who: acting, t.own.player)
        t.own.player.remembers = { [weak self] in self?.acting.map { Store.shared.has[$0]?.records == true } ?? false }
        t.own.player.open(v, at: t.own.at ?? t.own.was?.at, rate: t.own.was?.speed, track: t.own.was?.track)
        t.own.at = nil
        t.own.was = nil
        if case .watch(_, .part(_, .shorts)?) = t.screen {
            t.own.player.loops = true
        } else {
            t.own.player.loops = false
        }
        settle(t)
        // What was skipped in the video before is no longer to be come back to.
        undo.removeAllActions(withTarget: t.own.player)
        t.own.player.passed = { [weak p = t.own.player] at in
            guard let p else { return }
            let u = Store.shared.undo
            u.registerUndo(withTarget: p) { p in MainActor.assumeIsolated { p.seek(at) } }
            u.setActionName("Skip Sponsor")
        }
        t.own.player.left = { [weak t] id, part, at in
            if let p = t?.own.watching?.who { Store.shared.saw(id, part, at, p) }
        }
        t.own.player.beside = { [weak t] d in
            if let t { Library.all.first { $0.leaves.contains { $0 === t } }?.onwards(t, d, play: t.own.player.wants) }
        }
        t.own.player.nears = { [weak t] d in
            t.flatMap { t in Library.all.first { $0.leaves.contains { $0 === t } }?.next(t, d) } != nil
        }
        t.own.player.after = { [weak t] in
            if let t {
                if Choice.onwards { Library.all.first { $0.leaves.contains { $0 === t } }?.onwards(t, 1, play: true) }
            }
        }
        t.own.player.home = { [weak t] in
            if let t, let l = Library.all.first(where: { $0.leaves.contains { $0 === t } }) {
                l.select(t)
                Desk.shared.frame(l)?.window.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
        }
        // What YouTube's own page plays goes into the history of the account it plays under.
        t.own.player.under = { [weak self] in self?.opens ?? [] }
    }
    /// Under whom a video may be shown by YouTube's own page: whoever acts, if that account's history is on, for it is
    /// then theirs; otherwise those whose history is
    /// off, the first first.
    private var lenders: [Person] {
        // Only one of whom it is known: an account just signed in has not been asked yet.
        // Not a channel besides an account's own: the page would open under the account's own, and into its history.
        let quiet = Person.all.filter { signed.contains($0) && store.has[$0]?.records == false && $0.page.isEmpty }
        guard let a = acting, !quiet.contains(a), a.page.isEmpty else { return quiet }
        return [a] + quiet
    }
    /// With nothing but channels besides the accounts' own, one of them is still better than no picture.
    private var opens: [Person] {
        let l = lenders
        return l.isEmpty ? [acting].compactMap(\.self) : l
    }
    func name(_ t: Leaf) -> String {
        switch t.screen {
        case .blank: "New Tab"
        case .list(let p, _), .part(let p, _):
            store.people.count > 1 ? "\(title(t.screen)), \(p.name)" : title(t.screen)
        case .downloads, .search: title(t.screen)
        case .playlist, .channel: title(t.screen).isEmpty ? t.name : title(t.screen)
        case .watch(let v, _):
            t.own.watching.flatMap { $0.video.title.isEmpty ? nil : $0.video.title }
                ?? (v.title.isEmpty ? t.name.isEmpty ? "youtu.be/" + v.id : t.name : v.title)
        }
    }
    func title(_ s: Screen) -> String {
        switch s {
        case .list(_, .later): "Watch Later"
        case .list(_, .liked): "Liked"
        case .list(let p, .other(let i)): store.has[p]?.decks.first { $0.id == i }?.name ?? store.feeds[s]?.title ?? ""
        case .part(_, let part): part.name
        case .downloads: "Downloads"
        case .search(let q): q
        case .watch, .blank: ""
        case .playlist: store.feeds[s]?.title ?? ""
        case .channel: store.feeds[s]?.head?.name ?? ""
        }
    }
    /// A picture being looked at whole.
    var looking: Looking?

    /// The front tab shows this one from now on.
    func shown(_ s: Screen) {
        lastPick = nil
        reach = nil
        looking = nil
        if case .watch(let v, _) = s {
            watch(v, in: leaf)
            return
        }
        whole = false
        undo.removeAllActions(withTarget: player)
        player.leave()
        watching?.stop()
        watching = nil
        if case .channel(let id) = s { Store.shared.seen(id) }
        greet(s)
        Shelf.shared.look()
        if s == .blank { return }
        // The Shorts begin with the first at once; the list itself is never shown.
        if case .part(_, .shorts) = s {
            reel(s)
            return
        }
        switch s {
        case .list, .part(_, .history), .part(_, .playlists): load(s)
        default: if feed(s).read < .now - 300 { load(s) }
        }
    }
    private func reel(_ s: Screen) {
        let f = feed(s)
        f.items = []
        f.next = nil
        load(s)
        Task {
            while f.loading { try? await Task.sleep(for: .milliseconds(50)) }
            if screen == s, let v = f.videos.first { nav.put(.watch(v, from: s)) }
        }
    }

    // MARK: the whole screen, the keys

    var isWhole: Bool { whole }
    var canWhole: Bool { player.video != nil }
    func toggleWhole() { whole.toggle() }
    func leaveWhole() { whole = false }
    func endWhole() { whole = false }
    func playOrPause() { player.toggle() }
    var canPickAll: Bool { watching == nil && listed.contains { $0.video != nil } }

    private func load(_ s: Screen) { store.load(s, by: acting) }
    func more() { more(screen) }
    func more(_ s: Screen) { store.more(s, by: acting) }
    func refresh(asked: Bool = false) {
        if watching == nil {
            load(screen)
        } else if asked {
            watching?.afresh()
            if player.fault != nil { player.again() }
            if let q = queue { load(q) }
        }
        Shelf.shared.look()
        for p in signed {
            let s = Screen.list(p, .later)
            if s != screen { load(s) }
            store.survey(p, after: asked ? 0 : 1800)
        }
    }
    func tab(_ t: Tab) {
        guard let f = shown, f.tab != t || f.find != nil else { return }
        f.tab = t
        f.find = nil
        anew(f)
    }
    private func anew(_ f: Feed) {
        picked = []
        f.items = []
        f.next = nil
        f.sorts = [:]
        f.sort = "Latest"
        load(screen)
    }
    /// Narrower, or wide again: the key YouTube gave with the filter holds those already on.
    func sieve(_ s: Sieve?) {
        guard let f = shown, case .search = screen else { return }
        f.sieve = s?.key
        anew(f)
    }
    func sort(_ n: String) {
        guard let f = shown, case .channel(let id) = screen, let k = f.sorts[n] else { return }
        let old = f.sort
        let t = f.tab
        f.sort = n
        let who = acting
        f.load(
            { try await YouTube.shared.channel(id, t, who: who, next: k) },
            failed: { [weak self] in
                f.sort = old
                self?.told($0.localizedDescription)
            })
    }
    /// What the screen shows, the downloads too, those under way first.
    var listed: [Item] {
        let all = screen == .downloads ? kept : shown?.items ?? []
        guard let w = sifting else { return all }
        return all.filter { i in
            guard let v = i.about else { return false }
            return w.allSatisfy { v.title.localizedStandardContains($0) || v.channel.localizedStandardContains($0) }
        }
    }
    /// A whole film stands there as the video it is; its sound, a part of it, its subtitles as files. One being fetched
    /// again stands once.
    private var kept: [Item] {
        let s = Shelf.shared
        let on = Set(s.coming.map(\.id))
        // The same film twice, in a playlist's folder and elsewhere: a list has each video once, so the one lying by
        // itself is the video (its key is the
        // video's, and two rows of one name may not be) and the others are files.
        let saved = s.saved.filter { !on.contains($0.id) }
        var had = Set((s.coming.map(\.id) + saved.map(\.id)))
        func row(_ k: String, _ v: Video, _ film: Bool) -> Item {
            film && (k == v.id || had.insert(v.id).inserted) ? .video(v) : .file(k, v)
        }
        return s.coming.map { row($0.id, $0.video, $0.want.whole) } + saved.map { row($0.id, $0.video, $0.film) }
    }
    /// What the search field may look through besides YouTube, by its name: a list by its titles as one types, a
    /// channel on Return.
    var place: String? {
        switch screen {
        case .list, .playlist, .part(_, .history), .downloads, .channel: title(screen).isEmpty ? nil : title(screen)
        default: nil
        }
    }
    var sifting: [String]? {
        guard here, place != nil else { return nil }
        if case .channel = screen { return nil }
        let w = query.split(separator: " ").map(String.init)
        return w.isEmpty ? nil : w
    }

    /// What is typed or pasted into the search field: a link is opened, words are searched for.
    func search() {
        // A link is a link wherever the field looks.
        if here, place != nil, link(query) { return }
        guard here, place != nil else {
            search(query)
            return
        }
        if case .channel = screen, let f = shown {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            f.find = q.isEmpty ? nil : q
            anew(f)
        }
    }
    func search(_ words: String) {
        let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if !link(q) { go(.search(q)) }
    }
    private func link(_ s: String) -> Bool {
        let q = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.contains("."), !q.contains(" "), let u = URL(string: q.hasPrefix("http") ? q : "https://" + q), open(u)
        else { return false }
        query = ""
        return true
    }
    /// A link to YouTube, from Telegram or anywhere else.
    @discardableResult func open(_ u: URL) -> Bool {
        guard let host = u.host()?.replacing(#/^(www|m)\./#, with: "") else { return false }
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let part = Array(u.pathComponents.dropFirst())
        func value(_ n: String) -> String? { q.first { $0.name == n }?.value }
        func video(_ id: String?) -> Bool {
            guard let id, id.wholeMatch(of: #/[A-Za-z0-9_-]{11}/#) != nil else { return false }
            // A link into a playlist brings the playlist along; a mix, which YouTube makes up itself, does not.
            let l = value("list").flatMap { l in
                mine(l) ?? (["PL", "UU", "FL", "OLAK"].contains { l.hasPrefix($0) } ? Screen.playlist(l) : nil)
            }
            land(
                .watch(Shelf.shared.saved.first { $0.id == id }?.video ?? Video(id: id, title: ""), from: l),
                at: (value("t") ?? value("start")).flatMap(Self.moment))
            return true
        }
        if host == "youtu.be" { return video(part.first) }
        guard host == "youtube.com" else { return false }
        switch part.first ?? "" {
        case "watch": return video(value("v"))
        case "live", "shorts", "embed", "v": return video(part.dropFirst().first)
        case "playlist":
            guard let l = value("list") else { return false }
            land(mine(l) ?? .playlist(l))
            return true
        case "results":
            guard let w = value("search_query") else { return false }
            land(.search(w))
            return true
        case "channel":
            guard part.count > 1 else { return false }
            visit(channel: part[1], part.last)
            return true
        case let c where c.hasPrefix("@") || ["c", "user"].contains(c):
            let base = "https://www.youtube.com/" + (c.hasPrefix("@") ? c : part.prefix(2).joined(separator: "/"))
            let (a, h, here) = (apart, behind, leaf)
            // The answer takes a moment: if another tab was gone to by then, it does not take that one's place.
            Task {
                do {
                    let c = try await YouTube.shared.channel(at: base)
                    let gone = !a && leaf !== here
                    (apart, behind) = (a || gone, h || gone)
                    visit(channel: c, part.last)
                    (apart, behind) = (false, false)
                } catch { notice = error.localizedDescription }
            }
            return true
        default: return false
        }
    }
    /// A list of an account signed in to, opened through it: a guest is not shown a private one.
    private func mine(_ id: String) -> Screen? {
        if let a = acting, id == "WL" || id == "LL" { return .list(a, id == "WL" ? .later : .liked) }
        return Person.all.first { signed.contains($0) && store.has[$0]?.decks.contains { $0.id == id } == true }.map {
            .list($0, .other(id))
        }
    }
    private func visit(channel id: String, _ last: String?) {

        let f = feed(.channel(id))
        let t: Tab? = last == "streams" ? .streams : last == "videos" ? .videos : nil
        if let t, f.tab != t {
            f.tab = t
            f.items = []
            f.next = nil
            f.sorts = [:]
            f.sort = "Latest"
            f.read = .distantPast
        }
        land(.channel(id))
    }
    /// «90», «90s», «1h2m3s» to seconds.
    static func moment(_ s: String) -> Double? {
        if let n = Double(s) { return n }
        guard let m = s.wholeMatch(of: #/(?:([0-9]+)h)?(?:([0-9]+)m)?(?:([0-9]+)s)?/#) else { return nil }
        return [(m.1, 3600.0), (m.2, 60), (m.3, 1)].reduce(0) { $0 + (Double($1.0 ?? "") ?? 0) * $1.1 }
    }

    // MARK: the accounts

    /// nil: another account than those here.
    func signIn(_ p: Person?) {
        SignIn.show(p) { [weak self] all in
            guard let self, let p = all.first else { return }
            all.forEach(Jar.forget)
            dead = nil
            all.forEach(store.signed(in:))
            if active == nil || Person.all.count == all.count {
                hand(to: p)
                if screen == .blank { nav.go(.list(p, .later)) }
            }
            if case .watch(let v, _) = screen, active == p {
                watching?.stop()
                watching = Watching(v, who: p, player)
                if player.fault != nil { player.again() }
            }
        }
    }
    /// The likes, Watch Later and comments are this one's from now on; the video goes on.
    private var handed: Set<Leaf.ID> = []  // the tabs that have not heard of it yet
    func hand(to p: Person) {
        active = p
        handed = Set(leaves.filter { $0 !== leaf && $0.own.watching != nil }.map(\.id))
        UserDefaults.standard.set(p.id, forKey: "active")
        if let w = watching {
            w.change(acting)
            if player.bySite { player.again() }
        }
        store.strange()
        if case .channel = screen { load(screen) }
    }
    /// Who acts now; nobody signed in: the window is offered.
    private func hand() -> Person? {
        if let acting { return acting }
        signIn(active)
        return nil
    }
    func failed(_ e: Error) {
        if case .signedOut(let p)? = e as? Fault {
            store.lost(p)
        } else if !(e is CancellationError) {
            notice = (e as? Fault)?.localizedDescription ?? "No connection."
        }
    }

    func holds(_ l: YouTube.List, _ id: String, _ p: Person? = nil) -> Bool {
        (p ?? active).map { store.holds(l, id, $0) } ?? false
    }
    func liked(_ id: String) -> Bool {
        if let l =
            (store.tabs.lazy.compactMap { $0.own.watching }.first { $0.video.id == id && $0.who == self.active })?.liked
        {
            return l
        }
        return holds(.liked, id)
    }
    /// Seen at once; if YouTube does not take it, it goes back and is told.
    func like(_ v: Video) {
        guard let p = hand() else { return }
        store.set(.liked, v, !liked(v.id), p)
    }
    func later(_ v: Video) {
        guard let p = hand() else { return }
        store.set(.later, v, !holds(.later, v.id), p)
    }
    func later(_ l: [Video], _ p: Person) {
        for v in l.reversed() where !store.holds(.later, v.id, p) { store.set(.later, v, true, p) }
    }
    func later(_ l: [Video], _ on: Bool) {
        guard let p = hand() else { return }
        for v in on ? l.reversed() : l where holds(.later, v.id) != on { store.set(.later, v, on, p) }
    }
    func disliked(_ id: String) -> Bool {
        store.tabs.lazy.compactMap { $0.own.watching }.first { $0.video.id == id && $0.who == self.active }?.disliked
            == true
    }
    func dislike(_ v: Video) {
        guard let p = hand() else { return }
        store.dislike(v, !disliked(v.id), p)
    }
    func follows(_ id: String) -> Bool { store.follows(id, active) }
    /// Under which account a channel stands in the sidebar: the acting one's, if it follows it.
    func follower(of id: String) -> Person? {
        if let active, store.follows(id, active) { return active }
        return store.people.map { Person($0.id) }.first { store.follows(id, $0) }
    }
    func follow(_ id: String, _ name: String, _ art: String?, _ on: Bool, _ f: Follow?) {
        guard let p = hand() else { return }
        store.follow(id, name, art, on, key: on ? f?.join : f?.leave, p)
    }
    func ring(_ b: Follow.Bell, of id: String) { if let p = hand() { store.ring(b, of: id, p) } }

    // MARK: downloads

    /// All of a playlist, read to its end, into a folder of its own, numbered as it stands.
    func download(_ s: Screen, _ name: String, _ want: Want = Want()) {
        let y = YouTube.shared
        let (l, p): (YouTube.List, Person?)
        switch s {
        case .list(let who, let x): (l, p) = (x, who)
        case .playlist(let i): (l, p) = (.other(i), nil)
        default: return
        }
        store.gather(name, want) { try await y.list(l, who: p, next: $0) }
    }

    // MARK: playlists

    var decks: [Deck] { active.flatMap { store.has[$0]?.decks.filter(\.mine) } ?? [] }
    func add(_ v: [Video], to d: Deck, _ p: Person? = nil) {
        guard let p = p ?? hand() else { return }
        for x in v where !store.holds(.other(d.id), x.id, p) { store.set(.other(d.id), x, true, p) }
    }
    /// A line for the name opens in the sidebar; until the name is given nothing is made.
    func newDeck(with v: [Video] = [], _ p: Person? = nil) {
        guard let p = p ?? hand() else { return }
        bringing = v
        name(Key.new(p), p)
    }
    /// The line for a name is in the sidebar, so the sidebar and its folder are opened for it.
    func name(_ k: String, _ p: Person) {
        store.hidden.remove(Key.key(p, .playlists))
        store.hidden.remove(k)
        store.open.insert(Key.key(p, .playlists))
        wanted += 1
        naming = k
    }
    private(set) var wanted = 0  // the sidebar has been asked for
    func named(_ s: String) {
        let n = naming
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = bringing
        naming = nil
        bringing = []
        guard let n, !t.isEmpty else { return }
        for c in store.people {
            let p = Person(c.id)
            if n == Key.new(p) {
                store.create(t, v, p)
            } else if let d = store.has[p]?.decks.first(where: { Key.key(p, $0) == n }) {
                store.rename(d, t, p)
            }
        }
    }
    func doom(_ d: Doom) {
        switch d {
        case .deck(let d, let p): store.delete(d, p)
        case .account(let p): store.remove(p)
        case .past(let p): store.pastClear(p)
        }
    }
    /// The list on the screen may be put into another order by hand: an account's own, seen whole and not sifted.
    var ordered: (YouTube.List, Person)? {
        guard case .list(let p, let l) = screen, l != .liked, sifting == nil, signed.contains(p),
            !l.last || feed(screen).own
        else { return nil }
        return (l, p)
    }
    func move(_ ids: [String], before next: String?) {
        if let (l, p) = ordered { store.move(ids, before: next, in: l, p) }
    }
    func send(away v: Video, _ how: Store.Away) {
        if case .part(let p, _) = screen { store.send(away: v, how, in: screen, p) }
    }
    /// What a video can be taken out of here: Watch Later, Liked, the downloads. One press of Undo brings all of them
    /// back.
    func canRemove(_ l: [Video]) -> Bool {
        switch screen {
        case .list(_, let x): !l.isEmpty && (!x.last || feed(screen).own)
        case .part(_, .history): !l.isEmpty
        case .downloads: l.contains { Shelf.shared.file($0.id) != nil }
        default: false
        }
    }
    func remove(_ l: [Video]) {
        guard canRemove(l) else { return }
        if case .list(let p, let which) = screen {
            for v in l { store.set(which, v, false, p) }
        } else if case .part(let p, _) = screen {
            for v in l { store.send(away: v, .past, in: screen, p) }
        } else {
            for v in l where Shelf.shared.file(v.id) != nil { Shelf.shared.remove(v.id, undo) }
        }
        picked.subtract(l.map(\.id))
    }
    var canRemovePicked: Bool { canRemove(marked) }
    func removePicked() { remove(marked) }
    // MARK: marked videos, links, Markdown

    /// ⌘ and Shift as in a list of Finder's (read off it in macOS 27, 2026-12-26): ⌘ puts one in or out, while
    /// something is marked; with nothing marked ⌘ opens a tab, as in Safari; Shift takes all from the last
    /// one pressed to this one, and a second Shift draws the same stretch longer or shorter; what else is marked stays.
    /// With nothing marked Shift marks
    /// the one alone, where Finder would begin from the top of the list.
    func pick(_ v: Video) {
        if picked.contains(v.id) { picked.remove(v.id) } else { picked.insert(v.id) }
        lastPick = v.id
        reach = nil
        stretch = []
    }
    func pick(upTo v: Video) {
        reach = nil
        let all = listed.compactMap(\.video?.id)
        guard !picked.isEmpty, let to = all.firstIndex(of: v.id),
            let from = lastPick.flatMap({ all.firstIndex(of: $0) })
        else {
            picked = [v.id]
            lastPick = v.id
            stretch = []
            return
        }
        let new = Set(all[min(from, to)...max(from, to)])
        picked = picked.subtracting(stretch).union(new)
        stretch = new
    }
    @ObservationIgnored private var stretch: Set<String> = []  // what the last Shift has taken
    /// How many stand beside one another, and which are seen whole: the page says.
    @ObservationIgnored var across = 1
    @ObservationIgnored var visible: Set<String> = []
    struct Reach: Equatable { var id: String, turn: Int }
    private(set) var reached = Reach(id: "", turn: 0)
    @ObservationIgnored private var reach: String?  // the far end of what Shift and the arrows have marked
    /// The arrows go from one video to the next and mark it, with Shift more of them, as in Finder; Return opens the
    /// one marked.
    func walk(_ code: Int, _ shift: Bool) -> Bool {
        let all = listed.compactMap(\.video).filter { $0.tall != true }
        guard !all.isEmpty else { return false }  // Shorts are not marked
        if code == 36 || code == 76 {
            guard !shift, picked.count == 1, let v = all.first(where: { picked.contains($0.id) }) else { return false }
            watch(v)
            return true
        }
        guard let d = [123: -1, 124: 1, 125: across, 126: -across][code], across > 1 || code > 124 else { return false }
        let to: Video
        if let at = (reach ?? lastPick ?? picked.first).flatMap({ i in
            picked.contains(i) ? all.firstIndex { $0.id == i } : nil
        }) {
            // A last row shorter than the others is reached all the same.
            to =
                all[
                    all.indices.contains(at + d)
                        ? at + d : d > 1 && at / across < (all.count - 1) / across ? all.count - 1 : at]
        } else {
            to = all.first { visible.contains($0.id) } ?? all[0]
        }
        if shift {
            pick(upTo: to)
        } else {
            picked = [to.id]
            lastPick = to.id
            stretch = []
        }
        reach = to.id
        if !visible.contains(to.id) { reached = Reach(id: to.id, turn: reached.turn + 1) }
        return true
    }
    func pickAll() { picked = Set(listed.compactMap(\.video?.id)) }
    var marked: [Video] {
        let p = picked
        return p.isEmpty ? [] : listed.compactMap(\.video).filter { p.contains($0.id) }
    }
    func copy(_ v: [Video]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(v.map { "https://youtu.be/\($0.id)" }.joined(separator: "\n"), forType: .string)
    }
    func told(_ s: String) { Word.shared.say(s) }
    func markdown(_ v: [Video]) { store.markdown(v, of: screen) }

}

/// What stands around the open video.
@MainActor @Observable final class Watching {
    private(set) var video: Video
    private(set) var who: Person?
    private(set) var page: Page?
    private(set) var text = ""
    private(set) var comments: [Comment] = []
    private(set) var count = ""
    private(set) var sorts: [(name: String, token: String)] = []
    private(set) var sort = "Top"
    private(set) var loading = true
    private(set) var fault: String?
    private(set) var answers: [String: [Comment]] = [:]
    private(set) var asking: Set<String> = []
    private(set) var chat: [Line] = []
    var liked: Bool?
    var disliked: Bool?
    private(set) var offered: [Video] = []  // what YouTube recommends beside it, with the titles as everywhere here
    /// The channel was subscribed to or left, or its bell set, from anywhere in the app.
    func follows(_ id: String, _ on: Bool) { if page?.channel?.id == id { page?.follow?.on = on } }
    func rang(_ id: String, _ f: (Follow?) -> Follow?) { if page?.channel?.id == id { page?.follow = f(page?.follow) } }
    var chatting = false  // on the whole screen, where the chat and the comments share one place
    /// A stream has its chat beside the video. Known from the first answer about the video, before its picture, so
    /// nothing moves later.
    var hasChat: Bool { page.map { $0.chat != nil } ?? player.reel.map { $0.live || $0.wasLive } ?? video.live }
    private(set) var heard = false  // the chat has answered
    var answering: Comment?
    /// The comments put into another language: the words, kept, and those that stand so now.
    var said: [String: String] = [:]
    var turned: Set<String> = []
    func words(_ c: Comment) -> String { turned.contains(c.id) ? said[c.id] ?? c.text : c.text }
    private(set) var editing: Comment?  // one's own, being written anew in the same field
    func edit(_ c: Comment?) {
        if c != nil, editing == nil { before = draft }
        withAnimation(Motion.move) {
            answering = nil
            editing = c
        }
        draft = c?.text ?? before
        if c == nil { before = "" }
    }
    @ObservationIgnored private var before = ""  // what was begun when the editing began
    /// Gone at once; if YouTube does not take it, it stands in its place again.
    func drop(_ c: Comment) {
        guard let who, let key = c.drop else { return }
        let (all, under) = (comments, answers)
        withAnimation(Motion.move) {
            comments.removeAll { $0.id == c.id }
            for k in answers.keys { answers[k]?.removeAll { $0.id == c.id } }
        }
        Store.shared.changing += 1
        Task {
            defer { Store.shared.changing -= 1 }
            do { try await YouTube.shared.vote(key, who: who) } catch {
                comments = all
                answers = under
                Library.front.failed(error)
            }
        }
    }
    private func rewrite(_ c: Comment, _ t: String, _ who: Person) {
        guard let key = c.change else { return }
        sending = true
        Store.shared.changing += 1
        Task {
            defer {
                sending = false
                Store.shared.changing -= 1
            }
            do {
                try await YouTube.shared.rewrite(t, key, deep: c.deep, who: who)
                said[c.id] = nil
                turned.remove(c.id)
                withAnimation(Motion.move) {
                    draft = before
                    before = ""
                    editing = nil
                    if let i = comments.firstIndex(where: { $0.id == c.id }) { comments[i].text = t }
                    for k in answers.keys {
                        if let i = answers[k]?.firstIndex(where: { $0.id == c.id }) { answers[k]?[i].text = t }
                    }
                }
            } catch { Library.front.failed(error) }
        }
    }
    var draft = ""
    private(set) var sending = false
    @ObservationIgnored private var next: String?
    @ObservationIgnored private var write: String?
    @ObservationIgnored private var works: [Task<Void, Never>] = []
    @ObservationIgnored private var talking: Task<Void, Never>?
    var canWrite: Bool { who != nil && (write != nil || answering != nil) }
    private(set) var ready = false  // the first page of comments is here

    let player: Player
    init(_ v: Video, who: Person?, _ player: Player) {
        video = v
        self.who = who
        self.player = player
        if let d = Store.shared.drafts[v.id], d.who == who {
            draft = d.text
            answering = d.to
        }
        again()
        tell()
    }
    /// What is recommended is asked for its titles only when it is to be seen.
    func recommend() {
        guard offered.isEmpty, Store.shared.recommends(who), let m = page?.more, !m.isEmpty else { return }
        works.append(
            Task {
                let n = await YouTube.shared.named(m)
                if !Task.isCancelled { offered = n }
            })
    }
    /// An account whose watch history is on tells YouTube what is watched, as the site does: that it has begun, and
    /// every forty seconds the stretch seen
    /// since. YouTube's own page (`bySite`) tells it by itself.
    @ObservationIgnored private var telling: Task<Void, Never>?
    private func tell() {
        telling?.cancel()
        telling = Task { [player] in
            guard !video.live, let who, Store.shared.has[who]?.records == true,
                var r = try? await YouTube.shared.report(video.id, who: who), !Task.isCancelled
            else { return }
            let asked = Date.now
            if let s = r.from, player.video?.id == video.id { player.aim(s) }
            while !(player.playing && !player.waiting) || player.bySite {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard !player.live else { return }
            // The addresses grow old while a tab waits to be played.
            if asked < .now - 1800, let n = try? await YouTube.shared.report(video.id, who: who) { r = n }
            let told = r
            var from = player.place.seconds
            var last = from
            func send(_ a: Double?, _ b: Double) {
                Task.detached { await YouTube.shared.tell(told, from: a, to: b, who: who) }
            }
            send(nil, from)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let now = player.video?.id == video.id ? player.place.seconds : last
                let leapt = now < last - 1 || now > last + 5
                if leapt || Task.isCancelled || now - from >= 40 {
                    if last > from + 1 { send(from, leapt ? last : now) }
                    from = now
                }
                last = now
            }
        }
    }
    func stop() {
        works.forEach { $0.cancel() }
        talking?.cancel()
        telling?.cancel()
        counting?.cancel()
        if editing != nil { return }  // an old comment being changed is no draft of a new one
        if !draft.isEmpty {
            Store.shared.drafts[video.id] = (draft, answering, who)
        } else if Store.shared.drafts[video.id]?.who == who {
            Store.shared.drafts[video.id] = nil
        }
    }
    /// What the video itself tells: its title, channel and description.
    private func name() async {
        let r: (video: Video, text: String)
        do {
            let f = try await YouTube.shared.facts(video.id)
            r = (f.video, f.text)
        } catch Fault.later(let s) { r = (s.video, s.text) } catch {
            nameless = true
            christen()
            return
        }
        guard !Task.isCancelled else { return }
        // In a preferred language, if it is translated; both at once, so the title does not change under the eye.
        let (own, t) = await YouTube.shared.translated(video.id, or: r.video.title)
        guard !Task.isCancelled else { return }
        let old = video
        video = r.video
        video.info = old.info
        video.tall = old.tall
        video.title = t?.title ?? own
        player.call(video.title)
        text = t.flatMap { $0.text.isEmpty ? nil : $0.text } ?? r.text
        named = true
        divide()
    }
    private var named = false
    @ObservationIgnored private var nameless = false
    /// A video YouTube does not give: its page still says what it is called and whose it is.
    private func christen() {
        guard nameless, video.title.isEmpty, let p = page, !p.title.isEmpty else { return }
        video.title = p.title
        if let c = p.channel {
            video.channel = c.name
            video.channelID = c.id
        }
        player.call(p.title)
    }
    func retitle() {
        named = false
        offered = []
        works.append(Task { await name() })
        recommend()
    }
    private func read() async {
        do {
            let p: Page
            loading = true
            fault = nil
            do { p = try await YouTube.shared.page(video.id, who: who) } catch Fault.signedOut(let w) {
                Store.shared.lost(w)
                who = nil
                p = try await YouTube.shared.page(video.id, who: nil)
            }
            guard !Task.isCancelled else { return }
            page = p
            liked = p.liked
            disliked = p.disliked
            divide()
            recommend()
            christen()
            if p.going { follow() }
            if p.chat != nil { talk() }
            if p.chat != nil, !p.replay {
                loading = false
                chatting = true
                return
            }  // a stream that is on has a chat and no comments
            guard let c = p.comments else {
                loading = false
                return
            }
            await fill(c, fresh: true)
            // nobody has written under the record: what is there is the chat
            if p.replay, ready, comments.isEmpty { chatting = true }
        } catch {
            if !Task.isCancelled {
                fault = (error as? Fault)?.localizedDescription ?? "No connection."
                loading = false
            }
        }
    }
    @ObservationIgnored private var counting: Task<Void, Never>?
    /// While a stream is on, or waited for, the number of those there goes along, as on the site.
    private func follow() {
        counting?.cancel()
        counting = Task { [id = video.id] in
            var key: String?
            var missed = 0
            while !Task.isCancelled, missed < 5 {
                let n = try? await YouTube.shared.watching(id, next: key, who: who)
                guard !Task.isCancelled else { return }
                if let n, !n.views.isEmpty {
                    missed = 0
                    if page?.views != n.views { page?.views = n.views }
                } else {
                    missed += 1
                }
                key = n?.next
                try? await Task.sleep(for: .seconds(max(5, n?.wait ?? 15)))
            }
        }
    }
    private func ask(_ token: String) async throws -> Comments {
        do { return try await YouTube.shared.comments(token, who: who) } catch Fault.signedOut(let w) {
            Store.shared.lost(w)
            who = nil
            return try await YouTube.shared.comments(token, who: nil)
        }
    }
    @ObservationIgnored private var turn = 0
    private func fill(_ token: String, fresh: Bool, order: String? = nil) async {
        turn += 1
        let mine = turn
        loading = true
        fault = nil
        do {
            let c = try await ask(token)
            guard !Task.isCancelled, mine == turn else { return }
            if let order { sort = order }
            if fresh {
                comments = c.list
                count = c.count
                if !c.sorts.isEmpty { sorts = c.sorts }
                write = c.write ?? write
            } else {
                let have = Set(comments.map(\.id))
                comments += c.list.filter { !have.contains($0.id) }
            }
            next = c.next
            ready = true
            if chapters.isEmpty { divide() }
        } catch {
            guard !Task.isCancelled, mine == turn else { return }
            let why = (error as? Fault)?.localizedDescription ?? "No connection."
            if order != nil {
                Word.shared.say(why)
            } else {
                fault = why
                if !fresh { next = token }
            }
        }
        loading = false
    }
    /// The other person: the same video, their like and their keys to write with.
    func change(_ p: Person?) {
        guard p != who else { return }
        who = p
        liked = nil
        disliked = nil
        write = nil
        answering = nil
        if editing != nil {
            editing = nil
            draft = ""
        }
        page?.follow = nil
        tell()
        if page?.chat != nil { talk() }  // the chat is to be written in by this one
        // The likes shown and their keys were the other one's: nothing to press until this one's come.
        func bare(_ l: [Comment]) -> [Comment] {
            l.map {
                var c = $0
                c.liked = false
                c.like = nil
                c.unlike = nil
                c.change = nil
                c.drop = nil
                return c
            }
        }
        comments = bare(comments)
        answers = answers.mapValues(bare)
        works.append(
            Task {
                guard let n = try? await YouTube.shared.page(video.id, who: p), !Task.isCancelled, who == p else {
                    return
                }
                liked = n.liked
                disliked = n.disliked
                page?.follow = n.follow
                recommend()
                if let c = n.comments { await fill(c, fresh: true) }
                for c in comments where answers[c.id] != nil { await answers(to: c) }
            })
    }
    /// All that is told about the video asked for anew, in its place; the picture and the scroll stay.
    func afresh() {
        named = false
        offered = []
        works.append(Task { await name() })
        works.append(Task { await read() })
    }
    /// Asks for whatever has not come yet.
    func again() {
        if !named { works.append(Task { await name() }) }
        if comments.isEmpty, chat.isEmpty { works.append(Task { await read() }) } else if fault != nil { more() }
    }
    func more() {
        guard !loading, let n = next else { return }
        next = nil
        works.append(Task { await fill(n, fresh: false) })
    }
    func order(_ n: String) {
        guard let t = sorts.first(where: { $0.name == n })?.token else { return }
        works.append(Task { await fill(t, fresh: true, order: n) })
    }
    func unfold(_ c: Comment) {
        if answers[c.id] != nil {
            withAnimation(Motion.move) { answers[c.id] = nil }
            return
        }
        works.append(Task { await answers(to: c) })
    }
    private func answers(to c: Comment) async {
        guard var token = c.more, asking.insert(c.id).inserted else { return }
        defer { asking.remove(c.id) }
        // YouTube hands answers out by ten; all of them are wanted, up to a sane number.
        var all: [Comment] = []
        for _ in 0..<50 {
            do {
                let r = try await ask(token)
                guard !Task.isCancelled, all.isEmpty || answers[c.id] != nil else { return }  // folded meanwhile
                let first = all.isEmpty
                all += r.list
                withAnimation(first ? Motion.move : nil) { answers[c.id] = all }
                guard let n = r.next else { return }
                token = n
            } catch {
                if !Task.isCancelled { Word.shared.say((error as? Fault)?.localizedDescription ?? "No connection.") }
                return
            }
        }
    }
    private func mark(_ id: String, _ on: Bool) {
        if let i = comments.firstIndex(where: { $0.id == id }) { comments[i].liked = on }
        for (k, l) in answers { if let i = l.firstIndex(where: { $0.id == id }) { answers[k]?[i].liked = on } }
    }
    @ObservationIgnored private var votes: [String: Task<Void, Never>] = [:]
    /// Seen at once, as a video's like; pressed again before YouTube has answered, it waits its turn, so the last press
    /// is what stays.
    func like(_ c: Comment) {
        let on = !c.liked
        guard let who, let key = on ? c.like : c.unlike else { return }
        let before = votes[c.id]
        mark(c.id, on)
        Store.shared.changing += 1
        votes[c.id] = Task {
            defer { Store.shared.changing -= 1 }
            await before?.value
            do { try await YouTube.shared.vote(key, who: who) } catch {
                if self.who == who { mark(c.id, !on) }
                Library.front.failed(error)
            }
        }
    }
    func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let who, let c = editing, !t.isEmpty, !sending {
            rewrite(c, t, who)
            return
        }
        guard let who, !t.isEmpty, !sending, let key = answering.map(\.answer) ?? write else { return }
        let to = answering
        sending = true
        Store.shared.changing += 1
        Task {
            defer {
                sending = false
                Store.shared.changing -= 1
            }
            do {
                try await YouTube.shared.write(t, key, answer: to != nil, who: who)
                withAnimation(Motion.move) {
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines) == t {
                        draft = ""
                        Store.shared.drafts[video.id] = nil
                        answering = nil
                    }
                }  // what was begun meanwhile stays
                let mine = Comment(
                    id: UUID().uuidString, author: who.name, channelID: nil, art: Store.shared.card(who)?.face, text: t,
                    when: "now", likes: "", replies: 0, more: nil, answer: nil)
                if let to {
                    if answers[to.id] == nil { await answers(to: to) }
                    if answers[to.id]?.contains(where: { $0.text == t && $0.when.contains("second") }) != true {
                        answers[to.id, default: []].append(mine)
                    }
                } else {
                    comments.insert(mine, at: 0)
                }
            } catch { Library.front.failed(error) }
        }
    }

    // MARK: chapters

    var marking = false  // the list of chapters is open
    /// YouTube's own; or else the time codes of the description, or of a comment, for viewers write them too.
    private(set) var chapters: [Chapter] = []
    private func divide() {
        let c = found()
        if c != chapters {
            chapters = c
            if c.isEmpty { marking = false }
        }
    }
    private func found() -> [Chapter] {
        if let c = page?.chapters, c.count > 1 { return c }
        let long = player.reel?.seconds ?? 0
        let told = Chapter.read(text, least: 2, within: long)
        if !told.isEmpty { return told }
        return comments.lazy.map { Chapter.read($0.text, least: 3, within: long) }.first { !$0.isEmpty } ?? []
    }

    // MARK: the chat

    private(set) var pen: String?  // the key to write in the chat, only while the stream is on
    var awaits: Bool { who != nil && !heard && page?.replay == false }
    private(set) var most = 200  // letters in one line of it
    private(set) var shut: String?  // why nothing may be written: YouTube's own words
    var line = ""  // begun and not sent
    private(set) var saying = false
    private(set) var aiming = 0  // an answer has been begun: the field takes the keyboard
    /// An answer in a chat is a line with the other's name before it; YouTube shows it to them marked.
    func answer(_ l: Line) {
        let n = (l.author.hasPrefix("@") ? l.author : "@" + l.author) + " "
        if !line.hasPrefix(n) { line = n + line }
        aiming += 1
    }
    func say() {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let who, let pen, !t.isEmpty, t.count <= most, !saying else { return }
        saying = true
        Store.shared.changing += 1
        Task {
            defer {
                saying = false
                Store.shared.changing -= 1
            }
            do {
                let l = try await YouTube.shared.say(t, pen, who: who)
                if line.trimmingCharacters(in: .whitespacesAndNewlines) == t { line = "" }
                if let l { hear(Chat(lines: [l])) }
            } catch { Library.front.failed(error) }
        }
    }
    /// So many lines stand in the window; the file has all of them.
    private static let shown = 2000
    @ObservationIgnored private lazy var record = Record(video.id)
    @ObservationIgnored private var had: Set<String> = []
    private func hear(_ c: Chat) {
        record.add(c)
        var l = chat + c.lines.filter { had.insert($0.id).inserted }
        if !c.gone.isEmpty || !c.banned.isEmpty {
            for i in l.indices where l[i].gone != true && record.isGone(l[i].id) { l[i].gone = true }
        }
        if l != chat { chat = l.suffix(Self.shown) }
    }
    private func ask(chat t: String, at: Double?) async throws -> Chat {
        do { return try await YouTube.shared.chat(t, at: at, who: who) } catch Fault.signedOut(let w) {
            Store.shared.lost(w)
            who = nil
            return try await YouTube.shared.chat(t, at: at)
        }
    }
    private func talk() {
        talking?.cancel()
        chat = []
        had = []
        heard = false
        pen = nil
        shut = nil
        guard let first = page?.chat else { return }
        let replay = page?.replay == true
        let place = player.place
        talking = Task {
            var first = first
            var token: String? = first
            var whole = false
            /// The whole chat instead of YouTube's choice of it, from the first answer on.
            func all(_ c: Chat) -> Bool {
                guard !whole else { return false }
                whole = true
                if let a = c.all {
                    first = a
                    token = a
                    return true
                }
                return false
            }
            if !replay {
                // What was heard of this stream before, by this window or another, stands there at once.
                let old = record.lines
                had = Set(old.map(\.id))
                chat = old.suffix(Self.shown)
                while let t = token, !Task.isCancelled {
                    guard let c = try? await ask(chat: t, at: nil), !Task.isCancelled else {
                        try? await Task.sleep(for: .seconds(3))
                        continue
                    }
                    heard = true
                    hear(c)
                    if let w = c.write {
                        pen = w
                        most = c.most
                    }
                    if c.write != nil || c.shut != nil { shut = c.shut }
                    if all(c) { continue }
                    token = c.next
                    try? await Task.sleep(for: .seconds(c.wait))
                }
                pen = nil
                return
            }
            // A past stream: what was said is shown as the video comes to it, and read anew after a jump. Between
            // YouTube's lines stand those only ours has.
            var stock: [Line] = []
            var seen = place.seconds
            var until = -1.0
            var begun: Double?
            var from = 0.0
            var ours = record.lines.filter { $0.sent != nil }
            while !Task.isCancelled {
                let now = place.seconds
                if until < 0 || now < seen - 3 || now > max(until, seen) + 30 {
                    stock = []
                    chat = []
                    had = []
                    token = first
                    until = now
                    from = .infinity
                }
                seen = now
                if until < now + 15, let t = token {
                    if let c = try? await ask(chat: t, at: now), !Task.isCancelled {
                        heard = true
                        if all(c) { continue }
                        let new = c.lines.filter { had.insert($0.id).inserted }
                        stock += new
                        until = max(until + 1, stock.last?.at ?? until)
                        token = c.next == t ? nil : c.next
                        if begun == nil {
                            begun = c.lines.lazy.compactMap { l in l.sent.flatMap { s in l.at.map { s - $0 } } }.first
                            if let begun { for i in ours.indices { ours[i].at = ours[i].sent.map { $0 - begun } } }
                        }
                        if let f = new.first?.at { from = min(from, f) }
                        // Ours of the stretch YouTube has now told of whole.
                        let end = token == nil ? .infinity : until
                        let lost =
                            begun == nil
                            ? []
                            : ours.filter { l in
                                l.at.map { $0 >= from && $0 < end } == true && had.insert(l.id).inserted
                            }
                        if !lost.isEmpty { stock = (stock + lost).sorted { ($0.at ?? 0) < ($1.at ?? 0) } }
                    } else {
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                let due = stock.prefix { ($0.at ?? 0) <= now }
                if !due.isEmpty {
                    chat = (chat + due).suffix(Self.shown)
                    stock.removeFirst(due.count)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}
