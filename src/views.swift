import ImageIO
import SwiftUI

/// Pictures from YouTube, cut to the size they are shown at.
@MainActor final class Pictures {
    static let shared = Pictures()
    private let kept: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 600
        return c
    }()
    private let net: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = nil
        c.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 200_000_000, directory: Session.folder.appending(path: "covers"))
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()
    /// Without a connection the one from the disk will do, however old.
    private func ask(_ u: URL) async throws -> (Data, URLResponse) {
        do { return try await net.data(from: u) } catch {
            return try await net.data(for: URLRequest(url: u, cachePolicy: .returnCacheDataDontLoad))
        }
    }
    func ready(_ key: String) -> NSImage? { kept.object(forKey: key as NSString) }
    /// An account's own picture.
    func face(_ u: String) -> NSImage? { ready(u) }
    func load(face u: String) async -> NSImage? { await load([u], u, 176) }
    /// The first of the addresses that has a picture: an old video has no big one.
    func load(_ urls: [String], _ key: String, _ px: Int) async -> NSImage? {
        for s in urls {
            guard let u = URL(string: s), let (d, r) = try? await ask(u), (r as? HTTPURLResponse)?.statusCode == 200
            else { continue }
            let made = await Task.detached { () -> CGImage? in
                guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(
                    src, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary)
            }.value
            if let made {
                let i = NSImage(cgImage: made, size: .zero)
                kept.setObject(i, forKey: key as NSString)
                return i
            }
        }
        return nil
    }
}
struct Picture: View {
    let urls: [String], key: String, px: Int
    private var small: String?
    @State private var image: NSImage? = nil
    init(video id: String) {
        urls = ["hq720", "mqdefault"].map { "https://i.ytimg.com/vi/\(id)/\($0).jpg" }
        key = id
        px = 800
    }
    /// As large as it was made; the one of the lists stands in its place until it has come.
    init(cover id: String) {
        urls = ["maxresdefault", "hq720", "mqdefault"].map { "https://i.ytimg.com/vi/\(id)/\($0).jpg" }
        key = id + " cover"
        px = 2560
        small = id
    }
    /// The frame a Short itself is shown by; the wide cover is a cut of it.
    init(short id: String) {
        urls = ["oardefault", "frame0", "hq720"].map { "https://i.ytimg.com/vi/\(id)/\($0).jpg" }
        key = id + " short"
        px = 900
    }
    init(wide u: String) {
        urls = [u]
        key = u
        px = 2560
    }
    init(face u: String?) {
        urls = u.map { [$0] } ?? []
        key = u ?? ""
        px = 176
    }
    var body: some View {
        Group {
            if let i = image ?? Pictures.shared.ready(key) ?? small.flatMap(Pictures.shared.ready) {
                Image(nsImage: i).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: key) {
            image = Pictures.shared.ready(key)
            if image == nil, !urls.isEmpty { image = await Pictures.shared.load(urls, key, px) }
        }
        .accessibilityHidden(true)
    }
}
struct Face: View {
    var url: String?
    var side: CGFloat
    var body: some View { Picture(face: url).frame(width: z(side), height: z(side)).clipShape(Circle()) }
}

let red = Color(nsColor: .systemRed)

struct Thumb: View {
    var video: Video
    var body: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay { Picture(video: video.id) }
            // How much of it was watched, as at YouTube.
            .overlay(alignment: .bottom) {
                if let s = video.seen {
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.45)
                        GeometryReader { g in red.frame(width: g.size.width * max(0.02, s)) }
                    }.frame(height: 4).accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if video.live || !video.length.isEmpty {
                    Text(video.live ? "Live" : video.length).font(
                        .system(size: z(11), weight: .semibold).monospacedDigit()
                    ).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(
                            video.live ? AnyShapeStyle(red) : AnyShapeStyle(.black.opacity(0.72)),
                            in: RoundedRectangle(cornerRadius: 4)
                        ).padding(6)
                }
            }
    }
}

/// What a click, a pointer and a right click do, the same in every list.
struct Touch: ViewModifier {
    @Here fileprivate var lib
    var video: Video, marks = true  // beside an open video nothing is marked
    var alone = false  // recommended: it belongs to no list
    @Binding var over: Bool
    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).hand()
            .onTapGesture {
                let m = NSApp.currentEvent?.modifierFlags ?? []
                if marks, m.contains(.shift) {
                    lib.pick(upTo: video)
                } else if m.contains(.command) {
                    if marks, !lib.picked.isEmpty { lib.pick(video) } else { aside() }
                } else {
                    open()
                }
            }
            .onHover { on in
                withAnimation(Motion.hover) { over = on }
                if alone {
                    lib.nav.point(.screen(.watch(video, from: nil), video.title), on)
                } else {
                    lib.point(video, marks: marks, on)
                }
            }
            // A pointer resting on a video makes it ready; one passing by does not.
            .task(id: over) {
                if over {
                    try? await Task.sleep(for: .milliseconds(120))
                    if !Task.isCancelled { lib.player.prepare(video) }
                }
            }
            .contextMenu { VideoMenu(video: video, alone: alone) }
            .accessibilityElement(children: .combine).accessibilityLabel(
                [video.title, video.channel, video.live ? "Live" : video.length, video.info].filter { !$0.isEmpty }
                    .joined(separator: ", ")
            ).accessibilityAddTraits(.isButton).accessibilityAction { open() }.accessibilityActions {
                if marks { Button("Select") { lib.pick(video) } }
            }
    }
}
extension Touch {
    fileprivate func open() { if alone { lib.go(.watch(video, from: nil)) } else { lib.watch(video) } }
    fileprivate func aside() {
        if alone { lib.aside(.watch(video, from: nil), name: video.title) } else { lib.aside(video) }
    }
}
struct VideoMenu: View {
    @Here private var lib
    var video: Video, tab = false  // on a tab: about its video alone, and nothing that opens it
    var film = false  // on the picture itself: its links alone, the rest are buttons under it
    var alone = false  // recommended: it belongs to no list
    var body: some View {
        if film {
            LinkItems(
                address: "https://youtu.be/\(video.id)",
                now: lib.player.live ? nil : { "https://youtu.be/\(video.id)?t=\(Int(lib.player.place.seconds))" })
            if lib.player.shrinks {
                Divider()
                Button(
                    lib.player.small ? "Exit Picture in Picture" : "Enter Picture in Picture",
                    systemImage: lib.player.small ? "pip.exit" : "pip.enter"
                ) { lib.player.shrink() }
            }
        } else {
            full
        }
    }
    @ViewBuilder private var full: some View {
        // A right click on one of the marked videos is about all of them.
        let many = !tab && lib.picked.contains(video.id) && lib.picked.count > 1 ? lib.marked : [video]
        let one = many.count == 1
        let n = one ? "" : "\(many.count) "
        let shelf = Shelf.shared
        let late = many.allSatisfy { lib.holds(.later, $0.id) }
        let gone = many.filter { !$0.live }
        let coming = many.filter { shelf.way($0.id) != nil }
        if one, !tab {
            if lib.watching?.video.id != video.id {
                Button("Open", systemImage: "play") { alone ? lib.go(.watch(video, from: nil)) : lib.watch(video) }
            }
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                alone ? lib.aside(.watch(video, from: nil), name: video.title) : lib.aside(video)
            }
            Divider()
        }
        // A like is given while watching: in a list nobody looks for it.
        if one, lib.watching?.video.id == video.id {
            Button(lib.liked(video.id) ? "Remove Like" : "Like", systemImage: "hand.thumbsup") { lib.like(video) }
            Button(lib.disliked(video.id) ? "Remove Dislike" : "Dislike", systemImage: "hand.thumbsdown") {
                lib.dislike(video)
            }
        }
        Button(late ? "Remove \(n)from Watch Later" : "Add \(n)to Watch Later", systemImage: "clock") {
            lib.later(many, !late)
        }
        AddMenu(videos: many)
        if !coming.isEmpty {
            Button("Stop Download", systemImage: "stop.circle") {
                coming.compactMap { shelf.way($0.id) }.forEach(shelf.cancel)
            }
        }
        if !gone.isEmpty {
            Button(one ? "Download…" : "Download \(gone.count)…", systemImage: "arrow.down.circle") {
                DownloadWindow.show(Ordering(gone), lib)
            }
        }
        if one, let u = shelf.file(video.id) {
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        }
        Divider()
        if one, !tab, let c = video.channelID, lib.screen != .channel(c) {
            Button("Go to Channel", systemImage: "person.crop.rectangle") { lib.go(.channel(c)) }
        }
        if !one {
            Button("Copy \(many.count) Links", systemImage: "link") { lib.copy(many) }
        } else if !tab {
            LinkItems(address: "https://youtu.be/\(video.id)")
        }
        Button(one ? "Save as Markdown" : "Save \(many.count) as Markdown", systemImage: "doc.text") {
            lib.markdown(many)
        }
        if !tab { here(many) }
        if one, shelf.file(video.id) != nil {
            Divider()
            Button("Move to Trash", systemImage: "trash") { shelf.remove(video.id, lib.undo) }
        } else if !one, lib.screen == .downloads, lib.canRemove(many) {
            Divider()
            Button("Move \(many.count) to Trash", systemImage: "trash") { lib.remove(many) }
        }
    }
}

extension VideoMenu {
    /// What belongs to the list it stands in.
    @ViewBuilder fileprivate func here(_ many: [Video]) -> some View {
        let n = many.count == 1 ? "" : "\(many.count) "
        if let (l, _) = lib.ordered, lib.feed(lib.screen).items.count > 1 {
            Divider()
            Button("Move \(n)to Top", systemImage: "arrow.up.to.line") {
                lib.move(many.map(\.id), before: lib.listed.first { i in !many.contains { $0.id == i.id } }?.id)
            }
            if lib.feed(lib.screen).next == nil {
                Button("Move \(n)to Bottom", systemImage: "arrow.down.to.line") {
                    lib.move(many.map(\.id), before: nil)
                }
            }
            if case .other = l { Button("Remove \(n)from Playlist", systemImage: "xmark") { lib.remove(many) } }
        }
        if case .part(_, let part) = lib.screen {
            let note = lib.feed(lib.screen).notes[video.id]
            if part == .history {
                Divider()
                Button("Remove \(n)from Watch History", systemImage: "xmark") { lib.remove(many) }
            } else if many.count == 1, note?.hide != nil || note?.mute != nil {
                Divider()
                if note?.hide != nil {
                    Button("Not Interested", systemImage: "eye.slash") { lib.send(away: video, .video) }
                }
                if note?.mute != nil {
                    Button("Don’t Recommend Channel", systemImage: "minus.circle") { lib.send(away: video, .channel) }
                }
            }
        }
    }
}
/// The account's own playlists, for one video or many.
struct AddMenu: View {
    @Here private var lib
    var videos: [Video]
    var body: some View {
        if lib.acting != nil {
            Menu("Add to Playlist", systemImage: "text.badge.plus") {
                let all = lib.decks
                ForEach(all) { d in Button(d.name) { lib.add(videos, to: d) } }
                if !all.isEmpty { Divider() }
                Button("New Playlist", systemImage: "plus") { lib.newDeck(with: videos) }
            }
        }
    }
}

/// What a tab's menu has besides its link: what the buttons under its video do.
struct LeafMenu: View {
    var t: Leaf
    var body: some View {
        if case .watch(let v, _) = t.screen, case let v = t.own.watching?.video ?? v, !v.title.isEmpty {
            Divider()
            VideoMenu(video: v, tab: true)
        }
    }
}

/// Works for some seconds, then ticks when the file is on the clipboard.
struct MarkdownTool: View {
    @Here private var lib
    var video: Video
    @State private var mine = false
    var body: some View {
        Tool(name: "Save as Markdown", icon: mine && lib.ticked ? "checkmark" : "doc.text", busy: lib.making(video.id))
        {
            mine = true
            lib.markdown([video])
        }.onChange(of: lib.ticked) { if !lib.ticked { mine = false } }
    }
}
/// A channel's name in a list is a link of its own.
struct ChannelName: View {
    @Here private var lib
    var video: Video
    @Binding var row: Bool  // the pointer is over the row it stands in
    var body: some View {
        Way(name: video.channel, to: video.channelID.map { .channel($0) }, help: "Go to Channel") {
            if row { lib.point(video, true) }
        }.font(.system(size: z(13)))
    }
}
/// A press opens the window that asks what is to be taken (one Download, and it always asks); what is on its way it
/// stops, what is here it shows.
struct DownloadTool: View {
    @Here private var lib
    @Environment(\.part) private var part
    var video: Video
    @State private var over = false
    var body: some View {
        let s = Shelf.shared
        let state = s.state(video.id)
        let n = KeepSign.name(state)
        Button {
            if let u = s.file(video.id), s.way(video.id) == nil {
                NSWorkspace.shared.activateFileViewerSelecting([u])
            } else if state == .no {
                DownloadWindow.show(Ordering([video]), lib)
            } else {
                s.toggle(video)
            }
        } label: {
            KeepSign(state: state).foregroundStyle(over ? .primary : .secondary).scaleEffect(part).frame(
                width: z(34) * part, height: z(34) * part
            ).contentShape(.rect)
        }
        .buttonStyle(Lit(over: over)).hand().onHover { over = $0 }.help(n).accessibilityLabel(n)
    }
}

struct Row: View {
    @Here private var lib
    var video: Video, remove: (() -> Void)?
    @Environment(\.room) private var room
    @State private var over = false
    /// With big letters in a small window the buttons have no place beside the words: they get a line of their own
    /// under them.
    static func close(_ room: CGFloat) -> Bool { room < z(620) }
    static func cover(_ room: CGFloat) -> CGFloat { min(z(232), room * 0.36) }
    var body: some View {
        let on = lib.picked.contains(video.id)
        let close = Self.close(room)
        HStack(alignment: .top, spacing: 16) {
            Thumb(video: video).frame(width: Self.cover(room))
            VStack(alignment: .leading, spacing: 5) {
                Text(video.title).font(.system(size: z(16), weight: .semibold)).lineLimit(2).help(video.title)
                if !video.channel.isEmpty { ChannelName(video: video, row: $over) }
                // Of a saved file «3 weeks ago» was true only on the day it was saved.
                if lib.screen == .downloads {
                    FileFacts(key: video.id)
                    FileTongues(key: video.id)
                } else {
                    Text(video.info).font(.system(size: z(13))).foregroundStyle(.secondary).lineLimit(1)
                }
                if close { tools.frame(height: z(34)).padding(.leading, -8) }
            }.padding(.top, 4)
            Spacer(minLength: close ? 0 : z(150))
        }
        .padding(10)
        .background(
            on
                ? AnyShapeStyle(red.opacity(0.18))
                : over ? AnyShapeStyle(.quaternary.opacity(0.55)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay { if on { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(red, lineWidth: 2) } }
        .modifier(Touch(video: video, over: $over)).drawn(video, lib).modifier(Between(v: video)).modifier(
            Seen(id: video.id)
        )
        .overlay(alignment: .trailing) { if !close { tools.padding(.trailing, 14) } }
    }
    private var tools: some View {
        HStack(spacing: 2) {
            if !over, Shelf.shared.way(video.id) != nil { DownloadTool(video: video) }
            if over {
                Group {
                    if lib.screen == .downloads {
                    } else if let remove {
                        Tool(name: removes, icon: "xmark", act: remove)
                    } else {
                        Tool(
                            name: lib.holds(.later, video.id) ? "Remove from Watch Later" : "Watch Later",
                            icon: lib.holds(.later, video.id) ? "clock.badge.checkmark" : "clock",
                            on: lib.holds(.later, video.id)
                        ) { lib.later(video) }
                    }
                    if !video.live { DownloadTool(video: video) }
                    if lib.screen == .downloads {
                        Tool(name: "Move to Trash", icon: "trash") { remove?() }.opacity(remove == nil ? 0 : 1)
                            .disabled(remove == nil)
                    }
                }.transition(.opacity)
            }
        }.onHover { if $0 { over = true } }
    }
    private var removes: String {
        switch lib.screen {
        case .list(_, .other): "Remove from Playlist"
        case .part: "Remove from Watch History"
        default: "Remove from Watch Later"
        }
    }
}
/// A cover with its words under it. `named`: from many channels, so each says whose it is.
struct Tile: View {
    @Here private var lib
    var video: Video, named = false
    @State private var over = false
    var body: some View {
        let on = lib.picked.contains(video.id)
        VStack(alignment: .leading, spacing: 5) {
            Thumb(video: video).overlay {
                if on { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(red, lineWidth: 3) }
            }
            HStack(alignment: .top, spacing: 10) {
                if named, let f = video.face { Face(url: f, side: 32).padding(.top, 3) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title).font(.system(size: z(13), weight: .semibold)).lineLimit(2).help(video.title)
                    if named, !video.channel.isEmpty {
                        Way(name: video.channel, to: video.channelID.map { .channel($0) }, help: "Go to Channel") {
                            if over { lib.point(video, true) }
                        }.font(.system(size: z(12)))
                    }
                    Text(video.info).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }.modifier(Touch(video: video, over: $over)).drawn(video, lib).modifier(Seen(id: video.id))
    }
}
/// A playlist: whose it is decides how it is opened, an account's own through the account.
private struct Opens: ViewModifier {
    @Here private var lib
    var d: Deck
    @Binding var over: Bool
    func body(content: Content) -> some View {
        let to = lib.place(of: d)
        content.contentShape(.rect).hand().onTapGesture { lib.go(to) }.onHover { on in
            withAnimation(Motion.hover) { over = on }
            lib.nav.point(.screen(to, d.name), on)
        }
        .contextMenu {
            PlaceMenu(to: to, name: d.name)
            Divider()
            Button("Download Playlist…", systemImage: "arrow.down.circle") { DownloadWindow.show(Ordering(d, to), lib) }
            if case .list(let own, _) = to { DeckEdits(d: d, p: own) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { lib.go(to) }
    }
}
struct DeckCover: View {
    var d: Deck
    var body: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay {
            if let a = d.art {
                Picture(face: a)
            } else if let v = d.first {
                Picture(video: v)
            } else {
                Rectangle().fill(.quaternary).overlay {
                    Image(systemName: "list.and.film").font(.system(size: z(28))).foregroundStyle(.tertiary)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !d.count.isEmpty {
                Label(d.count, systemImage: "list.and.film").font(.system(size: z(11), weight: .semibold))
                    .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(
                        .black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4)
                    ).padding(6)
            }
        }
    }
}
struct DeckTile: View {
    var d: Deck
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            DeckCover(d: d)
            Text(d.name).font(.system(size: z(13), weight: .semibold)).lineLimit(1).help(d.name)
            Text(d.info.isEmpty ? " " : d.info).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
        }.modifier(Opens(d: d, over: $over))
    }
}
struct DeckRow: View {
    var d: Deck
    @Environment(\.room) private var room
    @State private var over = false
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            DeckCover(d: d).frame(width: Row.cover(room))
            VStack(alignment: .leading, spacing: 5) {
                Text(d.name).font(.system(size: z(16), weight: .semibold)).lineLimit(2)
                Text(d.info).font(.system(size: z(13))).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.top, 4)
            Spacer(minLength: 0)
        }.padding(10).background(
            over ? AnyShapeStyle(.quaternary.opacity(0.55)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        ).modifier(Opens(d: d, over: $over))
    }
}
/// A Short in a grid stands upright, as it was filmed.
struct ShortTile: View {
    var video: Video
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear.aspectRatio(9 / 16, contentMode: .fit).overlay { Picture(short: video.id) }.clipShape(
                RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(video.title).font(.system(size: z(13), weight: .semibold)).lineLimit(2).help(video.title)
            Text(video.info).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
        }.modifier(Touch(video: video, marks: false, over: $over))
    }
}
/// What a channel wrote. Read here, not answered.
struct PostRow: View {
    @Here private var lib
    var p: Post
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Face(url: p.art, side: 36)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(p.author).fontWeight(.semibold)
                    Text(p.when).foregroundStyle(.secondary)
                }.font(.system(size: z(12))).lineLimit(1)
                if !p.text.isEmpty { Folded(text: p.text, size: 14) }
                if !p.pictures.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(p.pictures, id: \.self) { u in
                                Press(name: "Picture") {
                                    lib.look(u, "\(p.author) \(p.id.suffix(6))")
                                } label: {
                                    Picture(wide: u).frame(
                                        width: z(p.pictures.count == 1 ? 420 : 280),
                                        height: z(p.pictures.count == 1 ? 420 : 280)
                                    ).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                    }.scrollIndicators(.never)
                }
                if !p.choices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(p.choices, id: \.self) {
                            Text($0).font(.system(size: z(13))).padding(.horizontal, 12).padding(.vertical, 7).frame(
                                maxWidth: z(420), alignment: .leading
                            ).background(
                                .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                if let v = p.video { Row(video: v, remove: nil).padding(-10) }
                if !p.likes.isEmpty {
                    Label(p.likes, systemImage: "hand.thumbsup").font(.system(size: z(12))).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: z(640), alignment: .leading)
            Spacer(minLength: 0)
        }.padding(10).modifier(Links())
    }
}

/// A notification, as the site's bell shows it: whose it is, the words, when, and the video it is about.
struct NewsRow: View {
    @Here private var lib
    var n: News
    private var film: Screen? { n.url.flatMap(Library.film) }
    @Environment(\.room) private var room
    @State private var over = false
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Circle().fill(n.fresh ? red : .clear).frame(width: z(8), height: z(8)).padding(.top, z(16))
                .accessibilityHidden(true)
            Face(url: n.art, side: 40)
            VStack(alignment: .leading, spacing: 4) {
                if !n.title.isEmpty { Text(n.title).font(.system(size: z(14), weight: .semibold)).lineLimit(2) }
                Text(n.text).font(.system(size: z(14))).lineLimit(4)
                Text(n.when).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
            }.multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let p = n.picture, room > z(420) {
                Picture(wide: p).frame(width: z(128), height: z(72)).clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(10).background(
            over ? AnyShapeStyle(.quaternary.opacity(0.55)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        ).contentShape(.rect).hand()
        .contextMenu {
            if let u = n.url {
                Button("Open", systemImage: "arrow.right.circle") { lib.read(n) }
                Button("Open in New Tab", systemImage: "plus.square.on.square") { lib.read(n, aside: true) }
                Divider()
                LinkItems(address: u.absoluteString)
            }
            if case .part(let p, _) = lib.screen, !n.steps.isEmpty {
                Divider()
                ForEach(n.steps, id: \.self) { s in
                    Button(s.name, systemImage: s.stops ? "bell.slash" : "eye.slash") {
                        Store.shared.take(s, of: n, p)
                    }
                }
            }
        }
        .onTapGesture { lib.read(n, aside: NSEvent.modifierFlags.contains(.command)) }
        .onHover { on in
            withAnimation(Motion.hover) { over = on }
            // A thing, not a screen: ⌘ with the left button is this row's own press, which tells that it was read.
            if let s = film { lib.nav.point(.thing(s, n.text), on) }
        }
        // By the middle button the tab is opened by the window; it is read all the same.
        .onChange(of: lib.leaves.count) { was, now in
            if over, now > was, let film, lib.leaves.contains(where: { $0.screen == film }),
                case .part(let p, _) = lib.screen
            {
                Store.shared.read(n, p)
            }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityValue(
            n.fresh ? "New" : ""
        ).accessibilityAction { lib.read(n) }
    }
}

struct ChannelRow: View {
    @Here private var lib
    var channel: Channel
    @Environment(\.room) private var room
    @State private var over = false
    var body: some View {
        HStack(spacing: 16) {
            Face(url: channel.art, side: 72).frame(width: Row.cover(room))
            VStack(alignment: .leading, spacing: 5) {
                Text(channel.name).font(.system(size: z(16), weight: .semibold))
                Text([channel.handle, channel.subs].filter { !$0.isEmpty }.joined(separator: "  ")).font(
                    .system(size: z(13))
                ).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10).background(
            over ? AnyShapeStyle(.quaternary.opacity(0.55)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        ).contentShape(Rectangle()).hand().contextMenu { PlaceMenu(to: .channel(channel.id), name: channel.name) }
        .onTapGesture { lib.go(.channel(channel.id)) }.onHover { on in
            withAnimation(Motion.hover) { over = on }
            lib.nav.point(.screen(.channel(channel.id), channel.name), on)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction {
            lib.go(.channel(channel.id))
        }
    }
}

extension EnvironmentValues { @Entry var room: CGFloat = 850 }  // the width a row has
struct Near: Equatable { var near: Bool, high: CGFloat }
struct Listing: View {
    private let lib: Library
    var screen: Screen
    @State private var place: ScrollPosition
    @State private var room: CGFloat = 900  // how wide the list is
    init(screen: Screen, of lib: Library) {
        self.screen = screen
        self.lib = lib
        _place = State(initialValue: ScrollPosition(y: lib.tops[screen] ?? 0))
    }
    /// How the rows stand: covers beside one another, or one under another with all their words.
    private var grid: Bool {
        switch screen {
        case .part(_, .home), .part(_, .subscriptions), .part(_, .playlists): true
        case .channel: lib.feed(screen).tab != .posts
        default: false
        }
    }
    private var named: Bool { if case .part = screen { true } else { false } }
    var body: some View {
        let f = lib.feed(screen)
        let items = lib.listed
        if let p = who, !lib.signed.contains(p) {
            ContentUnavailableView {
                Label(p.name, systemImage: "person.crop.circle")
            } actions: {
                Button("Sign In") { lib.signIn(p) }.controlSize(.large).buttonStyle(.borderedProminent)
            }
        } else if case .part(_, .shorts) = screen {
            // The first of them is on its way: the list itself is not shown.
            if let e = f.fault {
                Broken(why: e.localizedDescription, aged: Fault.isAged(e.localizedDescription)) {
                    lib.go(screen)
                    lib.shown(screen)
                }
            } else if !f.loading, f.items.isEmpty, f.read != .distantPast {
                Blank(icon: "bolt", name: "No Shorts")
            } else {
                Wait()
            }
        } else if items.isEmpty, f.head == nil {
            if f.loading {
                Wait()
            } else if let e = f.fault {
                Broken(why: e.localizedDescription, aged: Fault.isAged(e.localizedDescription)) { lib.refresh() }
            } else if lib.sifting != nil, f.next != nil {
                Wait().onAppear { lib.more() }
            } else {
                if case .part(_, .notifications) = screen {
                    Blank(icon: "bell", name: "No Notifications")
                } else {
                    Blank(icon: lib.sifting == nil ? "play.rectangle" : "magnifyingglass", name: "No Videos")
                }
            }
        } else {
            // Not `scrollTargetLayout`, by which a position can go to a row too: with it a list opened 90 pt lower than
            // its beginning (macOS 27.2).
            ScrollViewReader { rows in
                ScrollView {
                    if let h = f.head, case .channel = screen {
                        VStack(alignment: .leading, spacing: 16) {
                            ChannelHead(c: h, about: f.about, follow: f.follow)
                            Shelves(f: f)
                        }.padding([.horizontal, .top], 18)
                    }
                    if items.isEmpty {
                        if f.loading {
                            ProgressView().controlSize(.small).padding(40)
                        } else if let e = f.fault {
                            Broken(why: e.localizedDescription, aged: Fault.isAged(e.localizedDescription)) {
                                lib.refresh()
                            }.padding(40)
                        } else {
                            Blank(icon: "play.rectangle", name: "No Videos").padding(60)
                        }
                    } else if grid {
                        tiles(items)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(items) { i in
                                switch i {
                                case .video(let v): Row(video: v, remove: remove(v)).transition(.opacity)
                                case .channel(let c): ChannelRow(channel: c)
                                case .deck(let d): DeckRow(d: d)
                                case .post(let p): PostRow(p: p)
                                case .news(let n): NewsRow(n: n).transition(.opacity)
                                case .file(let k, let v): FileRow(key: k, video: v).transition(.opacity)
                                case .day(let d):
                                    Text(d).font(.system(size: z(15), weight: .semibold)).padding(.horizontal, 10)
                                        .padding(.top, 14)
                                }
                            }
                        }.padding(14)
                    }
                    // The next page is asked for while this one is still being looked through.
                    if let e = f.fault, !items.isEmpty {
                        HStack {
                            Text(e.localizedDescription).foregroundStyle(.secondary)
                            Button("Try Again") { lib.more() }
                        }.padding(.bottom, 20)
                    } else if screen != .downloads, f.next != nil, !items.isEmpty {
                        ProgressView().controlSize(.small).padding(.bottom, 20)
                    }
                }
                // Asked by the place, not by the spinner's appearing: outside a lazy stack that appears at once, and a
                // list would read itself to its end.
                .onScrollGeometryChange(for: Near.self) {
                    Near(
                        near: $0.contentSize.height - $0.visibleRect.maxY < 1500, high: $0.contentSize.height.rounded())
                } action: { _, n in
                    f.near = n.near
                    if n.near, f.fault == nil { lib.more() }
                }
                .onChange(of: lib.reached) { rows.scrollTo(lib.reached.id) }.onChange(of: across, initial: true) {
                    lib.across = across
                }
                .scrollPosition($place).environment(\.room, room - 48).onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    room = $0
                }
                .onChange(of: f.tab) { place.scrollTo(y: 0) }.onChange(of: f.sort) { place.scrollTo(y: 0) }
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentOffset.y + $0.contentInsets.top
                } action: { _, y in
                    lib.tops[screen] = y
                }
            }
        }
    }
    private var who: Person? {
        switch screen {
        case .list(let p, _), .part(let p, _): p
        default: nil
        }
    }
    /// How many tiles the grid puts in a row, counted as it counts them.
    private var least: CGFloat { lib.listed.first?.video?.tall == true ? z(160) : min(z(240), max(200, room - 40)) }
    private var across: Int { grid ? max(1, Int((room - 36 + 16) / (least + 16))) : 1 }
    private func tiles(_ items: [Item]) -> some View {
        // Shorts stand upright, so more of them fit beside one another.
        let tall = items.first?.video?.tall == true
        let most = tall ? max(z(240), 240) : max(z(420), 420)
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: least, maximum: most), spacing: 16, alignment: .top)],
            alignment: .leading, spacing: named ? 24 : 18
        ) {
            ForEach(items) { i in
                switch i {
                case .video(let v): if v.tall == true { ShortTile(video: v) } else { Tile(video: v, named: named) }
                case .deck(let d): DeckTile(d: d)
                default: EmptyView()
                }
            }
        }.padding(18)
    }
    private func remove(_ v: Video) -> (() -> Void)? {
        switch screen {
        case .list(_, .liked): break
        case .list, .part(_, .history): return { lib.remove([v]) }
        default: break
        }
        if screen == .downloads {
            return Shelf.shared.file(v.id) == nil ? nil : { Shelf.shared.remove(v.id, lib.undo) }
        }
        return nil
    }
}

/// The shelves of a channel and their order. While the channel is searched, the words stand in their place, and a press
/// lets them go.
struct Shelves: View {
    @Here private var lib
    var f: Feed
    var body: some View {
        HStack(spacing: 12) {
            if let q = f.find {
                Button {
                    lib.tab(f.tab)
                } label: {
                    Label(q, systemImage: "xmark.circle.fill").lineLimit(1)
                }.buttonStyle(.bordered).help("Show All")
            } else {
                // As big as fits: one line, two, then in the system's smaller sizes. A row wider than the page pushed the
                // whole window's page off its left edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        shelves
                        Spacer(minLength: 0)
                        order
                    }
                    both
                    both.controlSize(.large)
                    both.controlSize(.regular)
                }
            }
        }
    }
    private var both: some View {
        VStack(alignment: .leading, spacing: 8) {
            shelves
            order
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var shelves: some View {
        if f.tabs.count > 1 {
            Picker("", selection: Binding(get: { f.tab }, set: { lib.tab($0) })) {
                ForEach(Tab.allCases.filter(f.tabs.contains), id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
    @ViewBuilder private var order: some View {
        let s = ["Latest", "Popular", "Oldest"].filter { f.sorts[$0] != nil }
        if s.count > 1 {
            Picker("Sort", selection: Binding(get: { f.sort }, set: { lib.sort($0) })) {
                ForEach(s, id: \.self) { Text($0 == "Latest" ? "Newest" : $0) }
            }.pickerStyle(.menu).labelsHidden().tint(.primary).fixedSize()
        }
    }
}
/// How a search is narrowed: YouTube's own groups for these words.
struct SieveMenu: View {
    @Here private var lib
    var f: Feed
    var body: some View {
        let on = f.sieve != nil
        Menu {
            ForEach(f.sieves, id: \.name) { g in
                Section(g.name) {
                    ForEach(g.all, id: \.name) { s in
                        Toggle(s.name, isOn: Binding(get: { s.on }, set: { _ in lib.sieve(s) })).disabled(
                            s.key == nil && !s.on)
                    }
                }
            }
            if on {
                Divider()
                Button("Clear Filters") { lib.sieve(nil) }
            }
        } label: {
            Label("Filter", systemImage: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }.menuIndicator(.hidden).help("Filter")
    }
}
/// An empty page. With no account at all it is the first thing seen, so the way in stands there.
struct Welcome: View {
    @Here private var lib
    var body: some View {
        if Store.shared.people.isEmpty {
            VStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(
                    true)
                Button("Sign In with Google") { lib.signIn(nil) }.controlSize(.large).buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
        }
    }
}
/// While words are typed into the search field: all of YouTube, or what is shown. It lies over the page. The system's
/// own `searchScopes` is a row of the toolbar that stays when the field is left, empty or not, and moved the whole page
/// by 36 pt.
struct Where: ViewModifier {
    @Here private var lib
    var searching: FocusState<Bool>.Binding
    @State private var over = false  // a press here takes the keyboard out of the field, and this must outlive it
    func body(content: Content) -> some View {
        @Bindable var lib = lib
        let place = lib.whole || !(searching.wrappedValue || over) ? nil : lib.place
        content.overlay(alignment: .topTrailing) {
            if let place {
                Picker("Search In", selection: $lib.here) {
                    Text(AppFolder.site).tag(false)
                    Text(place).tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    .padding(6).glassEffect(.regular, in: Capsule()).padding(.horizontal, 12).padding(.top, 4).onHover {
                        over = $0
                    }.onDisappear { over = false }.transition(.opacity)
            }
        }.animation(Motion.over, value: place).onChange(of: lib.here) { if over { searching.wrappedValue = true } }
    }
}
struct Main: View {
    @Here private var lib
    /// Only a press of its button shows or hides it; kept for the next window and launch.
    @State private var sidebar = settings.object(forKey: "sidebar") as? Bool ?? true
    @FocusState private var searching: Bool
    private var watch: Bool { if case .watch = lib.screen { true } else { false } }
    /// Before the first sign-in there is nothing to stand in it.
    private var bare: Bool { Store.shared.people.isEmpty && Shelf.shared.saved.isEmpty && Shelf.shared.under.isEmpty }
    var body: some View {
        @Bindable var lib = lib
        // On the whole screen there is the video alone; otherwise the sidebar is as it was left, whatever is opened.
        let columns = Binding<NavigationSplitViewVisibility>(
            get: { lib.whole || !sidebar || bare ? .detailOnly : .all },
            set: {
                if !lib.whole, !bare {
                    sidebar = $0 != .detailOnly
                    settings.set(sidebar, forKey: "sidebar")
                }
            })
        let at: Pick? =
            switch lib.screen {
            case .list, .downloads, .part: .screen(lib.screen)
            case .channel(let c): lib.follower(of: c).map { .followed($0, c) }
            case .watch(_, let q?) where lib.reeling: .screen(q)
            default: nil
            }
        let sel = Binding<Pick?>(
            get: { at },
            set: { p in
                // Chosen by the mouse the arrows go to the videos, not on through the sidebar; a press on the row that
                // is shown already does as much.
                if NSApp.currentEvent?.type == .leftMouseUp || NSApp.currentEvent?.type == .leftMouseDown {
                    DispatchQueue.main.async { if lib.naming == nil { NSApp.keyWindow?.makeFirstResponder(nil) } }
                }
                guard p != at else { return }
                switch p {
                case .screen(let s): lib.go(s)
                case .followed(let who, let c):
                    if who != lib.active { lib.hand(to: who) }
                    lib.go(.channel(c))
                case nil: break
                }
            })
        NavigationSplitView(columnVisibility: columns) {
            List(selection: sel) {
                Sidebar()
            }.font(.system(size: y(13))).navigationSplitViewColumnWidth(min: y(180), ideal: y(210), max: y(300))
        } detail: {
            // A ZStack, not a Group: what is hung on a Group is made anew with every screen, the tabs too, and the old
            // strip stayed unseen and took the keyboard.
            ZStack {
                if let w = lib.watching, watch {
                    WatchView(w: w).id(ObjectIdentifier(w))
                } else if lib.screen == .blank {
                    Welcome()
                } else {
                    Listing(screen: lib.screen, of: lib).id(lib.screen).id(lib.leaf.id)
                }
            }
            .contentShape(.rect).contextMenu {
                if lib.screen != .blank {
                    Button("Refresh", systemImage: "arrow.clockwise") { lib.refresh(asked: true) }
                }
            }
            // The system's own switches and buttons among big letters: they know three sizes and no zoom.
            .controlSize(Scale.shared.k >= 1.75 ? .extraLarge : Scale.shared.k >= 1.25 ? .large : .regular)
            // a small sign in the middle would hold the tabs in the middle too
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Where(searching: $searching))
            .safeAreaInset(edge: .top, spacing: 0) { if !lib.whole { Tabs() } }
            .navigationTitle(title).navigationSubtitle(subtitle)
            .toolbar { tools }
            .searchable(text: $lib.query, placement: .toolbar, prompt: Text(AppFolder.site))
            .searchFocused($searching)
            .onSubmit(of: .search) {
                lib.search()
                searching = false
            }
            .onChange(of: lib.askSearch) { searching = true }
            // A name is about to be typed there.
            .onChange(of: lib.wanted) {
                sidebar = true
                settings.set(true, forKey: "sidebar")
            }
        }
        .modifier(Above())
    }
    private var title: String { lib.title(lib.screen) }
    private var subtitle: String {
        switch lib.screen {
        case .list(let p, _), .part(let p, _): Store.shared.people.count > 1 ? p.name : ""
        case .channel: lib.shown?.head?.subs ?? ""
        case .downloads: Shelf.shared.weight
        default: ""
        }
    }
    @ToolbarContentBuilder private var tools: some ToolbarContent {
        Ways()
        if case .search = lib.screen, let f = lib.shown, !f.sieves.isEmpty { ToolbarItem { SieveMenu(f: f) } }
        if let s = lib.saving, s.of > 1 || lib.watching == nil {
            ToolbarItem {
                ProgressView(value: Double(s.done) + 0.05, total: Double(s.of) + 0.05).progressViewStyle(.circular)
                    .controlSize(.small).padding(.horizontal, 10).help("Saving as Markdown")
            }
        }
        if lib.ticked, lib.watching == nil {
            ToolbarItem {
                Image(systemName: "checkmark").font(.system(size: z(15), weight: .semibold)).foregroundStyle(red)
                    .padding(.horizontal, 10).transition(.symbolEffect(.drawOn, options: Motion.brisk))
                    .accessibilityLabel("Copied")
            }
        } else if !lib.marked.isEmpty {
            ToolbarItem {
                Button {
                    lib.markdown(lib.marked)
                } label: {
                    Label("Save \(lib.marked.count) as Markdown", systemImage: "doc.text").labelStyle(.titleAndIcon)
                }
            }
            ToolbarItem { Button("Deselect All", systemImage: "xmark") { lib.picked = [] }.help("Deselect All (Esc)") }
        }
        Plus()
    }
}

/// Which videos of a list stand whole in the window: the arrows begin with the first of them, and scroll only to one
/// that does not.
private struct Seen: ViewModifier {
    @Here private var lib
    var id: String
    func body(content: Content) -> some View {
        content.onScrollVisibilityChange(threshold: 0.97) {
            if $0 { lib.visible.insert(id) } else { lib.visible.remove(id) }
        }.onDisappear { lib.visible.remove(id) }
    }
}
