import SwiftUI

/// How things move, one set for both apps. Measured on Apple's own (macOS 27.2, frame by frame, 2026-12-26): Safari
/// changes a page and a tab in one frame; QuickTime's controls come and go in 0.22 s and stay about 3 s after the
/// pointer has stopped. So what is shown changes at once, what comes over it fades, and only what changes its place or
/// height moves. The lengths lie between Apple's own pace (0.22 and 0.3 s), which seemed slow with everything moving at
/// it, and twice as fast (0.11 and 0.15 s), which was abrupt.
@MainActor enum Motion {
    static let over = Animation.easeInOut(duration: 0.17)
    static let hover = Animation.easeOut(duration: 0.09)
    /// A row that comes or goes, a text that unfolds. None where the person has asked for less motion.
    static var move: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: way)
    }
    static let way = 0.23
    /// A sign that jumps when it is pressed, a tick drawn: the system's own, somewhat quicker.
    static let brisk = SymbolEffectOptions.speed(1.6)
    static let controls = 3.0, tick = 1.1  // seconds that a thing stands
}

extension AnyTransition {
    /// What comes between rows: they make way first, and it goes before they close up, so the two are never drawn over
    /// each other.
    @MainActor static var room: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(Motion.over.delay(Motion.way * 0.6)),
            removal: .opacity.animation(Motion.hover))
    }
}

/// A list with a scroll of its own inside a page that scrolls: at its end it stops, and the page under it stands still
/// while the pointer is on the list. AppKit hands a scroll that has nowhere to go up the responders, to the first that
/// says it wants it; this one stands right above the list, says so and does nothing with it. Laid behind the content of
/// the ScrollView.
struct Holds: NSViewRepresentable {
    private final class Stop: NSResponder {
        override func wantsForwardedScrollEvents(for axis: NSEvent.GestureAxis) -> Bool { axis == .vertical }
        override func scrollWheel(with e: NSEvent) {
            if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) { super.scrollWheel(with: e) }
        }
    }
    final class Mark: NSView {
        private let stop = Stop()
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.stand() }
        }
        override func layout() {
            super.layout()
            stand()
        }
        private func stand() {
            guard window != nil, let s = enclosingScrollView, s.nextResponder !== stop else { return }
            stop.nextResponder = s.nextResponder
            s.nextResponder = stop
        }
        override func hitTest(_: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context _: Context) -> Mark { Mark() }
    func updateNSView(_: Mark, context _: Context) {}
}

/// The same for what belongs to such a list and does not scroll: its heading, the field under it. Laid behind them.
struct Still: NSViewRepresentable {
    final class Calm: NSView {
        override func scrollWheel(with e: NSEvent) {
            if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) { super.scrollWheel(with: e) }
        }
    }
    func makeNSView(context _: Context) -> Calm { Calm() }
    func updateNSView(_: Calm, context _: Context) {}
}

/// One sign turning into another. Not the system's `.symbolEffect(.replace)`: from the press to the drawn tick it took
/// 0.73 s, and whatever speed it is given it does not go under 0.37 s (recorded frame by frame in macOS 27.2,
/// 2026-12-26).
extension View {
    func turns(_ icon: String) -> some View { contentTransition(.opacity).animation(Motion.over, value: icon) }
}

/// A button that is now on or off, as Apple's own (Favorite in Photos and in Music, macOS 27.2, 60 frames a second,
/// 2026-12-27): the sign is another one in the next frame and nothing in it moves; what is soft is the light under it,
/// there with the pointer, brighter at the press and gone in some 0.4 s. Before it was a fade with a bounce over it;
/// the system's `.replace` shrinks the sign to nothing on the way, for 0.55 s.
extension View {
    func becomes(_ icon: String) -> some View {
        contentTransition(.identity).transaction(value: icon) { $0.animation = nil }
    }
}
/// A tick that comes for a moment fades; a state turns at once.
struct Turning: ViewModifier {
    var icon: String, soft: Bool
    func body(content: Content) -> some View { if soft { content.turns(icon) } else { content.becomes(icon) } }
}
struct Lit: ButtonStyle {
    var over: Bool
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background {
            Capsule().fill(.primary.opacity(c.isPressed ? 0.26 : over ? 0.13 : 0)).animation(
                c.isPressed ? nil : .easeOut(duration: 0.4), value: c.isPressed
            ).animation(Motion.hover, value: over)
        }
    }
}

/// How big everything in the window is, as ⌘+ and ⌘− in Safari (small comments are hard to read from afar). The
/// toolbar, the menus and the alerts are the system's and keep its size.
@MainActor @Observable final class Scale {
    static let shared = Scale()
    static let steps: [CGFloat] = [0.75, 1, 1.25, 1.5, 1.75, 2]
    private(set) var k: CGFloat
    private init() {
        let k = settings.double(forKey: "zoom")
        self.k = Self.steps.first { $0 == k } ?? 1
    }
    var more: CGFloat? { Self.steps.first { $0 > k } }
    var less: CGFloat? { Self.steps.last { $0 < k } }
    func set(_ n: CGFloat?) {
        guard let n else { return }
        k = n
        settings.set(Double(n), forKey: "zoom")
    }
}
/// A size as it is at the zoom chosen. Read in a view's body, it draws the view anew when the zoom changes.
@MainActor func z(_ x: CGFloat) -> CGFloat { x * Scale.shared.k }
/// The same for what holds the window together and must leave room for the rest: the sidebar and the tabs stop growing
/// at 150 %.
@MainActor func y(_ x: CGFloat) -> CGFloat { x * min(1.5, Scale.shared.k) }
/// How big the player's own row of buttons is: the zoom, as far as all of them fit into the width there is.
extension EnvironmentValues { @Entry var bar: CGFloat = 1 }
/// How big a part of the window is against the zoom: a column too narrow for it takes less, one looked at from afar
/// more. `Tool` and `Pill` go by it.
extension EnvironmentValues { @Entry var part: CGFloat = 1 }
@MainActor func fitting(_ width: CGFloat, _ need: CGFloat) -> CGFloat {
    min(Scale.shared.k, max(min(1, Scale.shared.k), width / need))
}

/// An arrow; pressed, a ring that fills round a stop; stopped by a fault, the mark of it, and a press goes on; done, a
/// tick.
struct KeepSign: View {
    var state: Keeping, size: CGFloat = 16, still = false  // still: in the toolbar, which keeps its size
    private func s(_ x: CGFloat) -> CGFloat { still ? x : z(x) }
    var body: some View {
        ZStack {
            switch state {
            case .no: Image(systemName: "arrow.down.circle")
            case .stopped: Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.tint)
            case .yes: Image(systemName: "checkmark.circle")
            case .on(let part):
                ZStack {
                    Circle().stroke(.primary.opacity(0.2), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.02, part)).stroke(
                        .tint, style: .init(lineWidth: 2.5, lineCap: .round)
                    ).rotationEffect(.degrees(-90)).animation(.linear(duration: 0.18), value: part)
                    RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: s(6), height: s(6))
                }.frame(width: s(size + 1), height: s(size + 1))
            }
        }.font(.system(size: s(size))).transaction(value: kind) { $0.animation = Motion.over }
    }
    private var kind: Int {
        switch state {
        case .no: 0
        case .on: 1
        case .stopped: 2
        case .yes: 3
        }
    }
    static func name(_ s: Keeping, done: String = "Show in Finder") -> String {
        switch s {
        case .no: "Download"
        case .on: "Stop Download"
        case .stopped(let why): "Go On. \(why)"
        case .yes: done
        }
    }
}

/// A sign that is pressed. `on`: it is so now. `tick`: what it did is not seen elsewhere, so the sign turns into a tick
/// for a moment, as Copy does in Ambo.
struct Tool: View {
    // count: how many, beside the sign; busy: a wheel in its place; nil: it is never so
    var name: String, icon: String, on = false, tick = false, busy: Bool? = nil, count: String? = nil, act: () -> Bool
    init(
        name: String, icon: String, on: Bool = false, busy: Bool? = nil, count: String? = nil, act: @escaping () -> Void
    ) {
        self.name = name
        self.icon = icon
        self.on = on
        self.busy = busy
        self.count = count
        self.act = {
            act()
            return true
        }
    }
    init(name: String, icon: String, tick: Bool, act: @escaping () -> Bool) {
        self.name = name
        self.icon = icon
        self.tick = tick
        self.act = act
    }
    @Environment(\.part) private var part
    @State private var over = false
    @State private var done = 0
    @State private var ticked = false
    var body: some View {
        Button {
            if act(), tick { done += 1 }
        } label: {
            HStack(spacing: 0) {
                Image(systemName: ticked ? "checkmark" : icon).modifier(
                    Turning(icon: ticked ? "checkmark" : icon, soft: tick || busy != nil)
                ).font(.system(size: z(16) * part)).opacity(busy == true ? 0 : 1)
                    .foregroundStyle(
                        on ? AnyShapeStyle(.tint) : over ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
                    ).animation(Motion.hover, value: over).frame(width: z(34) * part, height: z(34) * part).overlay {
                        if busy == true { ProgressView().controlSize(.small).transition(.opacity) }
                    }.animation(Motion.over, value: busy)
                if let count {
                    Text(count).font(.system(size: z(13) * part).monospacedDigit()).foregroundStyle(
                        over ? .primary : .secondary
                    ).fixedSize().frame(minWidth: z(34), alignment: .leading).padding(.trailing, z(8))
                }
            }.contentShape(.rect)
        }
        .buttonStyle(Lit(over: over && busy != true)).hand().allowsHitTesting(busy != true).onHover { over = $0 }.help(
            name
        ).accessibilityLabel(count.map { $0.isEmpty ? name : name + ", " + $0 } ?? name)
        .task(id: done) {
            guard done > 0 else { return }
            ticked = true
            try? await Task.sleep(for: .seconds(Motion.tick))
            if !Task.isCancelled { ticked = false }
        }
    }
}

/// A name in a list or a line that leads to its page: a click goes there, ⌘ or the middle button opens it in a tab.
struct Way: View {
    @Here private var lib
    var name: String, to: Screen?, help: String
    var left: () -> Void = {}  // the pointer went off it and may still be over the row
    @State private var over = false
    var body: some View {
        let t = Text(name).lineLimit(1)
        if let to {
            t.underline(over).foregroundStyle(over ? .primary : .secondary).contentShape(.rect).hand().help(help)
                .contextMenu { PlaceMenu(to: to, name: name) }
                .onTapGesture { lib.nav.go(to) }.onHover {
                    over = $0
                    lib.nav.point(.screen(to, name), $0)
                    if !$0 { left() }
                }
                .accessibilityAddTraits(.isLink).accessibilityAction { lib.nav.go(to) }
        } else {
            t.foregroundStyle(.secondary)
        }
    }
}

/// The line in the sidebar in which a playlist gets its name (`Library.naming`, `named`).
/// Return and a press elsewhere give the name, Esc leaves everything as it was. AppKit's field: SwiftUI's does not get
/// the keyboard in a row of a List (2026-12-26).
struct NameField: NSViewRepresentable {
    var was: String
    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                DispatchQueue.main.async {
                    if self.window === window {
                        window.makeFirstResponder(self)
                        self.currentEditor()?.selectAll(nil)
                    }
                }
            }
        }
    }
    @MainActor final class Hand: NSObject, NSTextFieldDelegate {
        /// Given or taken back once, the name is no longer being typed: losing the keyboard says nothing more.
        private func give(_ s: String) { if Library.front.naming != nil { Library.front.named(s) } }
        func control(_ c: NSControl, textView t: NSTextView, doCommandBy a: Selector) -> Bool {
            if a == #selector(NSResponder.insertNewline(_:)) {
                give(t.string)
                return true
            }
            if a == #selector(NSResponder.cancelOperation(_:)) {
                give("")
                return true
            }
            return false
        }
        func controlTextDidEndEditing(_ n: Notification) { if let f = n.object as? NSTextField { give(f.stringValue) } }
    }
    func makeCoordinator() -> Hand { Hand() }
    func makeNSView(context: Context) -> Field {
        let f = Field(string: was)
        f.placeholderString = "Playlist"
        f.font = .systemFont(ofSize: y(13))
        f.delegate = context.coordinator
        f.isBordered = true
        f.bezelStyle = .roundedBezel
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setAccessibilityLabel("Name")
        return f
    }
    func updateNSView(_: Field, context: Context) {}
}

/// A picture that opens.
struct Press<L: View>: View {
    var name: String, act: () -> Void
    @ViewBuilder var label: L
    var body: some View {
        Button(action: act) { label.contentShape(.rect) }.buttonStyle(.plain).pointerStyle(.zoomIn).help(name)
            .accessibilityLabel(name)
    }
}

/// The system's own bordered button keeps its size whatever the zoom.
struct Pill: View {
    var name: String, icon: String? = nil, glass = false  // glass: it stands on a photo
    @Environment(\.part) private var part
    @State private var over = false
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            if !name.isEmpty { Text(name).lineLimit(1).fixedSize() }
        }.font(.system(size: z(13) * part, weight: .medium)).padding(.horizontal, z(14) * part).frame(
            height: z(30) * part
        )
        .background { if !glass { Capsule().fill(.quaternary.opacity(over ? 1 : 0.6)) } }.glassEffect(
            glass ? .regular.interactive() : .identity, in: Capsule()
        ).contentShape(Capsule()).onHover { over = $0 }.animation(Motion.hover, value: over)
    }
}

/// The sound: a press silences it, and over it stands a column while the pointer is there. The column is moved by as
/// much as it is dragged and never jumps to the pointer (as the sliders of Control Center); it stands over what is
/// above, so nothing beside it moves.
struct Loudness: View {
    // nosemgrep (the names of two keys for a tooltip, not a secret)
    // size: how big the player's row is; keys: named with the sign
    var value: Float, muted: Bool, size: CGFloat, keys = ""
    var ink = AnyShapeStyle(.primary), dim = AnyShapeStyle(.primary)  // the column; the sign itself
    var mute: () -> Void, loud: (Float) -> Void
    @Binding var held: Bool
    @State private var over = false
    @GestureState private var from: Float?
    private func c(_ x: CGFloat) -> CGFloat { x * size }
    var body: some View {
        let open = over || from != nil
        let v = muted ? 0 : value
        let n = (v == 0 ? "Sound On" : "Mute") + keys
        // Drawn down to nothing it is as good as muted, and the sign brings the sound back from there too.
        Button {
            if value == 0 { loud(0.5) } else { mute() }
        } label: {
            Image(systemName: v == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: Double(v)).font(
                .system(size: c(14), weight: .medium)
            ).turns(v == 0 ? "0" : "1").frame(width: c(28), height: c(36)).contentShape(Rectangle())
        }.buttonStyle(.plain).hand().foregroundStyle(dim).help(n).accessibilityLabel(n)
            .overlay(alignment: .bottom) {
                if open {
                    ZStack(alignment: .bottom) {
                        Capsule().fill(ink).opacity(0.28)
                        Capsule().fill(ink).frame(height: c(100) * CGFloat(v))
                    }.frame(width: 5, height: c(100)).clipShape(Capsule())
                        .padding(.vertical, 14).frame(width: c(34)).glassEffect(.regular, in: Capsule()).contentShape(
                            Rectangle()
                        )
                        .gesture(
                            DragGesture(minimumDistance: 0).updating($from) { _, s, _ in if s == nil { s = v } }
                                .onChanged { d in if let f = from { loud(f - Float(d.translation.height / c(100))) } }
                        )
                        .padding(.bottom, c(41)).transition(.opacity)
                        .accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(v * 100))%")
                        .accessibilityAdjustableAction { loud(v + ($0 == .increment ? 0.05 : -0.05)) }
                }
            }
            .onHover { over = $0 }.animation(Motion.over, value: open).onChange(of: from == nil) { held = from != nil }
    }
}

struct Wait: View {
    var body: some View { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
}
/// An empty place: the sign of what would stand there.
struct Blank: View {
    var icon: String, name: String
    var body: some View {
        Image(systemName: icon).font(.system(size: z(44))).foregroundStyle(.quaternary).frame(
            maxWidth: .infinity, maxHeight: .infinity
        ).accessibilityLabel(name)
    }
}
/// It did not come: why, and the way to ask again. `aged`: only a newer version will read it.
struct Broken: View {
    var why: String, aged = false, again: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(why, systemImage: "exclamationmark.triangle")
        } actions: {
            Button("Try Again", action: again)
            if aged { Button("Check for Updates…") { Updates.shared.check() } }
        }
    }
}

/// Back and forward, always in their place, as in Safari and Finder.
struct Ways: ToolbarContent {
    @Here private var lib
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { lib.goBack() }.disabled(lib.back.isEmpty).help("Back")
            Button("Forward", systemImage: "chevron.right") { lib.goForward() }.disabled(lib.leaf.ahead.isEmpty).help(
                "Forward")
        }
    }
}

/// A new tab, always in its place beside the search, however few tabs there are.
struct Plus: ToolbarContent {
    @Here private var lib
    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("New Tab", systemImage: "plus") { lib.nav.new() }.help("New Tab")
        }
    }
}

/// What lies over the whole window in both apps: the arrow under two fingers, a picture looked at, a word about what
/// did not come.
struct Above: ViewModifier {
    @Here private var lib
    func body(content: Content) -> some View {
        let swipe = lib.nav.swipe
        content
            // The arrow that comes out from the edge with the fingers, as in Safari.
            .overlay(alignment: swipe < 0 ? .trailing : .leading) {
                if swipe != 0 {
                    let far = min(1, abs(swipe) * 2)
                    Image(systemName: swipe > 0 ? "chevron.left" : "chevron.right").font(
                        .system(size: 18, weight: .semibold)
                    ).frame(width: 44, height: 44).glassEffect(.regular, in: Circle()).opacity(far).offset(
                        x: (swipe > 0 ? 1 : -1) * (far * 60 - 44)
                    ).allowsHitTesting(false)
                }
            }
            .overlay {
                ZStack { if let l = lib.looking { Viewer(l: l).transition(.opacity) } }.animation(
                    Motion.over, value: lib.looking)
            }
            .overlay(alignment: .top) {
                ZStack {
                    if let t = Word.shared.text, lib === Library.front {
                        Text(t).font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 34)
                            .glassEffect(.regular, in: Capsule()).padding(.top, 60).transition(.opacity)
                    }
                }
                .animation(Motion.over, value: Word.shared.text).allowsHitTesting(false)
            }
    }
}
/// One picture over the window, in the size it was given to YouTube: a pinch or a double click brings it nearer, Esc or
/// a click beside it closes.
struct Viewer: View {
    @Here private var lib
    var l: Looking
    @State private var data: Data?
    @State private var image: NSImage?
    @State private var size = ""
    @State private var fault = false
    var body: some View {
        ZStack {
            Rectangle().fill(.black).onTapGesture { lib.looking = nil }
            if let image {
                Zoom(image: image) { lib.looking = nil }
            } else if fault {
                VStack(spacing: 12) {
                    Text("The picture did not come.")
                    Button("Try Again") {
                        fault = false
                        Task { await load() }
                    }
                }
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                if data != nil {
                    Tool(name: "Save to Downloads (\(size))", icon: "arrow.down.circle", tick: true) { save() }
                }
                Tool(name: "Close (Esc)", icon: "xmark") { lib.looking = nil }
            }.padding(.horizontal, 8).frame(height: 42).glassEffect(.regular, in: Capsule()).padding(.bottom, 20)
        }
        .ignoresSafeArea().environment(\.colorScheme, .dark).task(id: l) { await load() }
    }
    private func load() async {
        guard let (d, r) = try? await bareNet.data(from: l.url), (r as? HTTPURLResponse)?.statusCode == 200,
            let i = NSImage(data: d), let p = i.representations.first
        else {
            if !Task.isCancelled { fault = true }
            return
        }
        i.size = NSSize(width: p.pixelsWide, height: p.pixelsHigh)
        size = "\(p.pixelsWide) × \(p.pixelsHigh)"
        data = d
        image = i
    }
    /// The very bytes YouTube has, nothing pressed again.
    private func save() -> Bool {
        guard let data else { return false }
        let kind =
            data.starts(with: [0x89, 0x50])
            ? "png"
            : data.starts(with: Data("RIFF".utf8)) ? "webp" : data.starts(with: Data("GIF".utf8)) ? "gif" : "jpg"
        let name = l.name.replacing("/", with: ":")
        let at = URL.downloadsDirectory
        var u = at.appending(path: "\(name).\(kind)")
        var n = 1
        while FileManager.default.fileExists(atPath: u.path) {
            n += 1
            u = at.appending(path: "\(name) \(n).\(kind)")
        }
        do {
            try data.write(to: u)
            return true
        } catch {
            lib.notice = error.localizedDescription
            return false
        }
    }
}
private struct Zoom: NSViewRepresentable {
    var image: NSImage, close: () -> Void
    final class Middle: NSClipView {  // a picture smaller than the window stands in its middle
        override func constrainBoundsRect(_ r: NSRect) -> NSRect {
            var o = super.constrainBoundsRect(r)
            guard let d = documentView?.frame.size else { return o }
            if o.width > d.width { o.origin.x = (d.width - o.width) / 2 }
            if o.height > d.height { o.origin.y = (d.height - o.height) / 2 }
            return o
        }
    }
    final class Scroll: NSScrollView {
        var close: () -> Void = {}, fitted = false
        private var fit: CGFloat {
            guard let s = documentView?.frame.size, s.width > 0, s.height > 0 else { return 1 }
            return min(1, (bounds.width - 60) / s.width, (bounds.height - 140) / s.height)
        }
        override func layout() {
            super.layout()
            let f = fit
            guard bounds.width > 100, minMagnification != f else { return }
            let whole = !fitted || magnification <= minMagnification
            minMagnification = f
            if whole {
                magnification = f
                fitted = true
            }
        }
        override func mouseUp(with e: NSEvent) {
            guard let d = documentView else { return }
            let p = d.convert(e.locationInWindow, from: nil)
            if !d.bounds.contains(p) {
                close()
            } else if e.clickCount == 2 {
                animator().setMagnification(
                    magnification > minMagnification * 1.01 ? minMagnification : max(1, minMagnification * 2),
                    centeredAt: p)
            }
        }
    }
    func makeNSView(context: Context) -> Scroll {
        let s = Scroll()
        let v = NSImageView(image: image)
        v.frame = NSRect(origin: .zero, size: image.size)
        v.imageScaling = .scaleAxesIndependently
        s.contentView = Middle()
        s.documentView = v
        s.drawsBackground = false
        s.contentView.drawsBackground = false
        s.allowsMagnification = true
        s.maxMagnification = 8
        s.hasVerticalScroller = false
        s.close = close
        return s
    }
    func updateNSView(_: Scroll, context: Context) {}
}

/// The tabs, there with one too, so that nothing under them moves when a second comes, and the address is always at
/// hand: one strip, the chosen tab a piece of glass on it, as in Finder and Safari.
/// Drawn up or down out of the strip a tab goes to a window of its own, or into the strip of another.
struct Tabs: View {
    @Here private var lib
    // where in the tab it was taken, where in the strip the pointer is
    private struct Drag { var id: Leaf.ID, grab: CGFloat, at: CGFloat }
    @State private var drag: Drag?
    @State private var press: (id: Leaf.ID, front: Bool)?
    @GestureState private var down = false
    @State private var over: Leaf.ID?
    @State private var place = ScrollPosition()
    @State private var off: CGFloat = 0  // how far the strip is scrolled
    @State private var ghost: Ghost?
    // after a cross the tabs keep their width while the pointer is over them: the next cross comes under it, as in
    // Safari
    @State private var kept: CGFloat?
    static func width(_ wide: CGFloat, _ n: Int) -> CGFloat { max(y(140), wide / CGFloat(max(1, n))) }
    var body: some View {
        GeometryReader { g in strip(g.size.width) }.frame(height: y(28)).background(
            .quaternary.opacity(0.5), in: Capsule()
        ).clipShape(Capsule())
            .onHover { if !$0, kept != nil { withAnimation(Motion.move) { kept = nil } } }
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                lib.nav.strip.x = $0.minX
                lib.nav.strip.wide = $0.width
            }
            .padding(.horizontal, 12).frame(height: y(40)).background(.bar)
    }
    private func strip(_ wide: CGFloat) -> some View {
        let nav = lib.nav
        let all = lib.leaves.filter { $0.id != nav.out }
        let guest = nav.guest
        let n = all.count + (guest == nil ? 0 : 1)
        let w = min(kept ?? .infinity, Self.width(wide, n))
        let long = w * CGFloat(n)
        let front = lib.leaf.id
        // Drawn to the edge of a strip longer than its place, a tab takes the strip along.
        let edge: CGFloat =
            drag.map {
                long > wide + 1 ? ($0.at < 30 && off > 0 ? -1 : $0.at > wide - 30 && off < long - wide - 1 ? 1 : 0) : 0
            } ?? 0
        return ScrollView(.horizontal) {
            ZStack(alignment: .leading) {
                ForEach(Array(all.enumerated()), id: \.element.id) { i, t in
                    let held = drag?.id == t.id
                    let at = guest.map { i >= $0.at } == true ? i + 1 : i
                    let quiet = { (l: Leaf.ID) in l != front && l != over }
                    TabItem(t: t, over: over == t.id) { kept = w }
                        // The line between two tabs, of which neither is chosen or under the pointer.
                        .overlay(alignment: .leading) {
                            if i > 0, quiet(t.id), quiet(all[i - 1].id) {
                                Rectangle().fill(.separator).frame(width: 1, height: y(16))
                            }
                        }
                        .frame(width: w).contentShape(Capsule())
                        .onHover { on in
                            if on { over = t.id } else if over == t.id { over = nil }
                            lib.nav.point(.tab(ObjectIdentifier(t)), on)
                        }
                        .offset(x: held ? spot(w, long) : CGFloat(at) * w).zIndex(held ? 2 : t.id == front ? 1 : 0)
                }
                if let guest {
                    Text(guest.name).font(.system(size: y(12), weight: .medium)).lineLimit(1).padding(.horizontal, 12)
                        .frame(width: w, height: y(28)).glassEffect(.regular, in: Capsule()).offset(
                            x: CGFloat(guest.at) * w
                        ).zIndex(3).transition(.opacity)
                }
            }.animation(Motion.move, value: all.map(\.id))  // a tab that opens or closes: the others make way
                .frame(width: max(long, wide), height: y(28), alignment: .leading).contentShape(.rect).gesture(
                    pull(w, long))
        }
        // Taken away in the middle by the system, a press leaves nothing behind.
        .onChange(of: down) {
            if !down {
                press = nil
                drag = nil
                ghost?.close()
                ghost = nil
                nav.out = nil
            }
        }
        .scrollIndicators(.never).scrollDisabled(long <= wide + 1).scrollPosition($place).coordinateSpace(
            .named("strip")
        )
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.x
        } action: { _, x in
            off = x
            nav.strip.off = x
            sort(w, long)
        }
        .onChange(of: front) { if drag == nil { show(w, wide) } }
        .onChange(of: all.count) {
            if let d = drag, !lib.leaves.contains(where: { $0.id == d.id }) { drag = nil }
            show(w, wide)
        }
        .task(id: edge) {
            while edge != 0, !Task.isCancelled {
                place.scrollTo(x: min(max(0, off + edge * 10), long - wide))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    /// Where the drawn tab stands: under the pointer, and never outside the strip.
    private func spot(_ w: CGFloat, _ long: CGFloat) -> CGFloat {
        drag.map { min(max(0, $0.at + off - $0.grab), long - w) } ?? 0
    }
    /// The others make way as soon as it covers more than half of a place.
    private func sort(_ w: CGFloat, _ long: CGFloat) {
        guard lib.nav.out == nil, let d = drag, let t = lib.leaves.first(where: { $0.id == d.id }) else { return }
        let n = Int((spot(w, long) / w).rounded())
        if lib.leaves.indices.contains(n), lib.leaves[n] !== t { withAnimation(Motion.move) { lib.nav.move(t, to: n) } }
    }
    private func show(_ w: CGFloat, _ wide: CGFloat) {
        guard let i = lib.leaves.firstIndex(where: { $0 === lib.leaf }) else { return }
        let x = CGFloat(i) * w
        if x < off { place.scrollTo(x: x) } else if x + w > off + wide { place.scrollTo(x: x + w - wide) }
    }
    /// So far above or below the strip that it is meant: the tab leaves it and its neighbour's page is seen; brought
    /// back, it is a tab of the strip again.
    private func pull(out id: Leaf.ID, _ at: CGFloat) {
        guard let ghost, drag != nil, lib.leaves.count > 1, let t = lib.leaves.first(where: { $0.id == id }) else {
            return
        }
        let nav = lib.nav
        let far = at < -y(24) || at > y(28) + y(24)
        // The neighbour is shown once the page has been taken for the picture.
        if far {
            if nav.out == nil { withAnimation(Motion.move) { nav.out = id } }
            if ghost.ready, nav.leaf === t { nav.select(nav.beside(t)) }
            ghost.move(from: lib)
        } else if nav.out != nil {
            ghost.close()
            withAnimation(Motion.move) { nav.out = nil }
            nav.select(t)
        }
    }
    /// A press chooses the tab at once; on the one already chosen it opens its field when let go, as in Safari; drawn,
    /// it goes to another place.
    /// Heard by the strip, not by each tab, so that what a press changes in a tab cannot break it off.
    private func pull(_ w: CGFloat, _ long: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("strip")).updating($down) { _, d, _ in d = true }
            .onChanged { v in
                if press == nil {
                    let i = Int((v.startLocation.x + off) / w)
                    guard lib.leaves.indices.contains(i) else { return }
                    let t = lib.leaves[i]
                    press = (t.id, t === lib.leaf)
                    lib.select(t)
                }
                guard let id = press?.id else { return }
                if drag == nil, max(abs(v.translation.width), abs(v.translation.height)) > 4 {
                    kept = nil
                    if Desk.shared.several, let t = lib.leaves.first(where: { $0.id == id }) {
                        ghost = Ghost(t, of: lib)
                    }
                    lib.nav.typing = nil
                    drag = Drag(
                        id: id, grab: v.startLocation.x + off - CGFloat(lib.leaves.firstIndex { $0.id == id } ?? 0) * w,
                        at: v.location.x)
                }
                drag?.at = v.location.x
                pull(out: id, v.location.y)
                sort(w, long)
            }
            .onEnded { _ in
                if let ghost, let id = lib.nav.out, let t = lib.leaves.first(where: { $0.id == id }) {
                    drag = nil
                    self.ghost = nil
                    ghost.drop(t, from: lib)
                } else if drag != nil {
                    withAnimation(Motion.move) { drag = nil }
                } else if let press, press.front {
                    lib.nav.typing = press.id
                }
                press = nil
            }
    }
}
private struct TabItem: View {
    @Here private var lib
    var t: Leaf, over: Bool, closing: () -> Void
    @State private var long: CGFloat = 0  // the name, and the place it stands in
    @State private var wide: CGFloat = 0
    private struct Shifted: ViewModifier {
        var x: CGFloat, seen: Double
        func body(content: Content) -> some View { content.offset(x: x).opacity(seen) }
    }
    var body: some View {
        let on = t === lib.leaf
        let typing = lib.nav.typing == t.id
        let name = lib.name(t)
        let sounds = lib.sounds(t)
        HStack(spacing: 4) {
            Button("Close Tab", systemImage: "xmark") {
                if NSEvent.modifierFlags.contains(.option) {
                    lib.nav.shut(besides: t)
                } else {
                    closing()
                    lib.shut(t)
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: y(10), weight: .bold)).foregroundStyle(
                .secondary
            ).frame(width: y(20), height: y(28)).contentShape(.rect).opacity(
                lib.nav.canShut(t) && (over || typing) ? 1 : 0
            ).disabled(!lib.nav.canShut(t)).help("Close Tab")
            // Safari's address field, filmed in macOS 27.2 (2026-12-27): the words go from the middle to the edge in
            // some 0.25 s while they turn into the address, already chosen whole.
            ZStack {
                Text(name).font(.system(size: y(12), weight: on ? .medium : .regular)).lineLimit(1).foregroundStyle(
                    on ? .primary : .secondary
                ).onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    long = $0
                }
                .frame(maxWidth: .infinity, alignment: typing ? .leading : .center).opacity(typing ? 0 : 1)
                if typing {
                    TabField(t.screen).transition(
                        .modifier(
                            active: Shifted(x: max(0, (wide - long) / 2), seen: 0), identity: Shifted(x: 0, seen: 1)))
                }
            }.frame(maxWidth: .infinity).clipped().onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                wide = $0
            }.animation(Motion.move, value: typing)
            Image(systemName: "speaker.wave.2.fill").font(.system(size: y(10))).foregroundStyle(.secondary).frame(
                width: y(20)
            ).opacity(sounds ? 1 : 0).accessibilityHidden(!sounds)
        }
        .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: y(28))
        .background {
            if on {
                Color.clear.glassEffect(.regular, in: Capsule())
            } else {
                Capsule().fill(.quaternary.opacity(over ? 0.5 : 0))
            }
        }
        .overlay {
            if typing {
                Capsule().strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).transition(.opacity)
            }
        }
        .animation(Motion.hover, value: over).animation(Motion.hover, value: typing).help(typing ? "" : name)
        .contextMenu { TabMenu(t: t) }
        .accessibilityElement(children: typing ? .contain : .combine).accessibilityLabel(name).accessibilityAddTraits(
            on ? [.isButton, .isSelected] : .isButton
        )
        .accessibilityAction { if on { lib.nav.typing = t.id } else { lib.select(t) } }
    }
}
/// The tab as Safari's address field: its address stands there chosen whole, to be copied or typed over; Return opens a
/// link or searches, in this very tab.
/// AppKit's own field: SwiftUI's, put on the screen by a click, did not always get the keyboard (a test machine,
/// 2026-12-26).
struct TabField: NSViewRepresentable {
    /// The one that is open: a press anywhere but on it closes it (shell.swift).
    static weak var open: NSView?
    @Here private var lib
    var screen: Screen
    init(_ s: Screen) { screen = s }
    final class Field: NSTextField, NSTextFieldDelegate {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { TabField.open = self }
            begin()
            // Once more when the click that called it is over, if AppKit has given the keyboard away at its end. Only
            // then would be too late for ⌘T: the first letters were lost.
            DispatchQueue.main.async { [weak self] in self?.begin() }
        }
        private func begin() {
            guard let window, currentEditor() == nil else { return }
            window.makeFirstResponder(self)
            currentEditor()?.selectAll(nil)
            // a long address is seen from its beginning
            currentEditor()?.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        func control(_: NSControl, textView _: NSTextView, doCommandBy c: Selector) -> Bool {
            guard c == #selector(insertNewline(_:)) else { return false }
            let w = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let lib = Library.of(window)
            lib.nav.typing = nil
            if !w.isEmpty { lib.search(w) }
            return true
        }
        /// Told also when AppKit gives the keyboard to the same field once more: only a field that really lost it
        /// closes.
        func controlTextDidEndEditing(_: Notification) {
            DispatchQueue.main.async { [weak self] in
                if let self, let window, currentEditor() == nil { Library.of(window).nav.typing = nil }
            }
        }
    }
    func makeNSView(context: Context) -> Field {
        let f = Field(string: lib.typed(screen))
        f.delegate = f
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.placeholderString = AppFolder.site
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.setAccessibilityLabel("Address or Search")
        return f
    }
    func updateNSView(_ f: Field, context: Context) { f.font = .systemFont(ofSize: y(12)) }
}
struct TabMenu: View {
    @Here private var lib
    var t: Leaf
    var body: some View {
        if let a = lib.address(t.screen) { LinkItems(address: a) }
        LeafMenu(t: t)
        Divider()
        Button("Refresh", systemImage: "arrow.clockwise") {
            lib.select(t)
            lib.refresh(asked: true)
        }
        Button("New Tab", systemImage: "plus") { lib.nav.new() }
        Button("Duplicate Tab", systemImage: "plus.square.on.square") { lib.nav.double(t) }
        if Desk.shared.several {
            Button("Move Tab to New Window", systemImage: "macwindow.badge.plus") { Desk.shared.out(t, of: lib) }
                .disabled(lib.leaves.count < 2)
        }
        Divider()
        Button("Close Tab", systemImage: "xmark") { lib.shut(t) }.disabled(!lib.nav.canShut(t))
        Button("Close Other Tabs") { lib.nav.shut(besides: t) }.disabled(lib.leaves.count < 2)
        Button("Close Tabs to the Right") { lib.nav.shut(after: t) }.disabled(lib.leaves.last === t)
    }
}
