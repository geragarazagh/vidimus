import ScreenCaptureKit
import SwiftUI

/// All windows of the app: which is in front, a new one, a tab going from one to another.
@MainActor @Observable final class Desk {
    static let shared = Desk()
    var front: Library?
    fileprivate(set) var frames: [Frame] = []
    @ObservationIgnored weak var shell: Shell!
    var several: Bool { shell?.several == true }
    func frame(_ w: NSWindow?) -> Frame? { w == nil ? nil : frames.first { $0.window === w } }
    func frame(_ l: Library) -> Frame? { frames.first { $0.lib === l } }

    @discardableResult func open(_ l: Library, as place: NSRect?, shown: Bool = true) -> Frame {
        let f = Frame(l, shell, place)
        frames.append(f)
        if front == nil || shown { front = l }
        if shown { f.show() }
        return f
    }
    /// Beside the one it came from: of its size, a step lower, or right over it where there is no room.
    @discardableResult func open(_ n: Nav, like l: Library) -> Frame {
        let lib = shell.library(n, like: l)
        let was = frame(l)?.window
        let f = open(
            lib,
            as: was.flatMap {
                $0.styleMask.contains(.fullScreen) ? nil : Self.fit($0.frame.offsetBy(dx: 28, dy: -28), on: $0.screen)
            })
        lib.selected(n.leaf, first: n.wake())
        return f
    }
    static func fit(_ r: NSRect, on s: NSScreen?) -> NSRect {
        guard let v = (s ?? .main)?.visibleFrame else { return r }
        let w = min(r.width, v.width)
        let h = min(r.height, v.height)
        return NSRect(
            x: min(max(v.minX, r.minX), v.maxX - w), y: min(max(v.minY, r.maxY - h), v.maxY - h), width: w, height: h)
    }

    // MARK: a tab out of its window and into another

    /// Into a window of its own; `at`: where it was let go.
    func out(_ t: Leaf, of l: Library, at p: NSPoint? = nil, ghost: Ghost? = nil) {
        guard several, l.leaves.count > 1, let was = frame(l)?.window else {
            ghost?.close()
            return
        }
        l.nav.take(t)
        let n = Nav([t], front: t)
        let lib = shell.library(n, like: l)
        let size = was.styleMask.contains(.fullScreen) ? nil : was.frame.size
        let place: NSRect? =
            if let p, let size {
                Self.fit(
                    NSRect(x: p.x - size.width / 2, y: p.y + 20 - size.height, width: size.width, height: size.height),
                    on: NSScreen.screens.first { $0.frame.contains(p) })
            } else if size != nil { Self.fit(was.frame.offsetBy(dx: 28, dy: -28), on: was.screen) } else { nil }
        let f = open(lib, as: place, shown: ghost == nil)
        lib.selected(t, first: n.wake())
        ghost?.grow(into: f.window.frame) { f.show() }
    }
    func into(_ l: Library, _ t: Leaf, from: Library, at i: Int) {
        from.nav.take(t)
        l.nav.guest = nil
        l.nav.add(t, at: i)
        frame(l)?.window.makeKeyAndOrderFront(nil)
    }
    /// The window's own tabs stay first, those of the others follow in the order the windows were opened.
    func merge(into l: Library) {
        let front = l.leaf
        for f in frames where f.lib !== l && !f.lib.isWhole {
            let all = f.lib.leaves
            f.vanish()
            for t in all { l.nav.add(t, at: l.leaves.count, front: false) }
        }
        l.select(front)
        frame(l)?.window.makeKeyAndOrderFront(nil)
    }

    fileprivate func gone(_ f: Frame) {
        frames.removeAll { $0 === f }
        if front === f.lib { front = frames.last?.lib }
        // The place of the window that is kept for the next launch is now that of one still open.
        if f.window.frameAutosaveName == Frame.name {
            f.window.setFrameAutosaveName("")
            if let n = frames.last?.window {
                if !n.styleMask.contains(.fullScreen) { n.saveFrame(usingName: Frame.name) }
                n.setFrameAutosaveName(Frame.name)
            }
        }
    }
}

/// One window of the app and what it shows.
@MainActor final class Frame: NSObject, NSWindowDelegate {
    static let name = "Main"
    let window: NSWindow, lib: Library
    private var bar: NSKeyValueObservation?, shown: NSKeyValueObservation?, held: NSKeyValueObservation?
    private let corner = NSTitlebarAccessoryViewController()

    fileprivate init(_ l: Library, _ shell: Shell, _ place: NSRect?) {
        lib = l
        window = NSWindow(
            contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        // The least size is said to SwiftUI too: it sets the window's by its own reckoning, later than we do, and the
        // window shrank until its buttons were cut.
        let page = NSHostingController(
            rootView: shell.root(l).environment(l).frame(
                minWidth: shell.least.width, minHeight: shell.least.height - 52))
        page.sizingOptions = .minSize
        window.contentViewController = page
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = shell.clear
        // The toolbar is one fixed set, a right click on it does nothing. SwiftUI makes the toolbar itself, and later
        // than the window.
        bar = window.observe(\.toolbar, options: [.initial, .new]) { [weak self] w, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // With the next video on the whole screen SwiftUI shows the toolbar again by itself; it is hidden again
                // at once.
                self.shown = w.toolbar?.observe(\.isVisible, options: .new) { [weak self] t, _ in
                    MainActor.assumeIsolated { if t.isVisible, self?.lib.isWhole == true { t.isVisible = false } }
                }
                w.toolbar?.isVisible = !self.lib.isWhole
                w.toolbar?.allowsUserCustomization = false
                w.toolbar?.allowsDisplayModeCustomization = false
            }
        }
        // Looked at a moment later: at the change itself the text has not been told yet whose it is.
        held = window.observe(\.firstResponder, options: .new) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.lib.nav.inField != self.inField else { return }
                self.lib.nav.inField = self.inField
            }
        }
        window.delegate = self
        window.contentMinSize = shell.least
        // The first time by the screen; afterwards where and as big as it was left.
        let s = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame.size
        window.setContentSize(
            NSSize(
                width: max(shell.least.width, s.width * shell.share.0),
                height: max(shell.least.height, s.height * shell.share.1)))
        window.center()
        if let place {
            window.setFrame(place, display: false)
        } else if !window.setFrameAutosaveName(Self.name) {
            window.setFrameUsingName(Self.name)
        }
        if let v = shell.corner(l) {
            let h = NSHostingView(rootView: v.environment(l))
            h.frame.size = NSSize(width: h.fittingSize.width, height: 52)
            corner.layoutAttribute = .trailing
            corner.view = h
            window.addTitlebarAccessoryViewController(corner)
        }
        follow()
        call()
    }

    fileprivate func show() {
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [self] in
            lib.nav.sized = true
            if !(window.firstResponder is NSText) { window.makeFirstResponder(nil) }
        }  // no button stands ringed before a key is touched
    }

    /// Under what name it stands in the Window menu and in the Dock: the toolbar does not repeat the name of an open
    /// video, so the window's own title is empty then.
    private func call() {
        let n = withObservationTracking {
            lib.name(lib.leaf)
        } onChange: { [weak self] in
            Task { @MainActor in self?.call() }
        }
        window.miniwindowTitle = n
        DispatchQueue.main.async { [weak self] in
            if let self, Desk.shared.frames.contains(where: { $0 === self }) {
                NSApp.changeWindowsItem(window, title: n, filename: false)
            }
        }
    }

    // MARK: the whole screen

    /// What is open on the whole screen and the window's own full screen go together; a window that was full before
    /// stays so after.
    private func follow() {
        let want = withObservationTracking {
            lib.isWhole
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        let has = window.styleMask.contains(.fullScreen)
        guard want != wasWhole else { return }
        wasWhole = want
        window.toolbar?.isVisible = !want
        corner.isHidden = want
        if want {
            window.makeFirstResponder(nil)
            wasFull = has && !entering
            if !has { window.toggleFullScreen(nil) }
        } else if wasFull {
            hush()
        } else {
            if entering { turnedBack = true } else if has { window.toggleFullScreen(nil) }
        }
    }
    private var wasWhole = false, wasFull = false
    // Esc in the middle of the way in: AppKit does not hear a second turn while it is turning, so it is made after the
    // first.
    private var entering = false, turnedBack = false
    func windowWillEnterFullScreen(_: Notification) { entering = true }
    func windowDidEnterFullScreen(_: Notification) {
        entering = false
        if turnedBack {
            turnedBack = false
            Task { if !self.lib.isWhole { self.window.toggleFullScreen(nil) } }
        }
    }
    func windowDidFailToEnterFullScreen(_: NSWindow) {
        entering = false
        turnedBack = false
        lib.endWhole()
    }
    func windowDidExitFullScreen(_: Notification) {
        wasFull = false
        lib.endWhole()
        hush()
    }
    /// The search field that comes back with the toolbar takes the keyboard by itself; Space and F are the video's.
    private func hush() {
        for t in [0, 0.1] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                if window.firstResponder is NSText { window.makeFirstResponder(nil) }
            }
        }
    }

    // MARK: the search field

    private var inField: Bool { (window.firstResponder as? NSTextView)?.delegate is NSSearchField }
    /// The keyboard goes to the search field. SwiftUI's `searchFocused` is not used for it: with it the field, once the
    /// window has left the full screen, was tied to nothing, and what was typed reached nobody (macOS 27.2 and 27.3,
    /// 2026-12-30). SwiftUI makes the toolbar later than the window, so a new window is asked again for a second.
    fileprivate func toField(_ tries: Int = 20) {
        if let s = window.toolbar?.items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first,
            s.searchField.window != nil
        {
            if s.searchField.currentEditor() == nil { s.beginSearchInteraction() }
        } else if tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.toField(tries - 1) }
        }
    }
    /// Out of the field again. Later than the Return that asks for it: AppKit marks the words after it, and the field
    /// kept the keyboard.
    fileprivate func offField() {
        DispatchQueue.main.async { [self] in if inField { window.makeFirstResponder(nil) } }
    }

    func windowWillReturnUndoManager(_: NSWindow) -> UndoManager? { lib.undo }
    func windowDidBecomeMain(_: Notification) {
        if Desk.shared.front !== lib, Desk.shared.frames.contains(where: { $0 === self }) { Desk.shared.front = lib }
    }
    /// Closing the last window is what the app makes of it (`lastClosed`); what plays in another stops with it.
    func windowShouldClose(_: NSWindow) -> Bool {
        guard Desk.shared.frames.count > 1 else {
            Desk.shared.shell.lastClosed(window)
            return false
        }
        lib.nav.end()
        vanish()
        return false
    }
    /// The window alone goes; its tabs are somebody else's now, or ended.
    fileprivate func vanish() {
        Desk.shared.gone(self)
        window.delegate = nil
        window.close()
        window.contentViewController = nil
    }
}

extension Library {
    var inField: Bool { nav.inField }
    func toField() { Desk.shared.frame(self)?.toField() }
    func offField() { Desk.shared.frame(self)?.offField() }
}

/// A tab held outside its strip: its page in small under the pointer, as Safari shows it; over the strip of another
/// window a place is made for it there.
@MainActor final class Ghost {
    private let panel: NSPanel, picture = NSImageView(), name: String
    private var over: Library?
    private(set) var ready = false  // the picture is made, or will not be
    private static let wide: CGFloat = 260

    init(_ t: Leaf, of l: Library) {
        name = l.name(t)
        let w = Desk.shared.frame(l)?.window
        let s = w?.frame.size ?? NSSize(width: 4, height: 3)
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.wide, height: Self.wide * s.height / s.width),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 8
        picture.layer?.masksToBounds = true
        picture.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        picture.imageScaling = .scaleAxesIndependently
        panel.contentView = picture
        // The picture of the app's own window, for which macOS asks nobody: a view drawn into a bitmap would lack the
        // video and the glass.
        Task {
            if let w { picture.image = await Self.shot(w) }
            ready = true
        }
    }
    private static func shot(_ w: NSWindow) async -> NSImage? {
        guard let all = try? await SCShareableContent.currentProcess,
            let s = all.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) })
        else { return nil }
        let c = SCStreamConfiguration()
        let k: CGFloat = 0.5 * w.backingScaleFactor
        c.width = Int(w.frame.width * k)
        c.height = Int(w.frame.height * k)
        c.showsCursor = false
        c.ignoreShadowsSingleWindow = true
        return
            (try? await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: s), configuration: c)).map {
                NSImage(cgImage: $0, size: .zero)
            }
    }

    /// Follows the pointer. The window under it is asked by the system, so a strip hidden under another window takes
    /// nothing.
    func move(from l: Library) {
        let p = NSEvent.mouseLocation
        let z = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: p.x - z.width / 2, y: p.y + 14 - z.height))
        if !panel.isVisible { panel.orderFrontRegardless() }
        let n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: panel.windowNumber)
        let f = Desk.shared.frames.first {
            $0.window.windowNumber == n && $0.lib !== l && !$0.lib.isWhole && $0.lib.looking == nil
        }
        let top = f.map { $0.window.frame.height - $0.window.contentLayoutRect.maxY + y(40) } ?? 0
        if let f, f.window.frame.maxY - p.y <= top {
            let nav = f.lib.nav
            let count = nav.leaves.count
            let s = nav.strip
            let i = s.wide > 0 ? Int((p.x - f.window.frame.minX - s.x + s.off) / Tabs.width(s.wide, count + 1)) : count
            let at = min(max(0, i), count)
            if over !== f.lib {
                over?.nav.guest = nil
                over = f.lib
            }
            if nav.guest?.at != at { withAnimation(Motion.move) { nav.guest = (at, name) } }
            panel.alphaValue = 0
        } else {
            leave()
            panel.alphaValue = 1
        }
    }
    private func leave() {
        if let o = over { withAnimation(Motion.move) { o.nav.guest = nil } }
        over = nil
    }
    func drop(_ t: Leaf, from l: Library) {
        if let o = over, let g = o.nav.guest {
            over = nil
            close()
            Desk.shared.into(o, t, from: l, at: g.at)
        } else {
            Desk.shared.out(t, of: l, at: NSEvent.mouseLocation, ghost: self)
        }
    }
    func close() {
        leave()
        panel.orderOut(nil)
    }
    /// The small page becomes the window.
    fileprivate func grow(into r: NSRect, _ then: @escaping @MainActor @Sendable () -> Void) {
        guard Motion.move != nil, picture.image != nil else {
            then()
            close()
            return
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Motion.way
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(r, display: true)
        } completionHandler: {
            MainActor.assumeIsolated {
                then()
                DispatchQueue.main.async { self.close() }
            }
        }
    }
}
