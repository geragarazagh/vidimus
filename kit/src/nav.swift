import SwiftUI
import Observation

/// One tab: its screen and its own way back and forward. What the app keeps for a tab besides is `own`.
@MainActor @Observable final class Leaf: Identifiable {
    fileprivate(set) var screen: Screen
    fileprivate(set) var back: [Screen] = []
    fileprivate(set) var ahead: [Screen] = []  // what Back has left, for Forward
    fileprivate(set) var asleep: Bool  // opened aside and not looked at yet: it has asked for nothing
    let name: String  // the title known when it was opened
    let own = Own()
    init(_ s: Screen, name: String = "", asleep: Bool = false) {
        screen = s
        self.name = name
        self.asleep = asleep
    }
}

/// Going about in one window, the same in both apps: every screen opened stands in the way back of its tab, by whatever
/// it was opened.
@MainActor @Observable final class Nav {
    fileprivate(set) var leaves: [Leaf]
    fileprivate(set) var leaf: Leaf
    fileprivate(set) var swipe: CGFloat = 0  // how far two fingers have gone: right is back, left is forward
    var inField = false  // the search field has the keyboard; the window says so (`Frame`)
    var sized = false  // the window has its size: a table made before keeps columns too wide for it
    @ObservationIgnored fileprivate(set) var pointed: Pointed?
    var typing: Leaf.ID?  // the tab in which an address or words are being typed
    @ObservationIgnored private var opened = 0  // tabs opened from this one stand after it in their order
    /// What was closed, in all windows together: a tab with the window it stood in, or a whole window.
    private enum Gone {
        case tab(Leaf, Int, () -> Nav?)
        case window([Leaf], Int)
    }
    private static var closed: [Gone] = [] { didSet { if closed.count > 20 { closed.removeFirst() } } }
    var out: Leaf.ID?  // the tab drawn out of the strip and not let go yet
    var guest: (at: Int, name: String)?  // a tab of another window held over this strip: a place is made for it
    // where in the window the strip stands
    @ObservationIgnored var strip = (x: CGFloat(0), wide: CGFloat(0), off: CGFloat(0))
    @ObservationIgnored weak var lib: Library!  // whose going about it is; it says so itself
    // while `shown` runs: the screen is come back to, by Back or Forward, not opened
    @ObservationIgnored fileprivate(set) var returning = false
    init(_ s: Screen) {
        let l = Leaf(s)
        leaf = l
        leaves = [l]
    }
    /// A window that begins with these tabs.
    init(_ l: [Leaf], front: Leaf) {
        leaves = l
        leaf = front
    }
    /// The screen of the launch, before there is anything to go back to.
    func begin(_ s: Screen) { leaf.screen = s }
    func go(_ s: Screen) {
        if s != leaf.screen {
            leaf.back.append(leaf.screen)
            if leaf.back.count > 50 { leaf.back.removeFirst() }
            leaf.ahead = []
        }
        put(s)
    }
    /// In the place of what is shown, with no step back to it: the next letter of a search, the next video of a list.
    func put(_ s: Screen, afresh: Bool = false) {
        if afresh { leaf.ahead = [] }
        leaf.screen = s
        opened = 0
        typing = nil
        lib.shown(s)
    }
    /// The same in a tab behind, which stays there: nothing is told to the window.
    func put(_ s: Screen, behind t: Leaf) {
        t.ahead = []
        t.screen = s
    }
    func goBack() {
        guard let s = leaf.back.popLast() else { return }
        leaf.ahead.append(leaf.screen)
        again(s)
    }
    func goForward() {
        guard let s = leaf.ahead.popLast() else { return }
        leaf.back.append(leaf.screen)
        again(s)
    }
    private func again(_ s: Screen) {
        returning = true
        put(s)
        returning = false
    }
    /// A screen is no more, or is now another one: in every tab and every way back. The front one is then shown anew by
    /// who called.
    func change(_ f: (Screen) -> Screen?, or home: Screen) {
        for l in leaves
            + Self.closed.flatMap({ g in
                switch g {
                case .tab(let l, _, _): [l]
                case .window(let l, _): l
                }
            })
        {
            l.back = Self.apart(l.back.compactMap(f))
            l.ahead = Self.apart(l.ahead.compactMap(f))
            if let n = f(l.screen) { if n != l.screen { l.screen = n } } else { l.screen = l.back.popLast() ?? home }
            if l.back.last == l.screen { l.back.removeLast() }
            if l.ahead.last == l.screen { l.ahead.removeLast() }
        }
    }
    private static func apart(_ l: [Screen]) -> [Screen] { l.reduce(into: []) { if $0.last != $1 { $0.append($1) } } }

    // MARK: tabs (what Safari, Finder, TextEdit and Terminal have in common, measured in macOS 27.2, 2026-12-26: a press chooses at once, a tab is
    // drawn along the strip and the others make way, a closed one comes back to its own place)

    /// Into a tab of its own behind this one, as the middle button and ⌘ do it in Safari.
    @discardableResult func aside(_ s: Screen, name: String = "") -> Leaf {
        let l = Leaf(s, name: name, asleep: true)
        leaves.insert(l, at: (leaves.firstIndex { $0 === leaf } ?? leaves.count - 1) + 1 + opened)
        opened += 1
        return l
    }
    func select(_ t: Leaf) {
        guard t !== leaf else { return }
        leaf = t
        opened = 0
        pointed = nil
        typing = nil
        // A field of the tab left keeps nothing of the keyboard: Space and F are the new one's.
        if let w = Desk.shared.frame(lib)?.window, w.firstResponder is NSText { w.makeFirstResponder(nil) }
        let first = t.asleep
        t.asleep = false
        lib.selected(t, first: first)
    }
    /// The only tab, with nothing opened in it yet: there is nothing to close but the window.
    func canShut(_ t: Leaf) -> Bool { leaves.count > 1 || t.screen != lib.fresh }
    /// `alone`: not one of many closed at once. Undo brings those back without opening each.
    func shut(_ t: Leaf, alone: Bool = true) {
        guard canShut(t), let i = leaves.firstIndex(where: { $0 === t }) else { return }
        // The last one leaves an empty sheet behind, and the window stays.
        if leaves.count == 1 {
            leaves.append(Leaf(lib.fresh, asleep: true))
            lib.askSearch += 1
        }
        let k = t.own.kept
        lib.closed(t)
        t.own.kept = k
        if t === leaf { select(beside(t)) }
        leaves.remove(at: i)
        opened = 0
        pointed = nil
        let of: () -> Nav? = { [weak self] in self?.lib == nil ? nil : self }
        Self.closed.append(.tab(t, i, of))
        // ⌘Z right after it brings the tab back, as in Safari. The undo manager does not hold its target: the closure
        // does.
        let u = lib.undo
        u.registerUndo(withTarget: t) { [t] _ in
            MainActor.assumeIsolated { Library.front.nav.restore(t, i, of, front: alone) }
        }
        if !u.isUndoing, !u.isRedoing { u.setActionName("Close Tab") }
    }
    private func restore(_ t: Leaf, _ i: Int, _ of: () -> Nav?, front: Bool) {
        Self.closed.removeAll { if case .tab(let x, _, _) = $0 { x === t } else { false } }
        let l = bring(t, i, of, front: front)
        lib.undo.registerUndo(withTarget: l) { [l] _ in
            MainActor.assumeIsolated {
                Library.all.first { $0.leaves.contains { $0 === l } }?.nav.shut(l, alone: front)
            }
        }
    }
    /// Back to its own place, in its own window if that is still there.
    @discardableResult private func bring(_ t: Leaf, _ i: Int, _ of: () -> Nav?, front: Bool = true) -> Leaf {
        let was = of()
        let n = was.flatMap { Desk.shared.frame($0.lib) == nil ? nil : $0 } ?? self
        let l = again(t)
        // The empty sheet that took the place of the last tab goes again.
        let sheet = n.leaves.count == 1 && !n.canShut(n.leaf) && n.leaf.back.isEmpty ? n.leaf : nil
        n.add(l, at: i, front: front || sheet != nil)
        if let sheet { n.leaves.removeAll { $0 === sheet } }
        if n !== self { Desk.shared.frame(n.lib)?.window.makeKeyAndOrderFront(nil) }
        return l
    }
    /// The window goes and all its tabs with it.
    func end() {
        for t in leaves {
            let k = t.own.kept
            lib.closed(t)
            t.own.kept = k
        }
        Self.closed.append(.window(leaves, leaves.firstIndex { $0 === leaf } ?? 0))
    }

    // MARK: from window to window: the tab goes as it is, with its way back, and what plays in it plays on

    func take(_ t: Leaf) {
        guard leaves.count > 1, let i = leaves.firstIndex(where: { $0 === t }) else { return }
        if t === leaf { select(beside(t)) }
        leaves.remove(at: i)
        opened = 0
        pointed = nil
        out = nil
    }
    func add(_ t: Leaf, at i: Int, front: Bool = true) {
        leaves.insert(t, at: min(max(0, i), leaves.count))
        if front { select(t) }
    }
    /// The front tab of a window just opened is looked at; true: for the first time, so it has to ask for what it
    /// shows.
    func wake() -> Bool {
        let first = leaf.asleep
        leaf.asleep = false
        return first
    }
    /// The one that comes to the front when this one goes.
    func beside(_ t: Leaf) -> Leaf {
        guard leaves.count > 1, let i = leaves.firstIndex(where: { $0 === t }) else { return t }
        return leaves[i + 1 < leaves.count ? i + 1 : i - 1]
    }

    /// The one that stays comes to the front first, so no other is shown on the way.
    func shut(besides t: Leaf) {
        select(t)
        let l = leaves.filter { $0 !== t }
        for x in l { shut(x, alone: l.count == 1) }
    }
    func shut(after t: Leaf) {
        guard let i = leaves.firstIndex(where: { $0 === t }) else { return }
        let l = Array(leaves[(i + 1)...])
        if l.contains(where: { $0 === leaf }) { select(t) }
        for x in l { shut(x, alone: l.count == 1) }
    }
    func move(_ t: Leaf, to n: Int) {
        guard let i = leaves.firstIndex(where: { $0 === t }), leaves.indices.contains(n), i != n else { return }
        leaves.insert(leaves.remove(at: i), at: n)
        opened = 0
    }
    /// A tab of its own at the end, in front, the search field waiting for words or a link: the same place in a new tab
    /// and in a new window.
    func new() {
        add(Leaf(lib.fresh, asleep: true), at: leaves.count)
        lib.askSearch += 1
    }
    private func again(_ t: Leaf) -> Leaf {
        let l = Leaf(t.screen, name: lib.name(t), asleep: true)
        l.back = t.back
        l.ahead = t.ahead
        l.own.kept = t.own.kept
        return l
    }
    func double(_ t: Leaf) { if let i = leaves.firstIndex(where: { $0 === t }) { add(again(t), at: i + 1) } }
    /// What «Reopen» would bring back.
    static var last: String? {
        switch closed.last {
        case .tab: "Tab"
        case .window: "Window"
        case nil: nil
        }
    }
    func reopen() {
        switch Self.closed.popLast() {
        case .tab(let t, let i, let of):
            lib.undo.removeAllActions(withTarget: t)
            bring(t, i, of)
        case .window(let l, let i):
            let all = l.map(again)
            Desk.shared.open(Nav(all, front: all[i]), like: lib)
        case nil: break
        }
    }
    func step(_ n: Int) {
        if let i = leaves.firstIndex(where: { $0 === leaf }) { select(leaves[(i + n + leaves.count) % leaves.count]) }
    }

    // MARK: the pointer

    /// What the pointer stands on: a screen to be opened (the middle button and ⌘ open it aside), a thing of a list,
    /// which ⌘ marks as in Finder and the middle button opens aside, or a tab (the middle button closes it).
    enum Pointed: Equatable {
        case screen(Screen, String)
        case thing(Screen, String)
        case tab(ObjectIdentifier)
    }
    func point(_ p: Pointed, _ on: Bool) { if on { pointed = p } else if pointed == p { pointed = nil } }
    func middle(_ p: Pointed) {
        switch p {
        case .screen(let s, let n), .thing(let s, let n): aside(s, name: n)
        case .tab(let i): if let t = leaves.first(where: { ObjectIdentifier($0) == i }) { shut(t) }
        }
    }

    /// By place, not by what the pointer meets: buttons that lie over such a view are not inside it.
    private static func sideways(_ v: NSView, _ p: NSPoint) -> Bool {
        (v as? Sideways)?.sideways == true && v.convert(v.bounds, to: nil).contains(p)
            || v.subviews.contains { !$0.isHidden && sideways($0, p) }
    }
    /// Two fingers left and right, the system's own «Swipe between pages», with its switch in System Settings
    /// respected.
    func swiped(_ e: NSEvent, in w: NSWindow) -> Bool {
        guard e.phase == .began, abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY),
            NSEvent.isSwipeTrackingFromScrollEventsEnabled
        else { return false }
        let back = !leaf.back.isEmpty
        let on = !leaf.ahead.isEmpty
        guard back || on else { return false }
        // What scrolls sideways itself (the tabs, a channel's links) keeps the movement.
        var v = w.contentView?.hitTest(e.locationInWindow)
        if let c = w.contentView, Self.sideways(c, e.locationInWindow) { return false }
        while let x = v {
            if let s = x as? NSScrollView, let d = s.documentView, d.frame.width > s.contentView.bounds.width + 1 {
                return false
            }
            v = x.superview
        }
        e.trackSwipeEvent(options: .lockDirection, dampenAmountThresholdMin: on ? -1 : 0, max: back ? 1 : 0) {
            [weak self] amount, phase, done, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.swipe = done ? 0 : amount
                if phase == .ended { if amount > 0, back { self.goBack() } else if amount < 0, on { self.goForward() } }
            }
        }
        return true
    }
}

/// A view that is no list and still takes two fingers sideways itself: a photo post in Ridemus.
@MainActor protocol Sideways: NSView { var sideways: Bool { get } }

/// The names the windows use.
extension Library {
    var leaves: [Leaf] { nav.leaves }
    var leaf: Leaf { nav.leaf }
    var screen: Screen { nav.leaf.screen }
    var back: [Screen] { nav.leaf.back }
    func goBack() { nav.goBack() }
    func goForward() { nav.goForward() }
    func select(_ t: Leaf) { nav.select(t) }
    func shut(_ t: Leaf) { nav.shut(t) }
    func aside(_ s: Screen, name: String = "") { nav.aside(s, name: name) }
    func look(_ s: String, _ name: String) { if let u = original(s) { looking = Looking(url: u, name: name) } }

    /// The window in front, and all of them.
    static var front: Library { Desk.shared.front ?? first }
    static var all: [Library] {
        let f = Desk.shared.frames
        return f.isEmpty ? [first] : f.map(\.lib)
    }
    /// The window a tab stands in now.
    static func of(_ t: Leaf) -> Library? { all.first { $0.leaves.contains { $0 === t } } }
    static func of(_ w: NSWindow?) -> Library { Desk.shared.frames.first { $0.window === w }?.lib ?? front }
}
/// The window a view stands in. Where SwiftUI's environment does not reach (the cells of a Table: a crash in Canticum's
/// search, 2026-12-25), the front one.
@MainActor @propertyWrapper struct Here: DynamicProperty {
    @Environment(Library.self) private var here: Library?
    init() {}
    var wrappedValue: Library { here ?? .front }
}
