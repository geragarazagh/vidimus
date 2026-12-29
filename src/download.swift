import SwiftUI

/// The window «Download…»: what is taken of a video, of several marked ones or of a whole playlist. Every download
/// begins here.
/// A window of its own, not a sheet: the video under it can be moved to the moment wanted while it is open.
struct DownloadWindow: View {
    @Here private var lib
    var o: Ordering, close: () -> Void
    @State private var all: [YouTube.Whole]?
    @State private var chapters: [Chapter] = []
    @State private var long = 0.0
    @State private var fault: String?
    @State private var kind = Want.Kind.film
    @State private var pick = 0  // the film's height
    @State private var from = "0:00"
    @State private var to = ""
    var body: some View {
        let part = part
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let a = o.deck?.art {
                        Picture(face: a)
                    } else if let v = o.videos.first?.id ?? o.deck?.first {
                        Picture(video: v)
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: 128, height: 72).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(o.name).font(.headline).lineLimit(2)
                    Text(o.told).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding([.horizontal, .top], 20)
            Picker("", selection: $kind) {
                Text("Video").tag(Want.Kind.film)
                Text("Audio").tag(Want.Kind.sound)
                Text("Subtitles").tag(Want.Kind.words)
                Text("Cover").tag(Want.Kind.cover)
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.top, 16)
            Form {
                if kind == .film {
                    Section {
                        // Of many nobody knows beforehand what each has: the height not to go over, as in the settings.
                        if o.many {
                            Picker("Quality", selection: $pick) { Heights() }
                        } else if let all {
                            Picker("Quality", selection: $pick) {
                                let l = Fetch.pictures(all)
                                ForEach(l.filter { $0.height >= 360 || $0.height == l.first?.height }, id: \.height) {
                                    w in
                                    Text(
                                        "\(w.height)p" as String + (w.bright ? " HDR" : "") + "   "
                                            + size([w] + Fetch.sounds(all)) + (w.height == here ? "   Saved" : "")
                                    ).tag(w.height)
                                }
                            }
                        } else if let fault {
                            LabeledContent("Quality") { Text(fault).foregroundStyle(.secondary) }
                        } else {
                            LabeledContent("Quality") { ProgressView().controlSize(.small) }
                        }
                    }
                } else if kind == .sound, !o.many {
                    Section {
                        LabeledContent("Size") {
                            if let all {
                                Text(size(Array(Fetch.sounds(all).prefix(1))))
                            } else if let fault {
                                Text(fault).foregroundStyle(.secondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                }
                if kind != .cover, !o.many {
                    Section {
                        if chapters.count > 1 {
                            Picker(
                                "Part",
                                selection: Binding(
                                    get: { chapter ?? (part == nil ? -1 : -2) },
                                    set: { n in
                                        if n == -1 {
                                            from = clock(0)
                                            to = clock(whole)
                                        } else if n >= 0 {
                                            from = clock(Int(chapters[n].at))
                                            to = clock(Int(end(n).rounded(.up)))
                                        }
                                    })
                            ) {
                                Text("Whole Video").tag(-1)
                                if part != nil, chapter == nil { Text("From and To").tag(-2) }
                                Divider()
                                ForEach(Array(chapters.enumerated()), id: \.offset) { n, c in
                                    Text(c.title.isEmpty ? clock(Int(c.at)) : c.title).tag(n)
                                }
                            }
                        }
                        edge("From", $from)
                        edge("To", $to)
                    }
                }
            }.formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Download") {
                    if let s = o.list { lib.download(s, o.name, wish) } else { Shelf.shared.want(o.videos, wish) }
                    close()
                }.keyboardShortcut(.defaultAction).disabled(
                    !o.many && ((all == nil && (kind == .film || kind == .sound)) || !right))
            }.padding(.horizontal, 20).padding(.bottom, 20)
        }.frame(width: 460).task { await ask() }
    }
    /// A time to be typed; for the video that is open, the moment it stands at with one press.
    private func edge(_ n: String, _ t: Binding<String>) -> some View {
        LabeledContent(n) {
            HStack(spacing: 6) {
                TextField("", text: t).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .monospacedDigit().frame(width: 84)
                if lib.player.video?.id == o.video.id {
                    Button("Now", systemImage: "scope") { t.wrappedValue = clock(Int(lib.player.place.seconds)) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Where the Video Is Now")
                }
            }
        }
    }
    private var whole: Int { Int(long.rounded(.up)) }
    /// The height of the one that lies on the disk already.
    private var here: Int? { Shelf.shared.one(o.video.id)?.height }
    private func end(_ n: Int) -> Double { n + 1 < chapters.count ? chapters[n + 1].at : long }
    private var chapter: Int? {
        guard let p = part else { return nil }
        return chapters.indices.first { Int(chapters[$0].at) == Int(p.lowerBound) && abs(end($0) - p.upperBound) < 1 }
    }
    private static func read(_ s: String) -> Double? { seconds(s).map(Double.init) ?? Double(s) }
    /// Two times, the second after the first, inside the video.
    private var right: Bool {
        guard kind != .cover else { return true }
        guard let a = Self.read(from), let b = Self.read(to) else { return to.isEmpty && long == 0 }
        return a >= 0 && b > a && (long == 0 || a < long)
    }
    /// What is less than the whole, in seconds. The last second, which was rounded up, is the end itself.
    private var part: ClosedRange<Double>? {
        guard let a = Self.read(from), let b = Self.read(to), a >= 0, b > a, long == 0 || a < long,
            a > 0 || (long > 0 && Int(b) < whole)
        else { return nil }
        return a...(long > 0 ? min(b, long) : b)
    }
    private func size(_ w: [YouTube.Whole]) -> String {
        Saved.amount(
            Int(
                Double(w.reduce(0) { $0 + $1.size })
                    * (part.map { long > 0 ? ($0.upperBound - $0.lowerBound) / long : 1 } ?? 1)))
    }
    private var wish: Want {
        // As the settings say: left unsaid, so that what is here already is not fetched again, and what YouTube has
        // higher than this Mac opens is noted.
        let usual =
            o.many
            ? pick == Choice.quality
            : Choice.quality == 0 && here == nil && pick == all.flatMap { Fetch.pictures($0).first?.height }
        var w = Want(kind: kind, most: kind == .film && !usual ? pick : nil)
        if !o.many, kind != .cover, let p = part {
            w.from = p.lowerBound
            w.to = p.upperBound
            w.name = chapter.flatMap { chapters[$0].title.isEmpty ? nil : chapters[$0].title }
        }
        return w
    }
    private func ask() async {
        if o.many {
            pick = Choice.quality
            return
        }
        if let w = lib.watching, w.video.id == o.video.id {
            chapters = w.chapters
            long = lib.player.reel?.seconds ?? 0
        }
        func stand() {
            if let p = o.part {
                from = clock(Int(p.lowerBound))
                to = clock(Int(p.upperBound.rounded(.up)))
            } else {
                to = clock(whole)
            }
        }
        if long > 0 { stand() }
        do {
            let l = try await YouTube.shared.wholes(o.video.id)
            let p = Fetch.pictures(l)
            let was = clock(whole)
            let given = !to.isEmpty && to != was
            long = l.map(\.seconds).max() ?? long
            if !given {
                let a = from
                stand()
                if o.part == nil { from = a }
            }  // what was typed meanwhile stays
            pick = (p.first { Choice.quality == 0 || $0.height <= Choice.quality } ?? p.last)?.height ?? 0
            all = l
        } catch {
            fault = error.localizedDescription
            if to.isEmpty, long > 0 { stand() }
        }
        if chapters.isEmpty, let g = try? await YouTube.shared.page(o.video.id, who: nil) { chapters = g.chapters }
    }

    private static var window: NSWindow?
    @MainActor static func show(_ o: Ordering, _ lib: Library) {
        window?.close()
        let w = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window = w
        let c = NSHostingController(rootView: DownloadWindow(o: o) { [weak w] in w?.close() }.environment(lib))
        w.contentViewController = c
        w.setContentSize(c.view.fittingSize)
        w.title = "Download"
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.isFloatingPanel = true
        if let f = Desk.shared.frame(lib)?.window.frame {
            w.setFrameOrigin(NSPoint(x: f.maxX - w.frame.width - 24, y: f.maxY - w.frame.height - 72))
        } else {
            w.center()
        }
        w.makeKeyAndOrderFront(nil)
    }
}
/// What the window is open about: a video and the part of it already meant, several videos, or a playlist, which is
/// read to its end only when it is taken.
struct Ordering {
    var videos: [Video] = [], part: ClosedRange<Double>?, deck: Deck?, list: Screen?
    init(_ v: [Video], part: ClosedRange<Double>? = nil) {
        videos = v
        self.part = part
    }
    init(_ d: Deck, _ s: Screen) {
        deck = d
        list = s
    }
    var many: Bool { deck != nil || videos.count > 1 }
    /// The one video; asked only where there is one.
    var video: Video { videos.first ?? Video(id: "", title: "") }
    var name: String { deck?.name ?? (many ? "\(videos.count) Videos" : video.title) }
    /// Whose it is; of a playlist, how much is in it.
    var told: String { deck?.count ?? (Set(videos.map(\.channel)).count == 1 ? video.channel : "") }
}
struct Heights: View {
    var body: some View {
        Text("Best").tag(0)
        // Above 1080 YouTube has nothing this Mac can keep unless its chip opens AV1.
        ForEach((Fetch.modern ? [2160, 1440] : []) + [1080, 720, 480], id: \.self) { Text("\($0)p" as String).tag($0) }
    }
}

/// Something of a video that is not the whole film: its sound, a part, its subtitles, its cover. It is opened by
/// whatever opens such files.
struct FileRow: View {
    @Here private var lib
    var key: String, video: Video
    @Environment(\.room) private var room
    @State private var over = false
    private var film: Bool { Shelf.shared.saved.first { $0.id == key }?.film == true }
    /// A part wears its own length on the cover.
    private var cut: Video {
        var v = video
        v.seen = nil
        if let w = Shelf.shared.saved.first(where: { $0.id == key })?.want, let a = w.from, let b = w.to {
            v.length = clock(Int((b - a).rounded()))
        }
        return v
    }
    var body: some View {
        let s = Shelf.shared
        let u = s.file(key)
        let under = s.under[key] != nil
        HStack(alignment: .top, spacing: 16) {
            Thumb(video: cut).frame(width: Row.cover(room))
            VStack(alignment: .leading, spacing: 5) {
                Text(video.title).font(.system(size: z(16), weight: .semibold)).lineLimit(2).help(video.title)
                Text(video.channel).font(.system(size: z(13))).foregroundStyle(.secondary).lineLimit(1)
                FileFacts(key: key)
                FileTongues(key: key)
            }.padding(.top, 4)
            Spacer(minLength: z(100))
        }
        .padding(10).background(
            over ? AnyShapeStyle(.quaternary.opacity(0.55)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        ).contentShape(.rect).hand()
        .onTapGesture { if film { lib.go(.watch(video, from: nil)) } else if let u { NSWorkspace.shared.open(u) } }
        .contextMenu {
            if let u {
                Button("Open", systemImage: "play") { NSWorkspace.shared.open(u) }
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                Divider()
            }
            Button("Open Video", systemImage: "play.rectangle") { lib.go(.watch(video, from: nil)) }
            Divider()
            if under {
                Button("Stop Download", systemImage: "stop.circle") { s.cancel(key) }
            } else {
                Button(u == nil ? "Remove from List" : "Move to Trash", systemImage: "trash") {
                    s.remove(key, lib.undo)
                }
            }
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 2) {
                if under {
                    KeepTool(key: key)
                } else if over, let u {
                    Tool(name: "Show in Finder", icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                    Tool(name: "Move to Trash", icon: "trash") { s.remove(key, lib.undo) }
                }
            }.padding(.trailing, 14)
        }.onHover { on in withAnimation(Motion.hover) { over = on } }
    }
}
private struct KeepTool: View {
    var key: String
    @State private var over = false
    var body: some View {
        let s = Shelf.shared
        let state = s.state(key)
        let n = KeepSign.name(state)
        Button {
            if case .stopped = state { s.again(key) } else { s.cancel(key) }
        } label: {
            KeepSign(state: state).foregroundStyle(over ? .primary : .secondary).frame(width: z(34), height: z(34))
                .contentShape(.rect)
        }.buttonStyle(.plain).hand().onHover { over = $0 }.help(n).accessibilityLabel(n)
    }
}
/// What lies on the disk and how much it weighs; of what is on its way, how much is here; of what stopped, why.
struct FileFacts: View {
    var key: String
    var body: some View {
        let s = Shelf.shared
        Group {
            if let p = s.way(key).flatMap({ s.under[$0] }) {
                if let f = p.fault {
                    Text(f).foregroundStyle(red)
                } else {
                    Text(p.all > 0 ? "\(Saved.amount(p.have)) of \(Saved.amount(p.all))" : " ")
                }
            } else if s.far(key), s.one(key) == nil {
                Text("On a disk that is not connected")
            } else {
                Text((s.saved.first { $0.id == key } ?? s.one(key))?.facts ?? "")
            }
        }.font(.system(size: z(13)).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    }
}

/// The languages of the sounds and of the subtitles that lie in the file.
struct FileTongues: View {
    var key: String
    var body: some View {
        if let s = Shelf.shared.one(key), Shelf.shared.way(key) == nil {
            let l = [("Audio", s.sounds), ("Subtitles", s.words)].compactMap { n, l in
                l.flatMap { $0.isEmpty ? nil : n + ": " + $0.map(Tongue.name).joined(separator: ", ") }
            }.joined(separator: "   ")
            if !l.isEmpty { Text(l).font(.system(size: z(13))).foregroundStyle(.secondary).lineLimit(1).help(l) }
        }
    }
}
