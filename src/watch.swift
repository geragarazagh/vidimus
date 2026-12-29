@preconcurrency import Translation
import SwiftUI

struct Stage: NSViewRepresentable {
    var player: Player
    /// The picture goes with its tab into another window, and the view it stood in goes after it: that one must not
    /// take it away from its new place.
    final class Holder: NSView {
        var surface: Surface?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, let surface, surface.superview !== self {
                surface.frame = bounds
                surface.autoresizingMask = [.width, .height]
                addSubview(surface)
            }
        }
    }
    func makeNSView(context: Context) -> Holder {
        let h = Holder()
        h.surface = player.surface
        return h
    }
    func updateNSView(_: Holder, context: Context) {}
}

/// Times lead into the video, addresses to where they lead.
@MainActor func links(in s: String) -> [(NSRange, URL)] {
    var out: [(NSRange, URL)] = []
    for m in s.matches(of: #/(?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2}(?![0-9:])/#) {
        if m.range.lowerBound > s.startIndex {
            let c = s[s.index(before: m.range.lowerBound)]
            if c.isNumber || c == ":" || c == "." { continue }
        }
        if let t = seconds(String(m.output)), let u = URL(string: "vidimus-time:\(t)") {
            out.append((NSRange(m.range, in: s), u))
        }
    }
    if let d = finder {
        for m in d.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let u = m.url { out.append((m.range, u)) }
        }
    }
    return out
}
private let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
@MainActor func rich(_ s: String) -> AttributedString {
    let n = NSMutableAttributedString(string: s)
    for (r, u) in links(in: s) { n.addAttribute(.link, value: u, range: r) }
    return AttributedString(n)
}
struct Links: ViewModifier {
    @Here private var lib
    func body(content: Content) -> some View {
        content.environment(
            \.openURL,
            OpenURLAction { u in
                lib.follow(u, aside: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
                return .handled
            })
    }
}

/// The line the video goes along. A click on it jumps there at once; under the pointer stand the time and the chapter.
struct Timeline: View {
    @Here private var lib
    private var player: Player { lib.player }
    var chapters: [Chapter], heat: [Double] = []
    @Environment(\.bar) private var bar
    private func c(_ x: CGFloat) -> CGFloat { x * bar }
    @State private var at: CGFloat?  // the pointer over it
    @GestureState private var drag: CGFloat?
    @Environment(\.film) private var film  // how wide the picture is
    @State private var label: CGFloat = 0  // how wide what stands over it is
    @Binding var held: Bool
    var body: some View {
        let p = player.place
        let long = max(0.001, p.length - p.from)
        GeometryReader { g in
            let w = max(1, g.size.width)
            let part = { (s: Double) in p.length > 0 ? CGFloat(min(1, max(0, (s - p.from) / long))) * w : 0 }
            let now = drag ?? part(p.seconds)
            let wide: CGFloat = at != nil || drag != nil ? 6 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: wide)
                Capsule().fill(.white.opacity(0.3)).frame(width: max(0, part(p.loaded)), height: wide)
                // The sponsors, in the colour YouTube marks its advertisements with; under what is played, so that the
                // present place is always seen.
                if !player.live {
                    ForEach(player.gaps, id: \.self) { g in
                        Rectangle().fill(.yellow).frame(width: max(3, part(g.to) - part(g.from)), height: wide).offset(
                            x: part(g.from))
                    }
                }
                Capsule().fill(red).frame(width: max(0, now), height: wide)
                // So many on so short a line that they would paint it over: none.
                if w > CGFloat(chapters.count) * 5 {
                    ForEach(chapters.dropFirst(), id: \.self) { c in
                        Rectangle().fill(.black.opacity(0.75)).frame(width: 2, height: wide).offset(x: part(c.at) - 1)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            // Where it is watched again: only while a place is being looked for, as on the site.
            .background(alignment: .top) {
                if at != nil || drag != nil, !heat.isEmpty, !player.live {
                    Heat(parts: heat).fill(.white.opacity(0.3)).frame(height: c(11)).offset(y: c(12) - wide / 2 - c(11))
                        .transition(.opacity)
                }
            }
            .animation(Motion.over, value: (drag ?? at) == nil).contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                ZStack {
                    if let x = drag ?? at { over(p, x, w, long, g.frame(in: .named("film")).minX).transition(.opacity) }
                }.fixedSize().offset(y: -c(24) - 18).allowsHitTesting(false).animation(
                    Motion.over, value: (drag ?? at) == nil)
            }
            .hand().onContinuousHover { if case .active(let q) = $0 { at = min(w, max(0, q.x)) } else { at = nil } }
            .gesture(
                DragGesture(minimumDistance: 0).updating($drag) { v, s, _ in s = min(w, max(0, v.location.x)) }.onEnded
                {
                    let x = min(w, max(0, $0.location.x))
                    if p.length > 0 { player.seek(p.from + Double(x / w) * long) }
                })
        }
        .frame(height: c(24)).onChange(of: drag == nil) { held = drag != nil }
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(Int(p.seconds)))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 5 : -5) }
    }
    /// Over the pointer, on a card of the same glass as the row under it: the picture of that moment, the chapter, the
    /// time. As big as the film asks for, not the line: a short line made it a stamp with one letter of the name.
    /// Always of one size, so it does not jump on the way.
    private func over(_ p: Place, _ x: CGFloat, _ w: CGFloat, _ long: Double, _ start: CGFloat) -> some View {
        let t = p.from + Double(x / w) * long
        let name = chapters.last { $0.at <= t }?.title ?? ""
        let v = player.video
        let b = player.reel?.board
        let most: CGFloat = min(320, max(180, film * 0.24))
        let number: Int? = player.live ? nil : player.scenes.number(t, v, b)
        let told: String = player.live ? "−" + clock(Int(max(0, p.length - t))) : clock(Int(t))
        let left: CGFloat = min(max(10 - start, x - label / 2), max(10 - start, film - 10 - start - label))
        return VStack(spacing: 5) {
            if let v, let number { Glance(t: t, number: number, video: v, board: b, scenes: player.scenes, wide: most) }
            VStack(spacing: 1) {
                if !chapters.isEmpty {
                    Text(name.isEmpty ? " " : name).font(.system(size: c(12), weight: .semibold)).lineLimit(1).frame(
                        maxWidth: most - 12)
                }
                Text(told).font(.system(size: c(12), weight: .medium).monospacedDigit()).opacity(
                    chapters.isEmpty ? 1 : 0.75)
            }.foregroundStyle(.white).padding(.horizontal, 6).padding(.bottom, 3).padding(.top, number == nil ? 3 : 0)
        }
        .padding(4).glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            label = $0
        }.offset(x: left)
    }
}
/// One moment of the video in small. The picture before stands until the next has come.
struct Glance: View {
    var t: Double, number: Int, video: Video, board: Board?, scenes: Scenes, wide: CGFloat
    @State private var image: CGImage?
    private var part: CGFloat {
        if let image { return CGFloat(image.width) / CGFloat(image.height) }
        if let board { return CGFloat(board.wide) / CGFloat(board.high) }
        return 16 / 9
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let part = self.part
        let high: CGFloat = wide * 9 / 16
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
        }
        .frame(width: part > 1 ? wide : high * part, height: part > 1 ? wide / part : high).clipShape(shape)
        .task(id: number) { if let i = await scenes.picture(t, video, board), !Task.isCancelled { image = i } }
        .accessibilityHidden(true)
    }
}
struct Clock: View {
    @Here private var lib
    var whole = false
    @Environment(\.bar) private var bar
    private func c(_ x: CGFloat) -> CGFloat { x * bar }
    // YouTube rounds a length up.
    var body: some View {
        let p = lib.player.place
        Text(clock(Int(whole ? p.length.rounded(.up) : p.seconds))).font(
            .system(size: c(12), weight: .medium).monospacedDigit()
        ).fixedSize()
    }
}

struct Controls: View {
    @Here private var lib
    private var player: Player { lib.player }
    var w: Watching
    @Binding var held: Bool
    @Environment(\.bar) private var bar
    private func c(_ x: CGFloat) -> CGFloat { x * bar }
    private func button(
        _ n: String, _ icon: String, _ size: CGFloat = 15, dim: Bool = false, soft: Bool = false,
        _ act: @escaping () -> Void
    ) -> some View {
        Button(action: act) {
            Group { if soft { Image(systemName: icon).becomes(icon) } else { Image(systemName: icon).turns(icon) } }
                .font(.system(size: c(size), weight: .medium)).opacity(dim ? 0.55 : 1).frame(
                    width: c(28), height: c(36)
                ).contentShape(Rectangle())
        }.buttonStyle(.plain).hand().help(n).accessibilityLabel(n)
    }
    /// Where there is no video on that side the button stays in its place, dim.
    private func step(_ n: String, _ icon: String, _ d: Int) -> some View {
        let there = lib.neighbour(d) != nil
        return button(n, icon, 14, dim: !there) { lib.step(video: d) }.disabled(!there)
    }
    var body: some View {
        HStack(spacing: c(12)) {
            if let s = player.soon { coming(s) } else { whole(player) }
            button(
                "Full Screen" + Keys.shared.hint(.full),
                lib.whole ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", 14
            ) { lib.whole.toggle() }
        }
        .foregroundStyle(.white).padding(.horizontal, 16).frame(height: c(46)).glassEffect(.regular, in: Capsule())
        .environment(\.colorScheme, .dark)
    }
    /// It has not begun: when it does, and Play, which pressed beforehand is kept until then.
    @ViewBuilder private func coming(_ s: Soon) -> some View {
        button((player.wants ? "Pause" : "Play") + Keys.shared.hint(.play), player.wants ? "pause.fill" : "play.fill") {
            player.toggle()
        }
        Text(s.start.map { $0 > .now ? "Starts " + YouTube.when($0) : s.why } ?? s.why).font(
            .system(size: c(13), weight: .medium)
        ).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func whole(_ player: Player) -> some View {
        @Bindable var player = player
        if lib.queue != nil { step("Previous" + Keys.shared.hint(.previous), "backward.end.fill", -1) }
        button(
            (player.playing && !player.ended ? "Pause" : "Play") + Keys.shared.hint(.play),
            player.ended ? "arrow.counterclockwise" : player.playing ? "pause.fill" : "play.fill", 19
        ) { player.toggle() }
        if lib.queue != nil { step("Next" + Keys.shared.hint(.next), "forward.end.fill", 1) }
        if player.live {
            Button {
                player.seek(player.place.length)
            } label: {
                HStack(spacing: 5) {
                    LiveDot()
                    Text("Live").font(.system(size: c(12), weight: .semibold))
                }.frame(height: c(36)).contentShape(Rectangle())
            }.buttonStyle(.plain).hand().help("Go to Live")
        } else {
            Clock()
        }
        Timeline(chapters: w.chapters, heat: w.page?.heat ?? [], held: $held)
        if !player.live { Clock(whole: true) }
        Menu {
            ForEach(player.speeds, id: \.self) { r in
                Toggle(Player.name(r), isOn: Binding(get: { player.rate == r }, set: { _ in player.speed(r) }))
            }
        } label: {
            Text(Player.name(player.rate)).font(.system(size: c(13), weight: .semibold).monospacedDigit())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand().help("Speed")
        if !player.tracks.isEmpty {
            Menu {
                ForEach(player.tracks) { t in
                    Toggle(
                        t.name,
                        isOn: Binding(
                            get: { player.track == t.id || (player.track == nil && t.original) },
                            set: { _ in player.hear(t) }))
                }
            } label: {
                Image(systemName: "person.wave.2.fill").font(.system(size: c(14), weight: .medium)).opacity(
                    player.track == nil ? 0.55 : 1
                ).frame(width: c(28), height: c(36)).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand().help("Audio Track")
            .accessibilityLabel("Audio Track")
        }
        // A press turns them on and off; held, or by the right button, it opens the languages.
        if player.hasSubtitles {
            Menu {
                SubtitleMenu(player: player)
            } label: {
                Image(systemName: player.subtitles ? "captions.bubble.fill" : "captions.bubble").font(
                    .system(size: c(15), weight: .medium)
                ).opacity(player.subtitles ? 1 : 0.55).frame(width: c(28), height: c(36)).contentShape(Rectangle())
            } primaryAction: {
                player.subtitles.toggle()
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand().help(
                "Subtitles" + Keys.shared.hint(.subtitles)
            ).accessibilityLabel("Subtitles")
        }
        if !w.chapters.isEmpty {
            button("Chapters", "list.bullet", dim: !w.marking) { withAnimation(Motion.move) { w.marking.toggle() } }
        }
        Loudness(
            value: player.volume, muted: player.muted, size: bar, keys: Keys.shared.hint(.mute),
            ink: AnyShapeStyle(.white), mute: { player.hush() }, loud: { player.loud($0) }, held: $held)
        if lib.whole {
            let v = w.video
            let on = lib.liked(v.id)
            button(on ? "Remove Like" : "Like", on ? "hand.thumbsup.fill" : "hand.thumbsup", dim: !on, soft: true) {
                lib.like(v)
            }
            button(
                "Comments",
                lib.side && !w.marking ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right", 14,
                dim: !lib.side || w.marking
            ) {
                withAnimation(Motion.move) {
                    if w.marking {
                        w.marking = false
                        lib.side = true
                    } else {
                        lib.side.toggle()
                    }
                }
            }
        }
    }
}
/// The languages the subtitles may be read in: as it is spoken, those of the settings this video has, and the rest of
/// what it has.
struct SubtitleMenu: View {
    var player: Player
    var body: some View {
        let said = player.reel?.caption
        let others =
            player.reel?.captions.filter { c in
                c != said
                    && !Choice.languages.contains { l in
                        player.written(l) == c || (c.machine && player.has(l) && Tongue.base(l) == Tongue.base(c.lang))
                    }
            } ?? []
        Toggle("Off", isOn: Binding(get: { !player.subtitles }, set: { _ in player.subtitles = false }))
        // A preferred language that this video lacks: what is seen then is the original.
        Toggle(
            said.map { "Original (\($0.name.replacing(" (auto-generated)", with: "")))" } ?? "Original",
            isOn: Binding(
                get: {
                    player.subtitles && player.worded == nil
                        && player.wording.map {
                            (player.has($0) || player.able.contains($0)) && Tongue.base($0) != player.spoken
                        } != true
                }, set: { _ in player.read(in: nil, nil) }))
        ForEach(
            Choice.languages.filter {
                Tongue.base($0) != player.spoken && (player.has($0) || player.able.contains($0))
            }, id: \.self
        ) { l in Toggle(Tongue.name(l) + (player.has(l) ? "" : " (Translated)"), isOn: on(l, nil)) }
        if !others.isEmpty {
            Divider()
            ForEach(others, id: \.self) { c in Toggle(c.name, isOn: on(nil, c)) }
        }
    }
    private func on(_ l: String?, _ c: Caption?) -> Binding<Bool> {
        Binding(
            get: { player.subtitles && player.wording == l && player.worded == c }, set: { _ in player.read(in: l, c) })
    }
}
/// Red while what is seen is what happens now.
struct LiveDot: View {
    @Here private var lib
    var body: some View {
        let p = lib.player.place
        Circle().fill(p.length - p.seconds < 20 ? AnyShapeStyle(red) : AnyShapeStyle(.white.opacity(0.5))).frame(
            width: 8, height: 8)
    }
}
struct Subtitle: View {
    @Here private var lib
    var size: CGFloat
    var body: some View {
        let l = lib.player.place.line
        if !l.isEmpty {
            Text(l).font(.system(size: z(size), weight: .medium)).multilineTextAlignment(.center).foregroundStyle(
                .white
            ).padding(.horizontal, 10).padding(.vertical, 5).background(
                .black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Comes with a sponsor, stands some seconds, then only with the controls.
/// It stands over the controls and is of their size: it grew with the letters of the whole window, and at 150 % was
/// half as big again as the bar under it.
struct SkipButton: View {
    var player: Player
    @Environment(\.bar) private var bar
    /// Skipped by itself a moment ago: the way back.
    private var back: Bool { player.gap == nil }
    var body: some View {
        Button {
            if back { player.back() } else { player.pass() }
        } label: {
            HStack(spacing: 6 * bar) {
                Text(back ? "Undo Skip" : "Skip Sponsor")
                Image(systemName: back ? "arrow.uturn.backward" : "forward.fill").font(.system(size: 9 * bar))
            }
            .font(.system(size: 12 * bar, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12 * bar)
            .frame(height: 28 * bar).contentShape(Capsule())
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule()).hand().help(
            back ? "Undo Skip (⌘Z)" : "Skip Sponsor (Return)"
        ).environment(\.colorScheme, .dark)
    }
}

struct VideoBox: View {
    @Here private var lib
    private var player: Player { lib.player }
    var w: Watching
    @State private var awake = true
    @State private var held = false  // the timeline is being dragged
    @State private var onBar = false  // the pointer rests on the controls
    @State private var menu = false  // the speeds are open
    @State private var stir = 0  // each move of the pointer
    @State private var called = Date.distantPast  // a key has asked for the controls
    @State private var away = false  // it is beside the picture, over the comments
    var body: some View {
        // On the whole screen the comments stand beside the picture, not over it, a quarter of the screen as at
        // YouTube: a third was too wide.
        GeometryReader { g in
            let panel =
                lib.whole && (lib.side || w.marking)
                ? min(z(400), g.size.width * (0.23 + 0.06 * min(1, max(0, Scale.shared.k - 1)))) : 0
            HStack(spacing: 0) {
                film.frame(width: g.size.width - panel)
                if panel > 0 {
                    Group { if w.marking { ChaptersPanel(w: w) } else { SidePanel(w: w) } }.environment(\.far, 1.1)
                        .frame(width: panel).environment(\.colorScheme, .dark).transition(.move(edge: .trailing))
                }
            }
        }.background(.black).clipShape(RoundedRectangle(cornerRadius: lib.whole ? 0 : 12, style: .continuous))
    }
    private var film: some View {
        let shown =
            !player.advert
            && (awake || held || menu || (onBar && !lib.whole) || player.fresh || player.ended
                || (player.wants && !player.playing && !player.waiting))  // the last: stopped by the Mac's sleep
        return GeometryReader { g in
            ZStack {
                Color.black
                Stage(player: w.player).opacity(player.fault != nil && player.height == 0 ? 0 : 1)
                // Until Play is pressed the cover stands over it, as on YouTube, while the video is made ready behind
                // it. (YouTube's page draws only what is not hidden, so it is covered, not hidden.)
                if player.fresh || player.height == 0, player.fault == nil, !player.advert {
                    let wide = min(g.size.width, g.size.height * 16 / 9)
                    ZStack {
                        Color.black
                        if w.video.tall == true {
                            Picture(short: w.video.id).frame(width: g.size.height * 9 / 16, height: g.size.height)
                                .clipped()
                        } else {
                            Picture(cover: w.video.id).frame(width: wide, height: wide * 9 / 16).clipped()
                        }
                    }.transition(.opacity)
                }
                if player.waiting, player.wants || !player.fresh, player.fault == nil {
                    ProgressView().controlSize(.large).environment(\.colorScheme, .dark)
                }
                if let f = player.fault {
                    VStack(spacing: 14) {
                        Text(f).font(.system(size: z(15), weight: .medium)).multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                        HStack {
                            Button("Try Again") {
                                player.again()
                                w.again()
                            }
                            if Fault.isAged(f) { Button("Check for Updates…") { Updates.shared.check() } }
                            if player.barred, lib.signed.isEmpty { Button("Sign In with Google") { lib.signIn(nil) } }
                        }.controlSize(.large)
                    }.padding(40).environment(\.colorScheme, .dark)
                }
            }
            .contentShape(Rectangle()).contextMenu { VideoMenu(video: w.video, film: true) }
            .gesture(TapGesture(count: 2).onEnded { lib.whole.toggle() })
            .simultaneousGesture(TapGesture().onEnded { if !player.advert { player.toggle() } })
            .overlay(alignment: .topLeading) {
                if lib.whole, shown {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.video.title).font(.system(size: z(17), weight: .bold)).lineLimit(1)
                        Text(w.video.channel).font(.system(size: z(13), weight: .medium)).opacity(0.8)
                    }.foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 6).padding(24)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            // The toolbar is not there on the whole screen, so the account stands in its corner with the rest.
            .overlay(alignment: .topTrailing) {
                if lib.whole, shown { Account(side: 34).padding(24).onHover { onBar = $0 }.transition(.opacity) }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 12) {
                    Subtitle(size: max(14, g.size.height * 0.032)).allowsHitTesting(false)
                    // Big letters make the row bigger only as far as the line keeps a third of it (at 620 it was left a
                    // sixth); in a small window the signs give way.
                    if shown, player.fault == nil {
                        Controls(w: w, held: $held).environment(
                            \.bar, min(Scale.shared.k, max(0.82, g.size.width / 800))
                        ).environment(\.film, g.size.width).onHover { onBar = $0 }.transition(.opacity)
                    }
                }.padding(lib.whole ? 24 : 14)
            }
            // Over the place of the controls and, if they are on, of two lines of subtitles, so that whatever comes or
            // goes there it stays where the hand is.
            .overlay(alignment: .bottomTrailing) {
                if player.gap != nil && (shown || player.offers) || player.undoes != nil, player.fault == nil {
                    SkipButton(player: player).environment(\.bar, min(Scale.shared.k, max(0.82, g.size.width / 800)))
                        .padding(.trailing, lib.whole ? 24 : 14).padding(
                            .bottom,
                            (lib.whole ? 24 : 14) + 46 * min(Scale.shared.k, max(0.82, g.size.width / 800)) + 12
                                + (player.subtitles ? z(max(14, g.size.height * 0.032)) * 2.5 + 22 : 0)
                        ).transition(.opacity)
                }
            }
            .translationTask(player.lacking) { s in
                nonisolated(unsafe) let s = s
                try? await s.prepareTranslation()
                player.fetched()
            }
            .coordinateSpace(.named("film"))
            .animation(Motion.over, value: shown).animation(Motion.over, value: player.fresh).animation(
                Motion.over, value: player.gap != nil && (shown || player.offers) || player.undoes != nil
            )
            .onContinuousHover {
                if case .active = $0 {
                    awake = true
                    stir += 1
                    away = false
                } else {
                    away = true
                    if called < .now - 1 { awake = false }
                }
            }  // the layout of the whole screen sends a parting of its own, late
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                menu = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                menu = false
                awake = true
                stir += 1
            }
            .onChange(of: shown) { if !shown { onBar = false } }
            // The controls go away three seconds after the pointer has stopped, paused too (one stops to look at the
            // picture), and on the whole screen the pointer with them.
            .onChange(of: player.called) {
                called = .now
                awake = true
                stir += 1
            }.onChange(of: player.wants) {
                if !player.wants {
                    awake = true
                    stir += 1
                }
            }
            .task(id: stir) {
                try? await Task.sleep(for: .seconds(Motion.controls))
                if !Task.isCancelled {
                    awake = false
                    if lib.whole, !player.fresh, !player.ended, !held, !menu, !away {
                        NSCursor.setHiddenUntilMouseMoves(true)
                    }
                }
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var film: CGFloat = 640  // how wide the picture is, for what stands over it
    @Entry var far: CGFloat = 1  // bigger letters for the whole screen, seen from the sofa
    @Entry var flows = false  // the comments go on with the page, an answer is written under its comment
}

struct CommentView: View {
    @Here private var lib
    var c: Comment, w: Watching, deep = false
    @State private var asked = false
    @State private var turning: TranslationSession.Configuration?
    @Environment(\.far) private var far
    @Environment(\.flows) private var flows
    private var count: String {
        let n = c.liked ? c.likesWith : c.likes
        return n == "0" ? "" : n
    }
    private var thumb: some View {
        let i = c.liked ? "hand.thumbsup.fill" : "hand.thumbsup"
        return HStack(spacing: 4) {
            Image(systemName: i).becomes(i)
            if !count.isEmpty { Text(count) }
        }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Face(url: c.art, side: (deep ? 22 : 28) * far)
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(c.author).fontWeight(.semibold).foregroundStyle(
                            c.own ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
                        ).lineLimit(1).pointerStyle(c.channelID == nil ? nil : .link).help(
                            c.channelID == nil ? "" : "Go to Channel"
                        ).contextMenu { if let i = c.channelID { PlaceMenu(to: .channel(i), name: c.author) } }
                            .onTapGesture { if let i = c.channelID { lib.visit(i) } }.onHover {
                                if let i = c.channelID { lib.nav.point(.screen(.channel(i), c.author), $0) }
                            }
                            .accessibilityLabel(c.own ? "\(c.author), the video’s author" : c.author)
                        Text(c.when).foregroundStyle(.secondary).lineLimit(1)
                        if c.pinned {
                            Image(systemName: "pin.fill").foregroundStyle(.secondary).help("Pinned").accessibilityLabel(
                                "Pinned")
                        }
                    }.font(.system(size: z(11 * far)))
                    Folded(text: w.words(c), size: 13 * far)
                    HStack(spacing: 14) {
                        if w.who != nil, c.like != nil {
                            // The place to press is larger than the small sign, with nothing moved by it.
                            Button {
                                w.like(c)
                            } label: {
                                thumb.foregroundStyle(c.liked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    .padding(6)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain).hand().help(c.liked ? "Remove Like" : "Like").accessibilityLabel(
                                c.liked ? "Remove Like" : "Like"
                            ).padding(-6)
                        } else if !count.isEmpty {
                            thumb
                        }
                        if let h = c.loved {
                            Image(systemName: "heart.fill").foregroundStyle(red).help(h).accessibilityLabel(h)
                        }
                        if w.who != nil, c.answer != nil {
                            Button("Reply") {
                                withAnimation(Motion.move) {
                                    if w.editing != nil { w.edit(nil) }
                                    w.answering = c
                                }
                            }.buttonStyle(.plain).hand()
                        }
                        if let t = c.turn {
                            Button {
                                if w.turned.remove(c.id) != nil { return }
                                if w.said[c.id] != nil {
                                    w.turned.insert(c.id)
                                } else if turning == nil {
                                    turning = .init(
                                        source: Interpreter.tongue(t.from), target: Interpreter.tongue(t.to))
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(w.turned.contains(c.id) ? "Show Original" : "Translate")
                                    if turning != nil { ProgressView().controlSize(.mini) }
                                }
                            }.buttonStyle(.plain).hand()
                        }
                        if c.change != nil { Button("Edit") { w.edit(c) }.buttonStyle(.plain).hand() }
                        if c.drop != nil {
                            Button("Delete") { asked = true }.buttonStyle(.plain).hand().confirmationDialog(
                                "Delete the comment?", isPresented: $asked
                            ) { Button("Delete", role: .destructive) { w.drop(c) } }
                        }
                        if c.replies > 0, c.more != nil {
                            Button {
                                w.unfold(c)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(c.replies == 1 ? "1 reply" : "\(c.replies) replies")
                                    if w.asking.contains(c.id), w.answers[c.id] == nil || w.answers[c.id] == c.tail {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(
                                            systemName: w.answers[c.id] == nil || w.teased.contains(c.id)
                                                ? "chevron.down" : "chevron.up")
                                    }
                                }
                            }.buttonStyle(.plain).hand()
                        }
                    }.font(.system(size: z(11 * far))).foregroundStyle(.secondary).padding(.top, 1)
                }
                // The one a link leads to; its answers are not it.
                .frame(maxWidth: .infinity, alignment: .leading).background {
                    if c.linked == true {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.tint.opacity(0.14)).padding(-6)
                    }
                }
                if flows, w.answering?.id == c.id || w.editing?.id == c.id {
                    Composer(w: w).padding(.top, 8).transition(.room)
                }
                if let l = w.answers[c.id] {
                    VStack(alignment: .leading, spacing: 12) { ForEach(l) { CommentView(c: $0, w: w, deep: true) } }
                        .padding(.top, 8).transition(.room)
                }
            }
            Spacer(minLength: 0)
        }
        // The Mac's own translator; a language it has yet to fetch it asks about by itself.
        .translationTask(turning) { s in
            nonisolated(unsafe) let s = s
            do {
                w.said[c.id] = try await s.translate(c.text).targetText
                w.turned.insert(c.id)
            } catch {
                if !Task.isCancelled, (error as? CocoaError)?.code != .userCancelled {
                    Word.shared.say("The comment could not be translated.")
                }
            }
            turning = nil
        }
    }
}

struct ChatLine: View {
    @Here private var lib
    var l: Line, w: Watching
    @Environment(\.far) private var far
    @State private var here = 0  // how many of its little pictures have come
    @State private var over = false
    var body: some View {
        let gone = l.gone == true
        HStack(alignment: .top, spacing: 8) {
            Face(url: l.art, side: 20 * far).hand().onTapGesture { if let c = l.channelID { lib.visit(c) } }.onHover {
                if let c = l.channelID { lib.nav.point(.screen(.channel(c), l.author), $0) }
            }.help("Go to Channel").contextMenu {
                if let c = l.channelID { PlaceMenu(to: .channel(c), name: l.author) }
            }
            // One that was deleted stays, struck out.
            Text(
                "\(l.rank == "MODERATOR" ? Text("\(Image(systemName: "wrench.adjustable.fill")) ").foregroundStyle(.secondary) : Text(""))\(Text(name).fontWeight(.semibold))\(Text(l.paid.map { "  \($0)" } ?? "").fontWeight(.semibold).foregroundStyle(red))  \(gone ? words.strikethrough().foregroundStyle(.secondary) : words)"
            ).font(.system(size: z(13 * far))).fixedSize(horizontal: false, vertical: true).help(gone ? "Deleted" : "")
                .contextMenu {
                    if w.talk.pen != nil {
                        Button("Reply", systemImage: "arrowshape.turn.up.left") { w.talk.answer(l) }
                    }
                    Button("Copy", systemImage: "doc.on.doc") { clip(l.text) }
                    if let c = l.channelID {
                        Divider()
                        PlaceMenu(to: .channel(c), name: l.author)
                    }
                }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .overlay(alignment: .topTrailing) {
            if over, w.talk.pen != nil {
                Button("Reply", systemImage: "arrowshape.turn.up.left") { w.talk.answer(l) }.labelStyle(.iconOnly)
                    .buttonStyle(.plain).font(.system(size: z(11 * far))).frame(width: z(24), height: z(20)).background(
                        .regularMaterial, in: RoundedRectangle(cornerRadius: 6)
                    ).hand().help("Reply").transition(.opacity)
            }
        }.onHover { over = $0 }.animation(Motion.hover, value: over)  // over the button too
        .task {
            for u in Set(l.signs.values) where Pictures.shared.ready(u) == nil {
                if let i = await Pictures.shared.load([u], u, 32) {
                    i.size = NSSize(width: 16, height: 16)
                    here += 1
                }
            }
        }
    }
    /// The name leads to the channel.
    private var name: AttributedString {
        var a = AttributedString(l.author)
        a.foregroundColor = l.rank == "OWNER" ? .accentColor : .secondary
        if let c = l.channelID { a.link = URL(string: "vidimus-channel:" + c) }
        return a
    }
    private var words: Text {
        guard !l.signs.isEmpty else { return Text(rich(l.text)) }
        _ = here
        var out = Text("")
        var left = l.text[...]
        while let (r, u) = l.signs.compactMap({ s in left.range(of: s.key).map { ($0, s.value) } }).min(by: {
            $0.0.lowerBound < $1.0.lowerBound
        }) {
            let before = Text(rich(String(left[..<r.lowerBound])))
            if let i = Pictures.shared.ready(u) {
                out = Text("\(out)\(before)\(Text(Image(nsImage: i)).baselineOffset(-3))")
            } else {
                out = Text("\(out)\(before) ")
            }
            left = left[r.upperBound...]
        }
        return Text("\(out)\(Text(rich(String(left))))")
    }
}

/// Where a comment or an answer is written.
struct Composer: View {
    @Bindable var w: Watching
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if w.editing != nil {
                HStack {
                    Text("Edit Comment")
                    Button("Cancel", systemImage: "xmark") { w.edit(nil) }.labelStyle(.iconOnly).buttonStyle(.plain)
                        .help("Cancel")
                }.font(.system(size: z(11))).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            if let a = w.answering {
                HStack {
                    Text("Reply to \(a.author)").lineLimit(1)
                    Button("Cancel", systemImage: "xmark") { withAnimation(Motion.move) { w.answering = nil } }
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("Cancel")
                }.font(.system(size: z(11))).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if let p = w.who { Account.face(p, z(24)).padding(.bottom, z(4)).help(p.name) }
                TextField("Comment", text: $w.draft, axis: .vertical).textFieldStyle(.plain).font(.system(size: z(13)))
                    .lineLimit(1...6).focused($typing).onSubmit { w.send() }.padding(.vertical, z(8))
                if w.sending {
                    ProgressView().controlSize(.small).frame(width: z(24), height: z(32))
                } else if !w.draft.isEmpty {
                    Button("Send", systemImage: "arrow.up.circle.fill") { w.send() }.labelStyle(.iconOnly).buttonStyle(
                        .plain
                    ).font(.system(size: z(20))).foregroundStyle(red).frame(height: z(32)).help("Send")
                }
            }.padding(.leading, w.who == nil ? 12 : 6).padding(.trailing, 12).background(
                .quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.onChange(of: w.answering, initial: true) { old, new in
            if new != nil, old != new || w.draft.isEmpty { typing = true }
        }.onChange(of: w.editing, initial: true) { if w.editing != nil { typing = true } }
    }
}
struct SortPicker: View {
    var w: Watching
    var body: some View {
        if w.sorts.count > 1, !w.comments.isEmpty {
            Picker("", selection: Binding(get: { w.sort }, set: { w.order($0) })) {
                ForEach(w.sorts, id: \.name) { Text($0.name).tag($0.name) }
            }.pickerStyle(.menu).labelsHidden().buttonStyle(.borderless).fixedSize().tint(.secondary)
        }
    }
}
struct CommentRows: View {
    var w: Watching
    var body: some View {
        ForEach(w.comments) { CommentView(c: $0, w: w) }
        if w.loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else if let f = w.fault {
            HStack {
                Text(f).foregroundStyle(.secondary)
                Button("Try Again") { w.more() }
            }.font(.system(size: z(12)))
        }
    }
}
/// The comments as a part of the page, under the description.
struct Discussion: View {
    var w: Watching
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("Comments").font(.system(size: z(15), weight: .semibold))
                if !w.count.isEmpty { Text(w.count).font(.system(size: z(13))).foregroundStyle(.secondary) }
                SortPicker(w: w)
            }.frame(height: z(24))
            if w.canWrite, w.answering == nil, w.editing == nil { Composer(w: w) }
            if w.comments.isEmpty {
                if w.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if let f = w.fault {
                    HStack {
                        Text(f).foregroundStyle(.secondary)
                        Button("Try Again") { w.again() }
                    }.font(.system(size: z(12)))
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 16) { CommentRows(w: w) }
            }
        }.environment(\.flows, true)
    }
}

struct ChatView: View {
    var w: Watching
    @Environment(\.far) private var far
    @FocusState private var typing: Bool
    var body: some View {
        let talk = w.talk
        return VStack(spacing: 0) {
            if talk.lines.isEmpty {
                Group { if w.talk.heard { Color.clear } else { ProgressView() } }.frame(
                    maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) { ForEach(w.talk.lines) { ChatLine(l: $0, w: w) } }
                        .padding(
                            .horizontal, 14
                        ).padding(.bottom, 12).background { Holds() }
                }.defaultScrollAnchor(.bottom).scrollIndicators(.never).modifier(Fades())
            }
            // The field has its place before the key to write comes: a list made lower under lines already drawn was
            // seen in one place and felt in another.
            if w.talk.pen != nil || w.talk.awaits {
                field.disabled(w.talk.pen == nil)
            } else if let t = w.talk.shut {
                Text(t).font(.system(size: z(12 * far))).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let p = w.who { Account.face(p, z(24)).padding(.bottom, z(4)).help(p.name) }
            TextField("Chat", text: Bindable(w.talk).line, axis: .vertical).textFieldStyle(.plain).font(
                .system(size: z(13 * far))
            )
            .lineLimit(1...4).focused($typing).onSubmit { w.talk.say() }.padding(.vertical, z(8))
            .onChange(of: w.talk.line) {
                if w.talk.line.count > w.talk.most { w.talk.line = String(w.talk.line.prefix(w.talk.most)) }
            }
            if w.talk.saying {
                ProgressView().controlSize(.small).frame(width: z(24), height: z(32))
            } else if !w.talk.line.isEmpty {
                Button("Send", systemImage: "arrow.up.circle.fill") { w.talk.say() }.labelStyle(.iconOnly).buttonStyle(
                    .plain
                ).font(.system(size: z(20))).foregroundStyle(red).frame(height: z(32)).hand().help("Send")
            }
        }.padding(.leading, 6).padding(.trailing, 12).background(
            .quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        ).padding(10).background { Still() }
            .onChange(of: w.talk.aiming) { typing = true }
    }
}

/// The chapters, as YouTube lists them beside the video: a picture of the moment, the name, the time; the one that is
/// on is marked, and the list goes along with it.
/// A press goes there. In the window as high as its rows, at most as the picture; on the whole screen the height of the
/// screen.
struct ChaptersPanel: View {
    @Here private var lib
    var w: Watching, high: CGFloat? = nil, headed = true  // headed: its name stands over it; else the switch does
    @Environment(\.far) private var far
    @State private var now = 0
    @State private var over = false  // the pointer is on the list: it does not move under it
    @State private var place = ScrollPosition()
    private var row: CGFloat { z((lib.whole ? 58 : 66) * far) }
    var body: some View {
        let all = w.chapters
        let room = high.map { $0 - (headed ? QueuePanel.head : 0) - 8 }
        VStack(spacing: 0) {
            if headed {
                Text("Chapters").font(.system(size: z(15), weight: .semibold)).frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(.horizontal, 14).frame(height: QueuePanel.head).background { Still() }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(all.enumerated()), id: \.offset) { i, c in
                        ChapterRow(c: c, on: i == now, wide: z((lib.whole ? 84 : 100) * far)).frame(height: row)
                    }
                }.padding(.bottom, 8).background { Holds() }
            }.frame(height: room.map { min($0, CGFloat(all.count) * row + 8) }).scrollPosition($place).scrollIndicators(
                .never
            ).scrollBounceBehavior(.basedOnSize).modifier(Fades())
        }
        .onHover { over = $0 }
        .background { Pace(all: all, now: $now) }
        // The chapter before it is seen too.
        .onAppear { place.scrollTo(y: max(0, CGFloat(at(all) - 1) * row)) }
        .onChange(of: now) {
            if !over { withAnimation(Motion.move) { place.scrollTo(y: max(0, CGFloat(now - 1) * row)) } }
        }
    }
    private func at(_ all: [Chapter]) -> Int { all.lastIndex { $0.at <= lib.player.place.seconds + 0.3 } ?? 0 }
    /// The one thing here that looks at the clock, so the list itself is drawn anew only when the chapter changes.
    private struct Pace: View {
        @Here private var lib
        var all: [Chapter]
        @Binding var now: Int
        var body: some View {
            let i = all.lastIndex { $0.at <= lib.player.place.seconds + 0.3 } ?? 0
            Color.clear.onChange(of: i, initial: true) { now = i }
        }
    }
}
private struct ChapterRow: View {
    @Here private var lib
    var c: Chapter, on: Bool, wide: CGFloat
    @Environment(\.far) private var far
    @State private var over = false
    @State private var image: CGImage?
    var body: some View {
        let p = lib.player
        let number = p.video.flatMap { p.scenes.number(c.at + 1, $0, p.reel?.board) }
        Button {
            p.seek(c.at)
            p.play()
        } label: {
            HStack(spacing: 10) {
                if number != nil || p.reel == nil {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary).overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                    }.frame(width: wide, height: wide * 9 / 16).clipShape(
                        RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    if !c.title.isEmpty {
                        Text(c.title).font(.system(size: z(13 * far), weight: on ? .semibold : .regular)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Text(clock(Int(c.at))).font(.system(size: z(11 * far)).monospacedDigit()).foregroundStyle(
                        .secondary)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(maxHeight: .infinity)
                .background(
                    on
                        ? AnyShapeStyle(.quaternary)
                        : over ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                ).padding(.horizontal, 6).contentShape(.rect)
        }
        .buttonStyle(.plain).hand().onHover { over = $0 }.animation(Motion.hover, value: over).help(c.title)
        .contextMenu {
            if let v = p.video {
                LinkItems(address: "https://youtu.be/\(v.id)?t=\(Int(c.at))")
                // The window opens with this chapter already meant.
                if !p.live, let all = lib.watching?.chapters, let n = all.firstIndex(of: c) {
                    Divider()
                    Button("Download Chapter…", systemImage: "arrow.down.circle") {
                        DownloadWindow.show(
                            Ordering(
                                [v], part: c.at...max(c.at + 1, n + 1 < all.count ? all[n + 1].at : p.place.length)),
                            lib)
                    }
                }
            }
        }
        // A second later than the cut itself, where the picture is still of the chapter before.
        .task(id: number) {
            if number != nil, let v = p.video, let i = await p.scenes.picture(c.at + 1, v, p.reel?.board),
                !Task.isCancelled
            {
                image = i
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The rows of a list with a scroll of its own fade at its two ends, so that a cut one does not look like one lying
/// under the heading.
struct Fades: ViewModifier {
    @State private var cut = [false, false]  // something is above, something below
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: [Bool].self) { g in
                [g.visibleRect.minY > 2, g.contentSize.height - g.visibleRect.maxY > 2]
            } action: { _, n in
                cut = n
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [cut[0] ? .clear : .black, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: z(10))
                    Rectangle()
                    LinearGradient(colors: [.black, cut[1] ? .clear : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: z(10))
                }
            }
    }
}

/// On the whole screen the comments or the chat stand beside the picture, with a scroll of their own.
struct SidePanel: View {
    @Here private var lib
    @Bindable var w: Watching
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if w.page?.replay == true {
                    Picker("", selection: $w.chatting) {
                        Text("Comments").tag(false)
                        Text("Chat").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                } else {
                    Text(w.chatting ? "Chat" : "Comments").font(.system(size: z(15), weight: .semibold))
                    if !w.chatting, !w.count.isEmpty {
                        Text(w.count).font(.system(size: z(13))).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !w.chatting { SortPicker(w: w) }
            }.frame(height: z(24)).padding(14)
            if w.chatting { ChatView(w: w) } else { comments }
        }.modifier(Links())
    }
    @ViewBuilder private var comments: some View {
        if w.comments.isEmpty {
            Group {
                if w.loading {
                    ProgressView()
                } else if w.page == nil, lib.player.fault != nil {
                    Color.clear
                } else if let f = w.fault {
                    VStack(spacing: 10) {
                        Text(f).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Try Again") { w.again() }
                    }
                } else {
                    Color.clear.accessibilityLabel("No Comments")
                }
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    CommentRows(w: w)
                    Color.clear.frame(height: 1).onAppear { w.more() }.id(w.comments.count)
                }.padding(.horizontal, 14).padding(.bottom, 10)
            }.scrollIndicators(.never)
        }
        if w.canWrite { Composer(w: w).padding(12) }
    }
}

/// The list the video was opened from, as high as its videos, and never higher than the picture: a longer one scrolls
/// in itself.
struct QueuePanel: View {
    @Here private var lib
    var list: Screen, now: String, high: CGFloat
    static var row: CGFloat { z(66) }
    static var head: CGFloat { z(48) }
    @State private var place = ScrollPosition()
    var body: some View {
        let all = lib.videos(list)
        let at = all.firstIndex { $0.id == now }
        let room = high - Self.head - 8
        let fits = CGFloat(all.count) * Self.row <= room
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(lib.title(list)).font(.system(size: z(15), weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(
                    (at.map { "\($0 + 1) / " } ?? "") + "\(all.count)"
                        + (list != .downloads && lib.feed(list).next != nil ? "+" : "")
                ).font(.system(size: z(13)).monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).frame(height: Self.head).background { if !fits { Still() } }
            // One that is whole on the screen has no scroll of its own, so over it too the page moves.
            if fits {
                VStack(spacing: 0) { rows(all) }
            } else {
                ScrollView { LazyVStack(spacing: 0) { rows(all) }.background { Holds() } }.frame(
                    height: max(Self.row, room)
                ).scrollPosition($place)
                    .onScrollGeometryChange(for: Near.self) {
                        Near(
                            near: $0.contentSize.height - $0.visibleRect.maxY < 800,
                            high: $0.contentSize.height.rounded())
                    } action: { _, n in
                        if n.near, list != .downloads { lib.more(list) }
                    }
                    // The open video stands second from the top: what was before it is seen too.
                    .onAppear { if let at { place.scrollTo(y: max(0, CGFloat(at - 1) * Self.row)) } }
            }
        }.padding(.bottom, 8).background(
            .quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private func rows(_ all: [Video]) -> some View {
        ForEach(all) { QueueRow(video: $0, on: $0.id == now).frame(height: Self.row) }
    }
}
/// What YouTube recommends beside the video, for those who want it: as long as it is, a part of the page. It is no
/// list: Next does not go through it.
struct Offers: View {
    var w: Watching
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(w.offered) { QueueRow(video: $0, on: false, alone: true).frame(height: z(76), alignment: .top) }
        }.transition(.opacity).animation(Motion.over, value: w.offered.isEmpty)
    }
}
struct QueueRow: View {
    var video: Video, on: Bool, alone = false
    @State private var over = false
    var body: some View {
        HStack(alignment: alone ? .top : .center, spacing: 10) {
            Thumb(video: video).frame(width: z(100))
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.system(size: z(13), weight: on ? .semibold : .regular)).lineLimit(2).help(
                    video.title)
                Text(video.channel).font(.system(size: z(11))).foregroundStyle(.secondary).lineLimit(1)
                if alone { Text(video.info).font(.system(size: z(11))).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(maxHeight: .infinity, alignment: alone ? .top : .center)
        .background(
            on ? AnyShapeStyle(.quaternary) : over ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, alone ? 0 : 6).modifier(Touch(video: video, marks: false, alone: alone, over: $over))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One page, which moves as a whole: the video, what is told about it, the comments; at the right the list it was
/// opened from, a stream's chat.
struct WatchView: View {
    @Here private var lib
    var w: Watching
    @State private var place = ScrollPosition(edge: .top)
    var body: some View {
        // One layout for the window and for the whole screen, so that the picture itself is never made anew.
        let whole = lib.whole
        let chat = w.hasChat
        let listed = lib.queue != nil && !lib.reeling
        let offers = !lib.reeling && Store.shared.recommends(w.who) && lib.queue != .downloads
        let beside = !whole && (listed || chat || w.marking || offers)
        let gap: CGFloat = 16
        GeometryReader { g in
            // Big letters in a small window: the list and the chat go under the text, as YouTube does it in a narrow
            // window.
            let room = g.size.width - 2 * gap
            let side = min(z(420), max(z(300), room * 0.27))
            let under = beside && room - side - gap < z(440)
            let most = room - (beside && !under ? side + gap : 0)
            // The title, the channel and the beginning of the text always fit under the picture, but for the biggest
            // letters.
            let high =
                whole ? g.size.height : max(120, min(most * 9 / 16, g.size.height - min(z(212), g.size.height * 0.45)))
            let wide = whole ? g.size.width : max(high * 16 / 9, min(most, z(640)))
            ScrollViewReader { page in
                ScrollView {
                    HStack(alignment: .top, spacing: gap) {
                        VStack(alignment: .leading, spacing: 0) {
                            VideoBox(w: w).frame(width: wide, height: high)
                            if !whole {
                                about.modifier(Links())
                                // Under the text the picture is no measure: with big letters in a small window it is a
                                // stamp, and the panel showed one row. A strip of the page is left to scroll it by.
                                if under, listed || chat || w.marking {
                                    panels(
                                        chat,
                                        min(
                                            max(high, Scale.shared.k > 1.1 ? g.size.height * 0.8 : 0),
                                            z(66) * 5 + z(48) + 8), gap
                                    )
                                    .padding(
                                        .top, 14)
                                }
                                discussion.modifier(Links())
                                if under, offers { Offers(w: w).padding(.top, 14) }
                            }
                        }.frame(width: wide)
                        if beside, !under {
                            VStack(spacing: gap) {
                                if listed || chat || w.marking { panels(chat, high, gap) }
                                if offers { Offers(w: w) }
                            }.frame(width: side)
                        }
                    }.padding(whole ? 0 : gap).frame(maxWidth: .infinity)
                }
                .scrollDisabled(whole).scrollIndicators(whole ? .never : .automatic).scrollPosition($place)
                .onScrollGeometryChange(for: Near.self) {
                    Near(
                        near: $0.contentSize.height - $0.visibleRect.maxY < 1200, high: $0.contentSize.height.rounded())
                } action: { _, n in
                    if n.near, !whole, w.fault == nil { w.more() }
                }
                .onChange(of: whole) { place.scrollTo(edge: .top) }
                .onChange(of: w.due, initial: true) {
                    if w.due, !whole {
                        w.due = false
                        withAnimation(Motion.move) { page.scrollTo("comments", anchor: .top) }
                    }
                }
            }
        }
        .ignoresSafeArea(edges: whole ? .all : [])
    }
    /// What stands beside the picture, as high as it. The chapters and the chat share one place with a switch over it:
    /// each at half the height showed a row or two, cut at both ends, and seemed to lie over one another.
    private func panels(_ chat: Bool, _ high: CGFloat, _ gap: CGFloat) -> some View {
        let list = lib.reeling ? nil : lib.queue
        let both = chat && !w.chapters.isEmpty
        return VStack(spacing: gap) {
            if chat || w.marking {
                VStack(spacing: 0) {
                    if both {
                        Picker(
                            "",
                            selection: Binding(
                                get: { w.marking }, set: { n in withAnimation(Motion.over) { w.marking = n } })
                        ) {
                            Text("Chat").tag(false)
                            Text("Chapters").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).frame(height: QueuePanel.head)
                        .background { Still() }
                    } else if chat {
                        Text("Chat").font(.system(size: z(15), weight: .semibold)).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(.horizontal, 14).frame(height: QueuePanel.head).background { Still() }
                    }
                    // The chat is not made anew by the switch: it goes on being heard, and stays where it was scrolled.
                    ZStack(alignment: .top) {
                        if chat {
                            ChatView(w: w).opacity(w.marking ? 0 : 1).allowsHitTesting(!w.marking).accessibilityHidden(
                                w.marking)
                        }
                        if w.marking {
                            ChaptersPanel(w: w, high: both ? high - QueuePanel.head : high, headed: !both).transition(
                                .opacity)
                        }
                    }
                }.frame(height: chat ? high : nil).background(
                    .quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                ).modifier(Links()).transition(.room)
            }
            if let q = list { QueuePanel(list: q, now: w.video.id, high: high) }
        }
    }
    @ViewBuilder private var discussion: some View {
        // A stream that is on has a chat and no comments.
        if !(w.video.title.isEmpty && w.page == nil && lib.player.fault != nil),
            w.page.map({ $0.chat == nil || $0.replay }) ?? !(lib.player.reel?.live ?? w.video.live)
        {
            Discussion(w: w).id("comments").padding(.top, 20).padding(.bottom, 8)
        }
    }
    @ViewBuilder private var about: some View {
        // A video that never came has nothing to be told or done about it, only its address.
        if w.video.title.isEmpty, w.page == nil, lib.player.fault != nil {
            Text(verbatim: "youtu.be/" + w.video.id).font(.system(size: z(13))).foregroundStyle(.secondary)
                .textSelection(.enabled).padding(.top, 14)
        } else {
            Words(text: w.video.title, size: z(19), weight: .semibold, lines: 2).padding(.top, 14)
            // The buttons beside the channel, or under it where both do not fit.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    owner
                    Spacer(minLength: 12)
                    buttons
                }
                VStack(alignment: .leading, spacing: 10) {
                    owner
                    buttons
                }
                // The biggest letters in the smallest window: the buttons as big as fit, or they pushed the whole page
                // off its left edge.
                ForEach([0.85, 0.7, 0.55] as [CGFloat], id: \.self) { k in
                    VStack(alignment: .leading, spacing: 10) {
                        owner
                        buttons.environment(\.part, k)
                    }
                }
            }.padding(.top, 10)
            if !w.text.isEmpty || !facts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    // Its line is kept from the first, so the text does not move when the numbers come.
                    if !facts.isEmpty || w.fault == nil {
                        Words(text: facts.isEmpty ? " " : facts, size: z(13), weight: .semibold, lines: 2)
                            .accessibilityHidden(facts.isEmpty)
                    }
                    if !w.text.isEmpty { Telling(text: w.text) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
                    .quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                ).padding(.top, 14)
            }
        }
    }
    /// How many have seen it, the day and how long ago: YouTube shows either the day or how long ago.
    private var facts: String {
        w.page.map { [$0.views, $0.date, $0.ago].filter { !$0.isEmpty }.joined(separator: "  ") } ?? ""
    }
    /// With the like just given, where YouTube tells the number whole.
    private func likes(_ on: Bool) -> String? {
        // its place is kept, so that the row does not move when it comes
        guard let p = w.page else { return w.fault == nil ? "" : nil }
        guard !p.likes.isEmpty else { return nil }
        guard let n = Int(p.likes.replacing(",", with: "")), let was = p.liked, was != on else { return p.likes }
        return max(0, n + (on ? 1 : -1)).formatted(.number.locale(Locale(identifier: "en_US")))
    }
    private var owner: some View {
        HStack(spacing: 14) {
            channel
            if let c = w.video.channelID, w.page?.channel != nil {
                Subscribe(id: c, name: w.video.channel, art: w.page?.channel?.art, f: w.page?.follow)
            }
        }
    }
    private var channel: some View {
        Button {
            if let c = w.video.channelID { lib.visit(c) }
        } label: {
            HStack(spacing: 10) {
                Face(url: w.page?.channel?.art, side: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(w.video.channel).font(.system(size: z(13), weight: .medium)).lineLimit(1)
                    Text(w.page?.channel?.subs ?? "").font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(
                        1)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).hand().help("Go to Channel").contextMenu {
            if let c = w.video.channelID { PlaceMenu(to: .channel(c), name: w.video.channel) }
        }.onHover { if let c = w.video.channelID { lib.nav.point(.screen(.channel(c), w.video.channel), $0) } }
    }
    private var buttons: some View {
        let v = w.video
        let on = lib.liked(v.id)
        let not = lib.disliked(v.id)
        let late = lib.holds(.later, v.id)
        return HStack(spacing: 4) {
            Tool(
                name: on ? "Remove Like" : "Like", icon: on ? "hand.thumbsup.fill" : "hand.thumbsup", on: on,
                count: likes(on)
            ) { lib.like(v) }
            Tool(
                name: not ? "Remove Dislike" : "Dislike", icon: not ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                on: not
            ) { lib.dislike(v) }
            Tool(
                name: late ? "Remove from Watch Later" : "Watch Later", icon: late ? "clock.badge.checkmark" : "clock",
                on: late
            ) { lib.later(v) }
            AddTool(video: v)
            if !lib.player.live { DownloadTool(video: v) }
            Tool(name: "Copy Link", icon: "link", tick: true) {
                lib.copy([v])
                return true
            }
            MarkdownTool(video: v)
        }.padding(.horizontal, 8).frame(height: z(38)).glassEffect(.regular, in: Capsule())
    }
}

/// The account's playlists under a sign, as the other buttons beside it.
struct AddTool: View {
    @Here private var lib
    var video: Video
    @Environment(\.part) private var part
    @State private var over = false
    @State private var there: Set<String> = []
    var body: some View {
        if let p = lib.acting {
            Menu {
                let all = lib.decks
                ForEach(all) { d in
                    Toggle(
                        d.name,
                        isOn: Binding(
                            get: { there.contains(d.id) },
                            set: { on in
                                if on { there.insert(d.id) } else { there.remove(d.id) }
                                Store.shared.set(.other(d.id), video, on, p)
                            }))
                }
                if !all.isEmpty { Divider() }
                Button("New Playlist", systemImage: "plus") { lib.newDeck(with: [video]) }
            } label: {
                Image(systemName: "text.badge.plus").font(.system(size: z(16) * part)).foregroundStyle(
                    over ? .primary : .secondary
                ).frame(width: z(34) * part, height: z(34) * part).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(Lit(over: over)).menuIndicator(.hidden).fixedSize().hand().onHover {
                over = $0
            }.help("Add to Playlist").accessibilityLabel("Add to Playlist")
            // Which of them have it already YouTube tells for one video at a time.
            .onChange(of: video.id + p.id) { there = [] }
            .task(id: "\(video.id) \(p.id) \(Store.shared.decked)") {
                if let t = try? await YouTube.shared.holders(video.id, who: p), !Task.isCancelled { there = t }
            }
        }
    }
}
