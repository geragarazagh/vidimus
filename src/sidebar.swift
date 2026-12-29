import SwiftUI

/// The names of the sidebar's rows: what is hidden, what is open and what is being named is kept under them.
enum Key {
    static func key(_ p: Person, _ x: Part) -> String { p.id + " " + x.rawValue }
    static func key(_ p: Person, _ l: YouTube.List) -> String { p.id + " " + l.id }
    static func key(_ p: Person, _ d: Deck) -> String { p.id + " " + d.id }
    static func new(_ p: Person) -> String { p.id + " new" }
}
extension Part {
    var icon: String {
        switch self {
        case .home: "house"
        case .shorts: "bolt"
        case .history: "clock.arrow.circlepath"
        case .notifications: "bell"
        case .subscriptions: "play.square.stack"
        case .playlists: "list.and.film"
        }
    }
}
/// The rows an account may have, in their order; a row stands there while there is something in it. Watch Later and
/// Liked always stand: they are where one saves to, and a queue that empties must not make the others jump.
struct Spot: Identifiable {
    var id: String, name: String, icon: String, to: Screen
    @MainActor static func all(_ p: Person) -> [Spot] {
        let h = Store.shared.has[p] ?? Has()
        func part(_ x: Part, _ on: Bool) -> [Spot] {
            on ? [Spot(id: Key.key(p, x), name: x.name, icon: x.icon, to: .part(p, x))] : []
        }
        return part(.home, h.home) + part(.shorts, h.shorts)
            + [
                Spot(id: Key.key(p, .later), name: "Watch Later", icon: "clock", to: .list(p, .later)),
                Spot(id: Key.key(p, .liked), name: "Liked", icon: "hand.thumbsup", to: .list(p, .liked)),
            ]
            + part(.history, h.history) + part(.notifications, h.bell != nil) + part(.subscriptions, !h.follows.isEmpty)
            + part(.playlists, !h.decks.isEmpty || Library.front.naming == Key.new(p))
    }
}

/// A row chosen in the sidebar. A channel may be followed by two accounts, and the one under which it is pressed acts.
enum Pick: Hashable {
    case screen(Screen)
    case followed(Person, String)
}

/// The accounts one under another, as the mailboxes in Mail: nobody switches between them. With one account its name
/// says nothing.
struct Sidebar: View {
    var body: some View {
        let store = Store.shared
        ForEach(store.people, id: \.id) { c in
            Section {
                Rows(p: Person(c.id))
            } header: {
                if store.people.count > 1 { Text(c.name).font(.system(size: y(11), weight: .semibold)) }
            }
        }
        // They are this Mac's, no account's.
        if !Shelf.shared.saved.isEmpty || !Shelf.shared.under.isEmpty {
            Section {
                SideRow(
                    name: "Downloads", icon: "arrow.down.circle", to: .downloads,
                    count: Text("\(Shelf.shared.saved.count)")
                ).tag(Pick.screen(.downloads))
            }
        }
    }
    private struct Rows: View {
        @Here private var lib
        var p: Person
        var body: some View {
            let store = Store.shared
            let h = store.has[p] ?? Has()
            ForEach(Spot.all(p).filter { !store.hidden.contains($0.id) }) { r in
                switch r.to {
                case .part(_, .subscriptions):
                    DisclosureGroup(isExpanded: open(r.id)) {
                        ForEach(h.follows) { c in FollowRow(c: c, p: p).tag(Pick.followed(p, c.id)) }
                    } label: {
                        SideRow(
                            name: r.name, icon: r.icon, to: r.to, key: r.id,
                            fresh: !store.open.contains(r.id) && h.follows.contains(where: \.fresh)
                        ).tag(Pick.screen(r.to))
                    }
                case .part(_, .playlists):
                    DisclosureGroup(isExpanded: open(r.id)) {
                        if lib.naming == Key.new(p) { NameField(was: "") }
                        ForEach(h.decks.filter { !store.hidden.contains(Key.key(p, $0)) }) { d in
                            DeckLine(d: d, p: p).tag(Pick.screen(.list(p, .other(d.id))))
                        }
                    } label: {
                        SideRow(name: r.name, icon: r.icon, to: r.to, key: r.id) {
                            Button("New Playlist", systemImage: "plus") { lib.newDeck(p) }
                        }.tag(Pick.screen(r.to))
                    }
                case .part(_, .history):
                    SideRow(name: r.name, icon: r.icon, to: r.to, key: r.id) { PastMenu(p: p) }.tag(Pick.screen(r.to))
                case .part(_, .notifications):
                    let n = h.bell ?? 0
                    SideRow(name: r.name, icon: r.icon, to: r.to, key: r.id, count: n > 0 ? Text("\(n)") : nil).tag(
                        Pick.screen(r.to))
                case .list(_, .later):
                    SideRow(name: r.name, icon: r.icon, to: r.to, key: r.id, count: count).takes { lib.later($0, p) }
                        .tag(Pick.screen(r.to))
                default: SideRow(name: r.name, icon: r.icon, to: r.to, key: r.id).tag(Pick.screen(r.to))
                }
            }
        }
        private func open(_ k: String) -> Binding<Bool> {
            let s = Store.shared
            return Binding(get: { s.open.contains(k) }, set: { if $0 { s.open.insert(k) } else { s.open.remove(k) } })
        }
        /// «100+»: the first page is a hundred, how many follow YouTube does not say.
        private var count: Text? {
            guard lib.signed.contains(p) else { return nil }
            let f = lib.feed(.list(p, .later))
            return f.items.isEmpty ? nil : Text("\(f.items.count)\(f.next == nil ? "" : "+")")
        }
    }
}
/// A row; the middle button and ⌘ open it in a tab.
struct SideRow<M: View>: View {
    @Here private var lib
    // fresh: something new inside the closed folder
    var name: String, icon: String, to: Screen, key: String?, count: Text?, fresh: Bool
    @ViewBuilder var menu: M
    init(
        name: String, icon: String, to: Screen, key: String? = nil, count: Text? = nil, fresh: Bool = false,
        @ViewBuilder menu: () -> M = { EmptyView() }
    ) {
        self.name = name
        self.icon = icon
        self.to = to
        self.key = key
        self.count = count
        self.fresh = fresh
        self.menu = menu()
    }
    var body: some View {
        HStack(spacing: y(7)) {
            Image(systemName: icon).foregroundStyle(red).frame(width: y(18))
            Text(name)
            if fresh {
                Spacer(minLength: 0)
                Dot()
            }
        }.font(.system(size: y(13))).padding(.vertical, max(0, y(13) - 13)).frame(
            maxWidth: .infinity, alignment: .leading
        ).contentShape(.rect)
            .onHover { lib.nav.point(.screen(to, name), $0) }
            .contextMenu {
                Button("Open in New Tab", systemImage: "plus.square.on.square") { lib.aside(to, name: name) }
                menu
                if let key {
                    Divider()
                    Hide(key: key)
                }
            }
            // An empty one too: a row of a sidebar without a badge keeps the system's size of letters whatever is asked
            // of it (macOS 27.2).
            .badge(count)
    }
}
/// It comes back by View, Show in Sidebar.
private struct Hide: View {
    var key: String
    var body: some View {
        Button("Hide from Sidebar", systemImage: "eye.slash") {
            withAnimation(Motion.move) { _ = Store.shared.hidden.insert(key) }
        }
    }
}
struct PastMenu: View {
    @Here private var lib
    var p: Person
    var body: some View {
        let on = Store.shared.has[p]?.records == true
        Button(on ? "Pause Watch History" : "Turn On Watch History", systemImage: on ? "pause.circle" : "play.circle") {
            Store.shared.pastTurn(p)
        }
        Button("Clear Watch History…", systemImage: "trash") { lib.doomed = .past(p) }
    }
}
private struct Dot: View {
    var body: some View { Circle().fill(red).frame(width: y(6), height: y(6)).accessibilityLabel("New") }
}
private struct FollowRow: View {
    @Here private var lib
    var c: Has.Channel, p: Person
    private func act() { if p != lib.active { lib.hand(to: p) } }
    var body: some View {
        HStack(spacing: y(8)) {
            Picture(face: c.art).frame(width: y(20), height: y(20)).clipShape(Circle())
            Text(c.name).lineLimit(1)
            Spacer(minLength: 0)
            if c.fresh { Dot() }
        }.font(.system(size: y(13))).badge(nil as Text?).contentShape(.rect).help(c.name).onHover {
            lib.nav.point(.screen(.channel(c.id), c.name), $0)
        }
        .contextMenu {
            // Under the account in whose list it stands.
            Button("Open", systemImage: "arrow.right.circle") {
                act()
                lib.go(.channel(c.id))
            }
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                act()
                lib.aside(.channel(c.id), name: c.name)
            }
            if let a = lib.address(.channel(c.id)) {
                Divider()
                LinkItems(address: a)
            }
            Divider()
            Button("Unsubscribe", systemImage: "person.crop.circle.badge.minus") {
                Store.shared.follow(c.id, c.name, c.art, false, key: nil, p)
            }
        }
    }
}
private struct DeckLine: View {
    @Here private var lib
    var d: Deck, p: Person
    var body: some View {
        let to = Screen.list(p, .other(d.id))
        Group {
            if lib.naming == Key.key(p, d) {
                NameField(was: d.name)
            } else {
                Text(d.name).lineLimit(1).padding(.leading, y(12)).help(d.name)
            }
        }
        .font(.system(size: y(13))).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).onHover {
            lib.nav.point(.screen(to, d.name), $0)
        }
        .badge(nil as Text?).takes(d.mine ? { lib.add($0, to: d, p) } : nil)
        .contextMenu {
            PlaceMenu(to: to, name: d.name)
            Divider()
            Button("Download Playlist…", systemImage: "arrow.down.circle") { DownloadWindow.show(Ordering(d, to), lib) }
            DeckEdits(d: d, p: p)
            Divider()
            Hide(key: Key.key(p, d))
        }
    }
}
/// What may be done with a playlist of one's own.
struct DeckEdits: View {
    @Here private var lib
    var d: Deck, p: Person
    var body: some View {
        if d.mine {
            Divider()
            Button("Rename", systemImage: "pencil") { lib.name(Key.key(p, d), p) }
            Button("Delete…", systemImage: "trash") { lib.doomed = .deck(d, p) }
        }
    }
}

// MARK: videos drawn by the mouse

/// Drawn out of a list a video is a link for other apps; for this one it is the video itself, or all the marked ones.
/// Its type is declared in Info.plist: one macOS does not know is taken by nobody.
enum Drawn { static let kind = "com.geragaraza.vidimus.video" }
extension View {
    func drawn(_ v: Video, _ lib: Library) -> some View {
        onDrag {
            lib.drawn = lib.picked.contains(v.id) ? lib.marked : [v]
            let p = NSItemProvider(object: URL(string: "https://youtu.be/\(v.id)")! as NSURL)
            p.registerDataRepresentation(forTypeIdentifier: Drawn.kind, visibility: .ownProcess) {
                $0(Data([1]), nil)
                return nil
            }
            return p
        } preview: {
            Thumb(video: v).frame(width: 180)
        }
    }
    func takes(_ f: (([Video]) -> Void)?) -> some View { modifier(Takes(f: f)) }
}
/// Videos let go over a row of the sidebar go into it.
private struct Takes: ViewModifier {
    var f: (([Video]) -> Void)?
    @State private var over = false
    func body(content: Content) -> some View {
        if let f {
            content.background {
                if over {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(red.opacity(0.35)).padding(
                        .horizontal, -6
                    ).padding(.vertical, -4)
                }
            }
            .onDrop(of: [Drawn.kind], isTargeted: $over) { _ in
                guard let v = Library.all.first(where: { !$0.drawn.isEmpty })?.drawn else { return false }
                Library.all.forEach { $0.drawn = [] }
                f(v)
                return true
            }
        } else {
            content
        }
    }
}
/// Between the rows of a list that may be put in order by hand: a line shows where they will stand.
struct Between: ViewModifier {
    @Here private var lib
    var v: Video
    @State private var edge: VerticalEdge?
    @State private var high: CGFloat = 1
    func body(content: Content) -> some View {
        if lib.ordered != nil {
            content.onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                high = $0
            }
            .overlay(alignment: edge == .bottom ? .bottom : .top) {
                if edge != nil {
                    Capsule().fill(red).frame(height: 3).offset(y: edge == .bottom ? 3.5 : -3.5).allowsHitTesting(false)
                }
            }
            .onDrop(of: [Drawn.kind], delegate: Drop(lib: lib, v: v, high: high, edge: $edge))
        } else {
            content
        }
    }
    private struct Drop: DropDelegate {
        var lib: Library, v: Video, high: CGFloat
        @Binding var edge: VerticalEdge?
        func validateDrop(info: DropInfo) -> Bool { !lib.drawn.isEmpty }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            let e: VerticalEdge = info.location.y < high / 2 ? .top : .bottom
            if edge != e { edge = e }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { edge = nil }
        func performDrop(info: DropInfo) -> Bool {
            let ids = lib.drawn.map(\.id)
            let all = lib.listed.map(\.id)
            let e = edge
            lib.drawn = []
            edge = nil
            guard let i = all.firstIndex(of: v.id) else { return false }
            // What is drawn itself is no neighbour.
            let next = all[(e == .top ? i : i + 1)...].first { !ids.contains($0) }
            lib.move(ids, before: next)
            return true
        }
    }
}
