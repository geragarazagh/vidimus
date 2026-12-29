import SwiftUI

extension Library {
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
            settings.set(w.id, forKey: "active")
            store.strange()
        }
        // Another account acts since: whether it follows the channel is not known yet.
        if !first, case .channel = t.screen, acting != nil, feed(t.screen).read == .distantPast { load(t.screen) }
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
    func greet(_ s: Screen) {
        if case .search(let q) = s { query = q } else { query = "" }
        here = false
        switch s {
        case .list(let p, _), .part(let p, _):
            if p != active {
                active = p
                settings.set(p.id, forKey: "active")
                store.strange()
            }
        default: break
        }
    }
    func unask() { greet(screen) }
    /// What the search fields are named by; what a new tab begins with; what stands in a tab's own field.
    var fresh: Screen { Self.fresh(acting) }
    /// Home, where YouTube has one for the account and it is not taken out of the sidebar; else an empty sheet, as
    /// YouTube's own Home is without a history.
    static func fresh(_ p: Person?) -> Screen {
        p.flatMap {
            Store.shared.signed.contains($0) && Store.shared.has[$0]?.home == true
                && !Store.shared.hidden.contains(Key.key($0, .home)) ? .part($0, .home) : nil
        } ?? .blank
    }
    func typed(_ s: Screen) -> String { if case .search(let q) = s { q } else { address(s) ?? "" } }
    func watch(_ v: Video, in t: Leaf) {
        // A tab behind goes on with the account it has.
        let who = t === leaf ? acting : t.own.watching.map(\.who) ?? acting
        t.own.watching?.stop()
        t.own.watching = Watching(v, who: who, t.own.player)
        // Asked of the window the tab is in by then: it may be drawn to another one.
        t.own.player.remembers = { [weak t] in
            t.flatMap(Library.of)?.acting.map { Store.shared.has[$0]?.records == true } ?? false
        }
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
            if let t { Library.of(t)?.onwards(t, d, play: t.own.player.wants) }
        }
        t.own.player.nears = { [weak t] d in
            t.flatMap { t in Library.of(t)?.next(t, d) } != nil
        }
        t.own.player.restored = { [weak t] in t?.own.watching?.again() }
        t.own.player.after = { [weak t] in
            if let t, Choice.onwards { Library.of(t)?.onwards(t, 1, play: true) }
        }
        t.own.player.home = { [weak t] in
            if let t, let l = Library.of(t) {
                l.select(t)
                Desk.shared.frame(l)?.window.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
        }
        // What YouTube's own page plays goes into the history of the account it plays under.
        t.own.player.under = { [weak t] in t.flatMap(Library.of)?.opens ?? [] }
    }
    /// Under whom a video may be shown by YouTube's own page: whoever acts, if that account's history is on, for it is
    /// then theirs; otherwise those whose history is off, the first first.
    var lenders: [Person] {
        // Only one of whom it is known: an account just signed in has not been asked yet.
        // Not a channel besides an account's own: the page would open under the account's own, and into its history.
        let quiet = Person.all.filter { signed.contains($0) && store.has[$0]?.records == false && $0.page.isEmpty }
        guard let a = acting, !quiet.contains(a), a.page.isEmpty else { return quiet }
        return [a] + quiet
    }
    /// With nothing but channels besides the accounts' own, one of them is still better than no picture.
    var opens: [Person] {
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
        case .list, .part(_, .history), .part(_, .notifications), .part(_, .playlists): load(s)
        default: if feed(s).read < .now - 300 { load(s) }
        }
    }
    func reel(_ s: Screen) {
        let f = feed(s)
        f.items = []
        f.next = nil
        load(s)
        Task {
            while f.loading { try? await Task.sleep(for: .milliseconds(50)) }
            if screen == s, let v = f.videos.first { nav.put(.watch(v, from: s)) }
        }
    }

    // MARK: the list a video was opened from

    /// The list beside the open video.
    var queue: Screen? { if case .watch(_, let q) = screen { q } else { nil } }
    /// Whose next and previous a video opened here will have: a list's. A channel and a search are no lists, and
    /// nothing is suggested from them.
    var source: Screen? {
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
    func neighbour(_ d: Int) -> Video? { next(leaf, d) }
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
    func next(_ t: Leaf, _ d: Int) -> Video? {
        guard case .watch(let v, let q?) = t.screen, case let all = videos(q) else { return nil }
        let i = all.firstIndex { $0.id == v.id }.map { $0 + d } ?? (d > 0 ? t.own.spot : t.own.spot - 1)
        return all.indices.contains(i) ? all[i] : nil
    }
    func onwards(_ t: Leaf, _ d: Int, play: Bool) {
        guard let n = next(t, d), case .watch(_, let q?) = t.screen else { return }
        if t === leaf {
            nav.put(.watch(n, from: q), afresh: true)
        } else {
            nav.put(.watch(n, from: q), behind: t)
            watch(n, in: t)
        }
        if play { t.own.player.play() }
    }
    func settle(_ leaf: Leaf) {
        guard case .watch(let v, let q?) = leaf.screen else { return }
        if q != .downloads, feed(q).read == .distantPast { if !feed(q).loading { load(q) } }
        let all = videos(q)
        if let i = all.firstIndex(where: { $0.id == v.id }) { leaf.own.spot = i }
        if leaf.own.spot > all.count - 10 { more(q) }
    }
}
