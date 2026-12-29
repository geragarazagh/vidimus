import SwiftUI

/// The hand says «this can be pressed», over everything in the page that can be; over what cannot it is the arrow, over
/// words to be read the bar.
/// The toolbar, the sidebar and the menus are the system's and keep its arrow. It must be seen what leads somewhere.
extension View { func hand() -> some View { pointerStyle(.link) } }

@MainActor func clip(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

/// What a right click offers on anything that leads to a page.
struct PlaceMenu: View {
    @Here private var lib
    var to: Screen, name: String
    var body: some View {
        Button("Open", systemImage: "arrow.right.circle") { lib.nav.go(to) }
        Button("Open in New Tab", systemImage: "plus.square.on.square") { lib.aside(to, name: name) }
        if let a = lib.address(to) {
            Divider()
            LinkItems(address: a)
        }
    }
}
/// The system's Share, at the pointer. (SwiftUI's ShareLink hung it in the middle of the whole strip of tabs.) Shown
/// once the menu it was chosen in is gone.
@MainActor func share(_ u: URL) {
    DispatchQueue.main.async {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow, let v = w.contentView else { return }
        w.makeFirstResponder(nil)
        let p = v.convert(w.mouseLocationOutsideOfEventStream, from: nil)
        let k = NSSharingServicePicker(items: [u])
        k.delegate = Shared.one
        k.show(relativeTo: NSRect(x: p.x, y: p.y, width: 1, height: 1), of: v, preferredEdge: .minY)
    }
}
/// When it is closed the keyboard goes back to the window, else the first button of the toolbar stands ringed.
@MainActor private final class Shared: NSObject, @preconcurrency NSSharingServicePickerDelegate {
    static let one = Shared()
    func sharingServicePicker(_: NSSharingServicePicker, didChoose _: NSSharingService?) {
        for t in [0.0, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                if let w = NSApp.mainWindow, !(w.firstResponder is NSText) { w.makeFirstResponder(nil) }
            }
        }
    }  // at once, and after the panel has faded
}
/// What is done with a link, wherever one is at hand: copied, or given to another app or person by the system's own
/// Share.
struct LinkItems: View {
    // now: the same with the second the video stands at, read when it is pressed
    var address: String, now: (() -> String)? = nil
    var body: some View {
        Button("Copy Link", systemImage: "link") { clip(address) }
        if let now { Button("Copy Link at Current Time", systemImage: "clock.arrow.circlepath") { clip(now()) } }
        if let u = URL(string: address) { Button("Share…", systemImage: "square.and.arrow.up") { share(u) } }
    }
}

/// Words to be read and chosen from, with their links: AppKit's own text, for the hand over a link, the menu of text
/// (textmenu.swift) and
/// «Copy Link» in it. SwiftUI's selectable text shows the bar over a link as over any word.
struct Words: NSViewRepresentable {
    var text: String, size: CGFloat, weight = NSFont.Weight.regular, tint = NSColor.labelColor
    var lines = 0  // 0: all of them
    var lead: CGFloat? = nil  // the height of a line, where it is not the font's own
    @MainActor static var ink = NSColor.systemRed  // of a link: red in Vidimus and Canticum; an app may say another

    final class Read: NSTextView, NSTextViewDelegate {
        func textView(_: NSTextView, clickedOnLink l: Any, at _: Int) -> Bool {
            guard let u = l as? URL else { return false }
            Library.of(window).follow(u, aside: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            return true
        }
        private func link(at e: NSEvent) -> URL? {
            guard let m = layoutManager, let c = textContainer, let s = textStorage, s.length > 0 else { return nil }
            let p = convert(e.locationInWindow, from: nil)
            let g = m.glyphIndex(for: p, in: c)
            guard
                m.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: c).insetBy(dx: -1, dy: -1).contains(
                    p)
            else { return nil }
            return s.attribute(.link, at: m.characterIndexForGlyph(at: g), effectiveRange: nil) as? URL
        }
        private var under: URL?
        @objc private func open(_: Any?) { if let under { Library.of(window).follow(under, aside: false) } }
        @objc private func openAside(_: Any?) { if let under { Library.of(window).follow(under, aside: true) } }
        @objc private func copyLink(_: Any?) { if let under { clip(Library.of(window).address(under)) } }
        override func menu(for e: NSEvent) -> NSMenu? {
            under = link(at: e)
            var own: [NSMenuItem] = []
            if let under {
                func item(_ t: String, _ a: Selector) -> NSMenuItem {
                    let i = NSMenuItem(title: t, action: a, keyEquivalent: "")
                    i.target = self
                    return i
                }
                own = [item("Open Link", #selector(open(_:)))]
                if Library.of(window).leads(under) {
                    own.append(item("Open Link in New Tab", #selector(openAside(_:))))
                }
                own += [item("Copy Link", #selector(copyLink(_:))), .separator()]
            }
            let m = TextMenu.menu(for: self, e, own: own, canPaste: false) { super.menu(for: $0) }
            // Summarize and Writing Tools are for a text one writes: here nothing can be rewritten.
            m?.automaticallyInsertsWritingToolsItems = false
            // AppKit has its own two for a link, at the very end; ours stand first and know the times in a video.
            if under != nil, let m {
                for it in m.items where ["Open Link", "Copy Link"].contains(it.title) && it.target !== self {
                    m.removeItem(it)
                }
                for i in m.items.indices.reversed()
                where m.items[i].isSeparatorItem && (i == m.items.count - 1 || m.items[i + 1].isSeparatorItem) {
                    m.removeItem(at: i)
                }
            }
            return m
        }
    }

    private func dressed() -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: tint,
        ]
        if let lead {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = lead
            p.maximumLineHeight = lead
            a[.paragraphStyle] = p
        }
        let s = NSMutableAttributedString(string: text, attributes: a)
        for (r, u) in links(in: text) { s.addAttribute(.link, value: u, range: r) }
        return s
    }
    /// How high so many lines are, and whether there are more. Laid out as the view does it, and remembered: a page
    /// asks for it many times.
    @MainActor private static var known: [String: (CGFloat, Bool)] = [:]
    func measure(_ width: CGFloat) -> (high: CGFloat, more: Bool) {
        let key = "\(width.rounded()) \(size) \(lines) \(weight.rawValue) \(lead ?? 0) \(text)"
        if let k = Self.known[key] { return k }
        let s = NSTextStorage(attributedString: dressed())
        let m = NSLayoutManager()
        let c = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        c.lineFragmentPadding = 0
        m.addTextContainer(c)
        s.addLayoutManager(m)
        m.ensureLayout(for: c)
        var n = 0
        var high: CGFloat = 0
        m.enumerateLineFragments(forGlyphRange: m.glyphRange(for: c)) { r, _, _, _, _ in
            n += 1
            if lines == 0 || n <= lines { high = r.maxY }
        }
        if m.extraLineFragmentTextContainer != nil {
            n += 1
            if lines == 0 || n <= lines { high = m.extraLineFragmentRect.maxY }
        }
        let out = (high.rounded(.up), lines > 0 && n > lines)
        if Self.known.count > 2000 { Self.known = [:] }
        Self.known[key] = out
        return out
    }
    func makeNSView(context: Context) -> Read {
        let v = Read(usingTextLayoutManager: false)
        v.isEditable = false
        v.drawsBackground = false
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.lineBreakMode = .byTruncatingTail
        v.isVerticallyResizable = false
        v.writingToolsBehavior = .none
        v.delegate = v
        v.linkTextAttributes = [.foregroundColor: Self.ink, .cursor: NSCursor.pointingHand]
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }
    func updateNSView(_ v: Read, context: Context) {
        if v.textContainer?.maximumNumberOfLines != lines {
            v.textContainer?.maximumNumberOfLines = lines
            v.setSelectedRange(NSRange(location: 0, length: 0))
        }
        let n = dressed()
        if v.textStorage?.isEqual(to: n) != true {
            v.textStorage?.setAttributedString(n)
            v.window?.invalidateCursorRects(for: v)
        }
    }
    func sizeThatFits(_ size: ProposedViewSize, nsView: Read, context: Context) -> CGSize? {
        guard let w = size.width, w > 0, w < 1e5 else { return nil }
        return CGSize(width: w, height: measure(w).high)
    }
}
/// What an author tells of a video, a channel or an artist: always whole, with no button.
struct Telling: View {
    var text: String, tint = NSColor.labelColor, lead: CGFloat? = nil
    var body: some View {
        Words(text: text.trimmingCharacters(in: .whitespacesAndNewlines), size: z(13), tint: tint, lead: lead).frame(
            maxWidth: .infinity, alignment: .leading)
    }
}
/// A comment: so many lines, and «More» exactly when there are more; opened, it folds again. Folded, the empty lines
/// are left out, or they would take the place of the words.
struct Folded: View {
    var text: String, size: CGFloat, lines = 8
    @State private var open = false
    @State private var width: CGFloat = 0
    var body: some View {
        let w = Words(
            text: open ? text : text.replacing(#/\n\s*\n/#, with: "\n"), size: z(size), lines: open ? 0 : lines)
        VStack(alignment: .leading, spacing: 4) {
            w.frame(maxWidth: .infinity, alignment: .leading).onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            if open || (width > 0 && w.measure(width).more) {
                Button(open ? "Less" : "More") { withAnimation(Motion.move) { open.toggle() } }.buttonStyle(.plain)
                    .font(.system(size: z(size - 1), weight: .semibold)).foregroundStyle(.secondary).frame(
                        height: z(16)
                    ).hand()
            }
        }
    }
}
