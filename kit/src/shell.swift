import SwiftUI
import WebKit

/// The keys, the mouse and the menus of both apps; the windows themselves are windows.swift. An app adds its own to it
/// and changes nothing of it.
@MainActor class Shell: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var lib: Library { .front }
    var window: NSWindow! { Desk.shared.frame(.front)?.window }
    private var watches: [Any] = [], held: Nav.Pointed?

    // MARK: what an app says of itself

    var name: String { "" }
    /// The least size, and the share of the screen it takes the first time.
    var least: NSSize { NSSize(width: 900, height: 560) }
    var share: (CGFloat, CGFloat) { (0.7, 0.8) }
    /// On the whole screen the window lies hidden under another view: no key may reach it there (Backspace once took a
    /// song out of a playlist).
    var veiled: Bool { false }
    /// A key of the app's own, where no text is typed. True: it was taken.
    func key(_ code: UInt16, _ m: NSEvent.ModifierFlags, again: Bool) -> Bool { false }
    func began() {}
    var signs: [NSMenuItem] { [] }
    var file: [NSMenuItem] { [] }
    var view: [NSMenuItem] { [] }
    var controls: [NSMenuItem] { [] }
    var windows: [NSMenuItem] { [] }
    /// nil: not a line of the app's own.
    func allows(_ i: NSMenuItem) -> Bool? { nil }

    /// Whether it may have more windows than one.
    var several: Bool { false }
    var clear: Bool { false }
    /// What stands in a window; what stands beside its toolbar, at the very edge.
    func root(_ lib: Library) -> AnyView { AnyView(EmptyView()) }
    func corner(_ lib: Library) -> AnyView? { nil }
    /// The only window is being closed: the app ends with it, unless it says otherwise.
    func lastClosed(_ w: NSWindow) { NSApp.terminate(nil) }
    /// What a new window keeps of the one it came from.
    func library(_ n: Nav, like l: Library) -> Library { l }

    func open() {
        NSWindow.allowsAutomaticWindowTabbing = false
        Desk.shared.shell = self
        NSApp.mainMenu = menu()
        Desk.shared.open(.first, as: nil)
        NSApp.activate()
        began()
        if AppFolder.test == nil { _ = Updates.shared }  // a check never asks for updates
        for f in Desk.shared.frames where f.lib.nav.wake() { f.lib.selected(f.lib.leaf, first: true) }
        func watch(_ m: NSEvent.EventTypeMask, _ f: @escaping (NSEvent) -> NSEvent?) {
            if let w = NSEvent.addLocalMonitorForEvents(matching: m, handler: f) { watches.append(w) }
        }
        watch(.keyDown) { [weak self] e in self?.pressed(e) == true ? nil : e }
        watch(.scrollWheel) { e in
            guard let f = Desk.shared.frame(e.window), !f.lib.isWhole, f.lib.looking == nil else { return e }
            return f.lib.nav.swiped(e, in: f.window) ? nil : e
        }
        // The middle button, or ⌘ with the left one, pressed and let go over the same thing: a screen opens in a tab
        // behind.
        watch([.otherMouseDown, .otherMouseUp, .leftMouseDown, .leftMouseUp]) { [weak self] e in
            guard let self, let lib = Desk.shared.frame(e.window)?.lib, lib.looking == nil, !lib.isWhole else {
                return e
            }
            let left = e.type == .leftMouseDown || e.type == .leftMouseUp
            let down = e.type == .leftMouseDown || e.type == .otherMouseDown
            guard left || e.buttonNumber == 2 else { return e }
            if down {
                held = nil
                if left {
                    guard e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                        case .screen? = lib.nav.pointed
                    else { return e }
                }
                held = lib.nav.pointed
                return nil
            }
            if left, held == nil { return e }
            if let h = held, h == lib.nav.pointed { lib.nav.middle(h) }
            held = nil
            return nil
        }
        // A press anywhere else takes the keyboard out of a text field, as on a page in Safari; the keys of the app are
        // heard again.
        // A chosen piece of text is let go the same way.
        watch([.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
            guard let f = Desk.shared.frame(e.window) else { return e }
            let window = f.window
            // The tab's own field goes by the press itself, whoever has the keyboard by now; the cross beside it and
            // the rim are still the tab.
            if f.lib.nav.typing != nil, let o = TabField.open, o.window === window,
                !o.convert(o.bounds, to: nil).insetBy(dx: -30, dy: -8).contains(e.locationInWindow)
            {
                f.lib.nav.typing = nil
                window.makeFirstResponder(nil)
                return e
            }
            guard let t = window.firstResponder as? NSTextView else { return e }
            let field: NSView = t.isEditable ? t.delegate as? NSView ?? t : t
            if !field.convert(field.bounds, to: nil).insetBy(dx: -6, dy: -6).contains(e.locationInWindow) {
                if !t.isEditable { t.setSelectedRange(NSRange(location: 0, length: 0)) }
                window.makeFirstResponder(nil)
            }
            return e
        }
    }

    // MARK: keys

    /// In a text field every key stays what it is; the letters go by their place, whatever the alphabet.
    private func pressed(_ e: NSEvent) -> Bool {
        guard let f = Desk.shared.frame(e.window), case let (window, lib) = (f.window, f.lib),
            window.attachedSheet == nil
        else { return false }
        let m = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let esc = e.keyCode == 53 && m.isEmpty
        // By their place, in any alphabet, and while a text is typed: ⌘ with = (or +), − and 0, on the number pad too.
        if m.subtracting(.shift) == .command {
            switch e.keyCode {
            case 24, 69:
                bigger()
                return true
            case 27, 78:
                smaller()
                return true
            case 29, 82:
                actual()
                return true
            default: break
            }
        }
        // ⌘1…⌘8 the tabs by their place, ⌘9 the last one, as in Safari.
        if m == .command, !lib.isWhole, lib.looking == nil, lib.leaves.count > 1,
            let n = [18, 19, 20, 21, 23, 22, 26, 28, 25].firstIndex(of: Int(e.keyCode))
        {
            if n == 8 {
                lib.select(lib.leaves[lib.leaves.count - 1])
            } else if n < lib.leaves.count {
                lib.select(lib.leaves[n])
            }
            return true
        }
        if let t = window.firstResponder as? NSTextView, t.isEditable {
            guard esc, lib.naming == nil else { return false }  // a name being typed hears Esc itself
            if t.delegate is NSSearchField { lib.unask() }  // the words not asked for are taken back
            window.makeFirstResponder(nil)
            return true
        }
        if esc {
            if lib.looking != nil {
                lib.looking = nil
            } else if lib.isWhole {
                lib.leaveWhole()
            } else if !lib.picked.isEmpty {
                lib.picked = []
            } else {
                return false
            }
            return true
        }
        let deaf = lib.looking != nil || (veiled && lib.isWhole)
        if deaf, m.contains(.command) { return false }
        if lib.looking == nil {
            // The app's own first: in Vidimus Space and F too can be given to something else.
            if key(e.keyCode, m, again: e.isARepeat) { return true }
            if m.isEmpty, e.keyCode == 49 {
                if !e.isARepeat { lib.playOrPause() }
                return true
            }
            if m.isEmpty, e.keyCode == 3, lib.isWhole || lib.canWhole {
                if !e.isARepeat { lib.toggleWhole() }
                return true
            }  // F
        }
        return deaf
    }

    /// Before the app closes: what was changed here still reaches the site, or it is told what has not. `settle`: waits,
    /// and gives that in words. false: the app is to stay open.
    func finish(_ changes: Changes, _ settle: () async -> String?) async -> Bool {
        while let l = await settle() {
            let waits = changes.count > 0
            let a = NSAlert()
            a.messageText = "Not everything has reached \(AppFolder.site)."
            a.informativeText = l
            if waits { a.addButton(withTitle: "Wait") }
            a.addButton(withTitle: "Quit")
            a.addButton(withTitle: "Cancel")
            NSApp.activate()
            // A Mac being shut down is not held up for ever.
            let late = Timer(timeInterval: 60, repeats: false) { _ in MainActor.assumeIsolated { NSApp.abortModal() } }
            RunLoop.main.add(late, forMode: .modalPanel)
            let r = await a.asked()
            late.invalidate()
            if r == .abort { return true }
            switch r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + (waits ? 0 : 1) {
            case 0: continue
            case 1: return true
            default: return false
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

    // MARK: menus

    /// Without `at` the line goes to whoever has the keyboard, as Copy does.
    func item(_ t: String, _ a: Selector?, _ k: String = "", _ m: NSEvent.ModifierFlags = .command, any: Bool = false)
        -> NSMenuItem
    {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
        i.keyEquivalentModifierMask = m
        if !any { i.target = self }
        return i
    }
    private func menu() -> NSMenu {
        let bar = NSMenu()
        let line = NSMenuItem.separator
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let i = NSMenuItem()
            i.submenu = m
            bar.addItem(i)
        }
        add(
            name,
            [item("About \(name)", #selector(about)), item("Check for Updates…", #selector(updates)), line()] + signs
                + [
                    line(),
                    item("Hide \(name)", #selector(NSApplication.hide(_:)), "h", any: true),
                    item(
                        "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option],
                        any: true), item("Show All", #selector(NSApplication.unhideAllApplications(_:)), any: true),
                    line(),
                    item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q", any: true),
                ])
        add(
            "File",
            (several ? [item("New Window", #selector(newWindow), "n")] : []) + [
                item("New Tab", #selector(newTab), "t"),
                item("Reopen Last Closed Tab", #selector(reopenTab), "t", [.command, .shift]), line(),
            ] + file + [
                line(), item("Close Tab", #selector(closeTab), "w"),
                item("Close Other Tabs", #selector(closeOthers), "w", [.command, .option]),
                item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift], any: true),
            ])
        add(
            "Edit",
            [
                item("Undo", Selector(("undo:")), "z", any: true),
                item("Redo", Selector(("redo:")), "z", [.command, .shift], any: true), line(),
                item("Cut", #selector(NSText.cut(_:)), "x", any: true),
                item("Copy", #selector(NSText.copy(_:)), "c", any: true),
                item("Paste", #selector(NSText.paste(_:)), "v", any: true),
                item("Delete", #selector(NSText.delete(_:)), "\u{8}", [], any: true),
                item("Select All", #selector(NSText.selectAll(_:)), "a", any: true), line(),
                item("Find", #selector(find), "f"),
            ])
        add(
            "View",
            [
                item("Back", #selector(back), "["), item("Forward", #selector(forward), "]"),
                item("Refresh", #selector(refresh), "r"), line(),
            ] + view + [
                line(), item("Actual Size", #selector(actual), "0"), item("Zoom In", #selector(bigger), "+"),
                item("Zoom Out", #selector(smaller), "-"), line(),
                item(
                    "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], any: true),
            ])
        add("Controls", controls)
        add(
            "Window",
            [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", any: true),
                item("Zoom", #selector(NSWindow.performZoom(_:)), any: true),
            ] + windows + [
                line(),
                item("Show Previous Tab", #selector(previousTab), "\t", [.control, .shift]),
                item("Show Next Tab", #selector(nextTab), "\t", .control),
            ]
                + (several
                    ? [item("Move Tab to New Window", #selector(tabOut)), item("Merge All Windows", #selector(merge))]
                    : []))
        NSApp.windowsMenu = bar.items.last?.submenu
        return bar
    }
    /// Or it is typed elsewhere: into Google's page, a file panel. The small player and the window of a download take
    /// the keyboard and type nothing.
    var typing: Bool {
        if let k = NSApp.keyWindow, Desk.shared.frame(k) == nil {
            return (k.firstResponder as? NSText)?.isEditable == true || k.contentView is WKWebView || k is NSSavePanel
        }
        return (window?.firstResponder as? NSText)?.isEditable == true
    }
    @objc func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if let a = allows(i) { return a }
        return switch i.action {
        case #selector(back): !lib.back.isEmpty && !lib.isWhole
        case #selector(forward): !lib.leaf.ahead.isEmpty && !lib.isWhole
        case #selector(previousTab), #selector(nextTab), #selector(closeOthers): lib.leaves.count > 1 && !lib.isWhole
        case #selector(newTab), #selector(newWindow): !lib.isWhole && lib.looking == nil
        case #selector(reopenTab): reopens(i) && !lib.isWhole && lib.looking == nil
        case #selector(tabOut): lib.leaves.count > 1 && !lib.isWhole
        case #selector(merge): Desk.shared.frames.count > 1 && !lib.isWhole
        case #selector(find): !lib.isWhole && lib.looking == nil
        case #selector(actual): Scale.shared.k != 1
        case #selector(bigger): Scale.shared.more != nil
        case #selector(smaller): Scale.shared.less != nil
        case #selector(delete(_:)): lib.canRemovePicked
        case #selector(selectAll(_:)): lib.canPickAll
        default: true
        }
    }
    private func reopens(_ i: NSMenuItem) -> Bool {
        i.title = "Reopen Last Closed \(Nav.last ?? "Tab")"
        return Nav.last != nil
    }
    /// The credits in the system's own colour of text: a page of HTML brings its black along, unseen on the dark panel.
    @objc func updates() { Updates.shared.check() }
    @objc func about() {
        let t =
            Bundle.main.url(forResource: "Credits", withExtension: "html").flatMap { try? Data(contentsOf: $0) }.flatMap
        { NSMutableAttributedString(html: $0, documentAttributes: nil) } ?? NSMutableAttributedString()
        t.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: t.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: t])
    }
    /// An empty sheet goes with the window.
    /// On the whole screen ⌘W leaves the whole screen: it went on to the window, and with the only window the app quit
    /// (2026-12-28).
    @objc func closeTab() {
        if window.isKeyWindow, lib.isWhole {
            lib.leaveWhole()
        } else if !window.isKeyWindow {
            NSApp.keyWindow?.performClose(nil)
        } else if lib.nav.canShut(lib.leaf) {
            lib.shut(lib.leaf)
        } else {
            window.performClose(nil)
        }
    }
    @objc func closeOthers() { lib.nav.shut(besides: lib.leaf) }
    @objc func newTab() { lib.nav.new() }
    @objc func newWindow() { Desk.shared.open(Nav(lib.fresh), like: lib).lib.askSearch += 1 }
    @objc func tabOut() { Desk.shared.out(lib.leaf, of: lib) }
    @objc func merge() { Desk.shared.merge(into: lib) }
    @objc func reopenTab() { lib.nav.reopen() }
    @objc func previousTab() { lib.nav.step(-1) }
    @objc func nextTab() { lib.nav.step(1) }
    @objc func back() { lib.goBack() }
    @objc func forward() { lib.goForward() }
    @objc func find() { lib.askSearch += 1 }
    @objc func actual() { Scale.shared.set(1) }
    @objc func bigger() { Scale.shared.set(Scale.shared.more) }
    @objc func smaller() { Scale.shared.set(Scale.shared.less) }
    @objc func refresh() { lib.refresh(asked: true) }
    /// These come here when nothing with the keyboard has taken them: they are then about the list on the screen.
    @objc func delete(_: Any?) { lib.removePicked() }
    @objc func selectAll(_: Any?) { lib.pickAll() }
}
