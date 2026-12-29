import SwiftUI
import VideoToolbox

// `vidimus-cli COMMAND` from a terminal talks to the running app; with no words the app opens. (Finder and Xcode add
// words of their own that start with a dash.)
let words = Array(CommandLine.arguments.dropFirst())
if let w = words.first, !w.hasPrefix("-NS"), !w.hasPrefix("-Apple"), !w.hasPrefix("-psn") { Control.ask(words) }
// By its link and with no words, from a terminal: the commands, not a second copy of the app at work on the same files.
if words.isEmpty, isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 { Control.ask(["help"]) }
// VP9, YouTube's better picture, is decoded by the chip, but macOS gives it only to who asks.
VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)

// The lists, the downloads and the sign-ins are written by one copy at a time.
if !Control.listen() { Port.leaveToTheOther() }

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

struct Root: View {
    @Here private var lib
    var body: some View {
        @Bindable var lib = lib
        Main().tint(red)
            .alert(
                lib.dead.map { "YouTube does not see \($0.name)’s account." } ?? "",
                isPresented: .init(get: { lib.dead != nil }, set: { if !$0 { lib.dead = nil } }), presenting: lib.dead
            ) { p in
                Button("Sign In") { lib.signIn(p) }.keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            }
            .alert(
                lib.doomed.map(Self.ask) ?? "",
                isPresented: .init(get: { lib.doomed != nil }, set: { if !$0 { lib.doomed = nil } }),
                presenting: lib.doomed
            ) { d in
                Button(Self.act(d), role: .destructive) { lib.doom(d) }
                Button("Cancel", role: .cancel) {}
            }
            .alert(
                lib.notice ?? "",
                isPresented: .init(get: { lib.notice != nil && lib.dead == nil }, set: { if !$0 { lib.notice = nil } })
            ) { Button("OK") {} }
    }
    private static func ask(_ d: Doom) -> String {
        switch d {
        case .deck(let d, _): "Delete the playlist “\(d.name)”?"
        case .account(let p): "Sign out of \(p.name)’s account?"
        case .past(let p): "Clear \(p.name)’s whole watch history?"
        case .rows(let l, _): "Remove \(l.count) videos from the watch history?"
        }
    }
    private static func act(_ d: Doom) -> String {
        switch d {
        case .deck: "Delete"
        case .account: "Sign Out"
        case .past: "Clear"
        case .rows: "Remove"
        }
    }
}

@MainActor final class Delegate: Shell, NSMenuDelegate {
    private var lib: Library { .front }
    private var player: Player { lib.player }
    override var name: String { "Vidimus" }

    override var several: Bool { true }
    override func root(_: Library) -> AnyView { AnyView(Root()) }
    override func library(_ n: Nav, like l: Library) -> Library { Library(n, like: l) }
    func applicationDidFinishLaunching(_: Notification) { open() }
    /// SwiftUI keeps the search field last in the toolbar whatever is asked of it, so the account stands beside the
    /// toolbar, at the window's edge.
    override func corner(_: Library) -> AnyView? {
        AnyView(Account(side: 28).padding(.trailing, 12).padding(.leading, 2).frame(maxHeight: .infinity))
    }
    private var beside: Any?
    override func began() {
        // A press beside the videos lets the marked ones go, as in Finder. Heard here, since the empty part of a scroll
        // view tells SwiftUI nothing.
        // as it is let go: by then the pointer has told what it stands on
        beside = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { e in
            guard let f = Desk.shared.frame(e.window), case let (window, lib) = (f.window, f.lib), !lib.picked.isEmpty,
                lib.nav.pointed == nil, lib.looking == nil, e.modifierFlags.intersection([.command, .shift]).isEmpty,
                window.contentLayoutRect.contains(e.locationInWindow),
                !(window.contentView?.hitTest(e.locationInWindow) is NSScroller)
            else { return e }
            lib.picked = []
            return e
        }
        Keys.shared.hear()
        lib.begin()
        Shelf.sweep()
        Shelf.shared.go()
    }
    /// The keys while a video is open: those of the settings, and YouTube's digits.
    override func key(_ code: UInt16, _ m: NSEvent.ModifierFlags, again: Bool) -> Bool {
        let bare = m.isEmpty
        let c = Int(code)
        // In a list; the sidebar's own arrows are its own.
        guard player.video != nil else {
            return (bare || m == .shift) && !(NSApp.keyWindow?.firstResponder is NSTableView)
                && lib.walk(c, m == .shift)
        }
        // In the Shorts the arrows go from one to the next, as on the site.
        if bare, lib.reeling, c == 125 || c == 126 {
            if !again { lib.step(video: c == 125 ? 1 : -1) }
            return true
        }
        if let s = Keys.shared.at(c, m) {
            if again, !s.act.repeats { return true }
            switch s.act {
            case .next: lib.step(video: 1)
            case .previous: lib.step(video: -1)
            case .full: lib.toggleWhole()
            case .chapter: lib.step(chapter: 1)
            case .unchapter: lib.step(chapter: -1)
            default: player.does(s)
            }
            return true
        }
        guard bare else { return false }
        if c == 36 || c == 76 {
            if player.gap == nil { return false }
            player.pass()
            return true
        }  // Return: over the sponsor
        if let n = Keycap.digits.firstIndex(of: Keycap.pad[c] ?? c) {
            player.tenth(n)
            return true
        }
        return c == 49 || c == 3  // Space and F given to something else, or to nothing, are not the shell's either
    }

    func application(_: NSApplication, open urls: [URL]) {
        for u in urls { if !lib.arrive(u) { lib.notice = "Vidimus cannot open this link." } }
        NSApp.activate()
    }
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        // A download goes on at the next launch; Markdown files do not.
        if lib.saving != nil {
            let a = NSAlert()
            a.messageText = "Markdown files are still being saved."
            a.addButton(withTitle: "Quit")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        guard lib.changing > 0 else { return .terminateNow }
        // A like pressed a moment ago still reaches YouTube.
        Task {
            let go = await finish(Store.shared.changes) {
                let l = Set(await Store.shared.changes.settle(within: 12))
                return l.isEmpty ? nil : l.sorted().joined(separator: "\n")
            }
            NSApp.reply(toApplicationShouldTerminate: go)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_: Notification) { Store.shared.close() }
    // What was added on a phone is seen on coming back, not oftener than once a minute.
    func applicationDidBecomeActive(_: Notification) {
        Updates.appOpened()
        Shelf.shared.look()
        for l in Library.all {
            let live =
                switch l.screen {
                case .list: true
                // Asking for them makes them seen: only where one looks.
                case .part(_, .notifications):
                    l === lib && Desk.shared.frame(l).map { $0.window.isVisible && !$0.window.isMiniaturized } == true
                default: false
                }
            if live, let f = l.shown, f.read < .now - 60, !f.loading { l.refresh() }
        }
        for p in lib.signed { Store.shared.survey(p, after: 1800) }
    }

    // MARK: menus

    override var signs: [NSMenuItem] {
        [
            item("Settings…", #selector(settings), ","), .separator(), item("Add Account…", #selector(addAccount)),
            item("Sign Out…", #selector(signOut)),
        ]
    }
    override var file: [NSMenuItem] {
        [
            item("New Playlist", #selector(newDeck), "n", [.command, .shift]), .separator(),
            item("Save as Markdown", #selector(save), "s"), .separator(), item("Download…", #selector(download), "d"),
            item("Show in Finder", #selector(find(inFinder:)), "r", [.command, .shift]),
        ]
    }
    override var view: [NSMenuItem] {
        let i = NSMenuItem(title: "Show in Sidebar", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        m.delegate = self
        i.submenu = m
        return [
            i, item("Recommendations", #selector(recommendations)), .separator(),
            item("Open Video Full Screen", #selector(whole)), item("Enter Picture in Picture", #selector(shrink)),
        ]
    }
    /// What an account has, with a tick at what stands in the sidebar.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        if m.title == "Quality" {
            // A downloaded file has one height, and nothing is to be chosen.
            if let h = player.filed {
                let i = item(h > 0 ? "\(h)p" : "Auto", nil)
                i.state = .on
                i.isEnabled = false
                m.addItem(i)
                return
            }
            for h in [0] + player.heights {
                let i = item(
                    h == 0 ? "Auto" + (shownHeight == 0 && player.height > 0 ? " (\(player.height)p)" : "") : "\(h)p",
                    #selector(quality(_:)))
                i.representedObject = h
                i.state = h == shownHeight ? .on : .off
                m.addItem(i)
                if h == 0 { m.addItem(.separator()) }
            }
            return
        }
        let all = Store.shared.people
        for c in all {
            let p = Person(c.id)
            if all.count > 1 {
                if m.numberOfItems > 0 { m.addItem(.separator()) }
                m.addItem(.sectionHeader(title: c.name))
            }
            let decks =
                Store.shared.has[p]?.decks.filter { Store.shared.hidden.contains(Key.key(p, $0)) }.map {
                    (Key.key(p, $0), $0.name)
                } ?? []
            for (k, n) in Spot.all(p).map({ ($0.id, $0.name) }) + decks {
                let i = item(n, #selector(showHide(_:)))
                i.representedObject = k
                i.state = Store.shared.hidden.contains(k) ? .off : .on
                m.addItem(i)
            }
        }
    }
    override var controls: [NSMenuItem] {
        [
            item("Play", #selector(playPause), " ", []), item("Next", #selector(next), "\u{F703}"),
            item("Previous", #selector(previous), "\u{F702}"), .separator(),
            item("Next Chapter", #selector(nextChapter), "\u{F703}", [.command, .shift]),
            item("Previous Chapter", #selector(previousChapter), "\u{F702}", [.command, .shift]), .separator(),
            item("Faster", #selector(faster)), item("Slower", #selector(slower)), qualities, .separator(),
            item("Repeat Video", #selector(loop)), item("Play Next Automatically", #selector(onwards)), .separator(),
            item("Subtitles", #selector(subtitles)), item("Mute", #selector(mute)),
        ]
    }
    private var qualities: NSMenuItem {
        let i = NSMenuItem(title: "Quality", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        m.delegate = self
        i.submenu = m
        return i
    }
    /// What is chosen, as this video has it: the nearest height under it.
    private var shownHeight: Int {
        player.most == 0 ? 0 : player.heights.first { $0 <= player.most } ?? player.heights.last ?? 0
    }
    /// What the File menu is about: the open video, or the marked ones.
    private var meant: [Video] { lib.watching.map { [$0.video] } ?? lib.marked }
    override func allows(_ i: NSMenuItem) -> Bool? {
        switch i.action {
        case #selector(playPause):
            i.keyEquivalent = Keys.shared.at(49, [])?.act == .play ? " " : ""
            i.title = player.playing && !player.ended ? "Pause" : "Play"
            return !typing && player.video != nil
        case #selector(next): return !typing && lib.neighbour(1) != nil  // in a field ⌘ and an arrow go along the text
        case #selector(previous): return !typing && lib.neighbour(-1) != nil
        case #selector(nextChapter): return !typing && lib.chapter(1) != nil
        case #selector(previousChapter): return !typing && lib.chapter(-1) != nil
        case #selector(subtitles):
            i.state = player.subtitles ? .on : .off
            return player.video != nil && player.hasSubtitles
        case #selector(mute):
            i.state = player.muted ? .on : .off
            return player.video != nil
        case #selector(quality(_:)): return player.video != nil
        case #selector(loop):
            i.state = player.loops ? .on : .off
            return player.video != nil && !player.live
        case #selector(onwards):
            i.state = Choice.onwards ? .on : .off
            return true
        case #selector(shrink):
            i.title = player.small ? "Exit Picture in Picture" : "Enter Picture in Picture"
            return player.shrinks
        case #selector(faster), #selector(slower): return player.video != nil
        case #selector(signOut):
            i.title = lib.active.map { "Sign Out: \($0.name)…" } ?? "Sign Out…"
            return lib.active != nil
        case #selector(newDeck):
            i.title =
                meant.isEmpty
                ? "New Playlist" : "New Playlist with \(meant.count == 1 ? "Video" : "\(meant.count) Videos")"
            return lib.acting != nil && !lib.whole
        case #selector(recommendations):
            i.state = Store.shared.recommends(lib.acting) ? .on : .off
            return true
        case #selector(whole): return player.video != nil && !lib.whole
        case #selector(save): return !meant.isEmpty
        case #selector(download): return meant.contains { !$0.live }
        case #selector(find(inFinder:)): return meant.contains { Shelf.shared.file($0.id) != nil }
        default: return nil
        }
    }
    @objc func settings() { Settings.show() }
    @objc func addAccount() { lib.signIn(nil) }
    @objc func signOut() { if let p = lib.active { lib.doomed = .account(p) } }
    @objc func newDeck() { lib.newDeck(with: meant) }
    @objc func recommendations() {
        Store.shared.beside = !Store.shared.recommends(lib.acting)
        Library.all.forEach { $0.watching?.recommend() }
    }
    @objc func showHide(_ i: NSMenuItem) {
        if let k = i.representedObject as? String {
            withAnimation(Motion.move) { if Store.shared.hidden.remove(k) == nil { Store.shared.hidden.insert(k) } }
        }
    }
    @objc func quality(_ i: NSMenuItem) { if let h = i.representedObject as? Int { player.limit(h) } }
    @objc func loop() { player.loops.toggle() }
    @objc func onwards() { Choice.onwards.toggle() }
    @objc func shrink() { player.shrink() }
    @objc func faster() { player.faster(0.25) }
    @objc func slower() { player.faster(-0.25) }
    @objc func playPause() { player.toggle() }
    @objc func next() { lib.step(video: 1) }
    @objc func previous() { lib.step(video: -1) }
    @objc func nextChapter() { lib.step(chapter: 1) }
    @objc func previousChapter() { lib.step(chapter: -1) }
    @objc func subtitles() { player.subtitles.toggle() }
    @objc func mute() { player.hush() }
    @objc func whole() { lib.whole = true }
    @objc func save() { lib.markdown(meant) }
    @objc func download() {
        let l = meant.filter { !$0.live }
        if !l.isEmpty { DownloadWindow.show(Ordering(l), lib) }
    }
    @objc func find(inFinder _: Any?) {
        let u = meant.compactMap { Shelf.shared.file($0.id) }
        if !u.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(u) }
    }
}
