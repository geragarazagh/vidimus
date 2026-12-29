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

/// What a tab keeps besides its way: its own video. Opened aside it asks for nothing until it is looked at.
@MainActor @Observable final class Own {
    var watching: Watching?
    var spot = 0  // where in its list the open video stands, or stood until it was taken out
    let player = Player()
    var at: Double?  // where the video about to be shown is to stand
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
    var was: Kept?
}

/// One window: its tabs, what is marked in it, whose account it works with. What all of them share is the store's.
@MainActor @Observable final class Library {
    /// The window of the launch. The others are made by Desk (player-kit).
    static let first = {
        let who = known(settings.string(forKey: "active")) ?? Person.all.first
        return Library(Nav(fresh(who)), who)
    }()
    static func known(_ id: String?) -> Person? { Person.all.first { $0.id == id } }
    var store: Store { .shared }
    let nav: Nav
    var player: Player { leaf.own.player }
    var watching: Watching? {
        get { leaf.own.watching }
        set { leaf.own.watching = newValue }
    }
    /// Whose list was opened last: likes, Watch Later and comments are theirs.
    var active: Person?
    /// Who acts here, if signed in.
    var acting: Person? { active.flatMap { signed.contains($0) ? $0 : nil } }
    var signed: Set<Person> { store.signed }
    var people: [Person.Card] { store.people }
    func askOut(_ p: Person) { doomed = .account(p) }
    var saving: (done: Int, of: Int)? { Notes.shared.saving }
    var ticked: Bool { Notes.shared.ticked }
    func making(_ id: String) -> Bool { Notes.shared.making(id) }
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
    // How Shift and the arrows mark (marking.swift)
    @ObservationIgnored var lastPick: String?
    @ObservationIgnored var stretch: Set<String> = []  // what the last Shift has taken
    @ObservationIgnored var reach: String?  // the far end of what they have marked
    @ObservationIgnored var across = 1  // how many stand beside one another; the page says
    @ObservationIgnored var visible: Set<String> = []  // which are seen whole
    var reached = Reach(id: "", turn: 0)
    @ObservationIgnored var tops: [Screen: CGFloat] = [:]  // how far each list was scrolled
    var side = false  // the comments over the picture on the whole screen
    var query = ""
    var askSearch = 0
    var whole = false  // the video on the whole screen
    // the playlist whose name is being typed in the sidebar, as a row's key; one not made yet: NewDeck
    var naming: String?
    var wanted = 0  // the sidebar has been asked for
    /// A picture being looked at whole.
    var looking: Looking?
    @ObservationIgnored var handed: Set<Leaf.ID> = []  // tabs that have not heard yet that another account acts
    @ObservationIgnored var bringing: [Video] = []  // the videos that wait for the name of their new playlist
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
            settings.set(active?.id, forKey: "active")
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
            if let c = v.said { watching?.lead(to: c) }
            return
        }
        leaf.own.at = at
        nav.go(s)
    }
    /// A link from outside or in a text always comes in a tab of its own and never takes the place of what is open:
    /// in front, or behind while a video plays.
    @ObservationIgnored var apart = false
    @ObservationIgnored var behind = false
    func land(_ s: Screen, at: Double? = nil) {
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

    // MARK: the whole screen, the keys

    var isWhole: Bool { whole }
    var canWhole: Bool { player.video != nil }
    func toggleWhole() { whole.toggle() }
    func leaveWhole() { whole = false }
    func endWhole() { whole = false }
    func playOrPause() { player.toggle() }
    var canPickAll: Bool { watching == nil && listed.contains { $0.video != nil } }

    func load(_ s: Screen) { store.load(s, by: acting) }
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
    func anew(_ f: Feed) {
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
        // itself is the video (its key is the video's, and two rows of one name may not be) and the others are files.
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
}
