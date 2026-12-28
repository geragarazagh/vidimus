import AppKit
import SwiftUI

/// The top of a channel's page: its banner and its face, each to be looked at whole, what it says of itself and where it leads.
struct ChannelHead: View {
    @Here private var lib
    var c: Channel, about: About?, follow: Follow?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 2560 by 423: the strip of the banner YouTube's own site shows; the whole of it is behind the click.
            if let b = c.banner { Press(name: "Banner") { lib.look(b, "\(c.name) banner") } label: { Color.clear.aspectRatio(2560 / 423, contentMode: .fit).overlay { Picture(wide: b) }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) } }
            HStack(alignment: .top, spacing: 18) {
                Press(name: "Avatar") { if let a = c.art { lib.look(a, c.name) } } label: { Face(url: c.art, side: 96) }
                VStack(alignment: .leading, spacing: 5) {
                    Words(text: c.name, size: z(24), weight: .bold, lines: 1)
                    Words(text: ([c.handle, c.subs] + (about?.facts ?? [])).filter { !$0.isEmpty }.joined(separator: "  "), size: z(13), tint: .secondaryLabelColor, lines: 2)
                    if !c.text.isEmpty { Telling(text: c.text, tint: .secondaryLabelColor).padding(.top, 3) }
                    // The links come a moment after the rest; their line is there from the start, so nothing below moves.
                    ScrollView(.horizontal) {
                        HStack(spacing: 16) { ForEach(about?.links ?? [], id: \.self) { l in Link(l.name.isEmpty ? l.shown : l.name, destination: l.url).foregroundStyle(red).help(l.shown).hand().contextMenu { Button("Copy Link", systemImage: "link") { clip(l.url.absoluteString) } } } }.font(.system(size: z(13), weight: .medium))
                    }.scrollIndicators(.never).frame(height: z(22))
                }
                Spacer(minLength: 0)
                Subscribe(id: c.id, name: c.name, art: c.art, f: follow)
            }
        }.modifier(Links())
    }
}

/// Subscribe; once it is done, the same button opens what the bell is to ring for and the way out.
struct Subscribe: View {
    @Here private var lib
    var id: String, name: String, art: String?, f: Follow?
    var body: some View {
        // One's own channel has no such button: YouTube gives no keys for it. Until they come nothing is shown, but to a guest, whom it asks to sign in.
        if f == nil, lib.acting != nil, !lib.follows(id) { EmptyView() }
        else if lib.follows(id) || f?.on == true {
            Menu {
                ForEach(f?.bells ?? [], id: \.name) { b in Toggle(isOn: Binding(get: { b.on }, set: { _ in lib.ring(b, of: id) })) { Label(b.name, systemImage: Self.sign(b.name)) } }
                if f?.bells.isEmpty == false { Divider() }
                Button("Unsubscribe", systemImage: "person.crop.circle.badge.minus") { lib.follow(id, name, art, false, f) }
            } label: { Pill(name: "Subscribed", icon: Self.sign(f?.bells.first(where: \.on)?.name ?? "")) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand()
        } else { Button { lib.follow(id, name, art, true, f) } label: { Pill(name: "Subscribe") }.buttonStyle(.plain).hand() }
    }
    private static func sign(_ n: String) -> String { switch n { case "All": "bell.badge"; case "None": "bell.slash"; default: "bell" } }
}
