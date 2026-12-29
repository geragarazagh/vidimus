import SwiftUI

/// What cannot be undone, asked about first.
enum Doom: Hashable, Identifiable {
    case deck(Deck, Person)
    case account(Person)
    case past(Person)
    case rows([Video], Person)  // several videos out of the history
    var id: Self { self }
}

extension Library {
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
    func hand(to p: Person) {
        active = p
        handed = Set(leaves.filter { $0 !== leaf && $0.own.watching != nil }.map(\.id))
        settings.set(p.id, forKey: "active")
        if let w = watching {
            w.change(acting)
            if player.bySite { player.again() }
        }
        store.strange()
        if case .channel = screen { load(screen) }
    }
    /// Who acts now; nobody signed in: the window is offered.
    func hand() -> Person? {
        if let acting { return acting }
        signIn(active)
        return nil
    }
    func failed(_ e: Error) {
        if case .signedOut(let p)? = e as? Fault {
            store.lost(p)
        } else if !(e is CancellationError) {
            notice = e.localizedDescription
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
        case .rows(let l, let p):
            let s = Screen.part(p, .history)
            for v in l { store.send(away: v, .past, in: s, p) }
            picked.subtract(l.map(\.id))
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
    /// A notification pressed: YouTube is told it was read, and what it is about opens; what this app has no page for
    /// opens in the browser.
    func read(_ n: News, aside: Bool = false) {
        if case .part(let p, .notifications) = screen { store.read(n, p) }
        if let u = n.url, !(aside ? arrive(u, behind: true) : open(u)) { NSWorkspace.shared.open(u) }
    }
    /// What a video can be taken out of here: Watch Later, Liked, the downloads; one press of Undo brings all of them
    /// back. YouTube has no way back into the history, so there several are asked about.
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
            if l.count > 1 {
                doomed = .rows(l, p)
                return  // the marks stay until it is answered
            }
            store.send(away: l[0], .past, in: screen, p)
        } else {
            for v in l where Shelf.shared.file(v.id) != nil { Shelf.shared.remove(v.id, undo) }
        }
        picked.subtract(l.map(\.id))
    }
    var canRemovePicked: Bool { canRemove(marked) }
    func removePicked() { remove(marked) }
}
