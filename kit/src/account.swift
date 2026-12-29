import SwiftUI

/// Whose account everything is done with, as on YouTube itself: the picture at the top right. A press opens the choice.
struct Account: View {
    @Here private var lib
    var side: CGFloat
    var body: some View {
        Menu {
            ForEach(lib.people, id: \.id) { c in
                let p = Person(c.id)
                if lib.signed.contains(p) {
                    Toggle(isOn: Binding(get: { lib.active == p }, set: { _ in lib.hand(to: p) })) {
                        Text(c.name)
                        Text(c.handle)
                        Self.small(c).map { Image(nsImage: $0) }
                    }
                } else {
                    Button("Sign In: \(c.name)…") { lib.signIn(p) }
                }
            }
            Divider()
            Button(lib.people.isEmpty ? "Sign In…" : "Add Account…", systemImage: "plus") { lib.signIn(nil) }
            if let p = lib.active {
                Button("Sign Out: \(p.name)…", systemImage: "rectangle.portrait.and.arrow.right") { lib.askOut(p) }
            }
        } label: {
            if let p = lib.active {
                Self.face(p, side)
            } else {
                Image(systemName: "person.crop.circle").font(.system(size: side * 0.8)).frame(width: side, height: side)
                    .contentShape(Circle())
            }
        }
        .menuStyle(.button).buttonStyle(Steady()).menuIndicator(.hidden).fixedSize().help(lib.active?.name ?? "Sign In")
        .accessibilityLabel(lib.active.map { "Account: \($0.name)" } ?? "Sign In")
        .task(id: lib.people) {
            for u in lib.people.compactMap(\.face) where Pictures.shared.face(u) == nil {
                _ = await Pictures.shared.load(face: u)
            }
        }
    }
    /// The picture stays as it is under a press and while the choice is open: dimmed it looked like something broken.
    private struct Steady: ButtonStyle {
        func makeBody(configuration c: Configuration) -> some View { c.label }
    }
    /// No picture yet: the first letter, as Google does it.
    static func face(_ p: Person, _ side: CGFloat) -> some View {
        ZStack {
            Circle().fill(.quaternary)
            Text(p.name.prefix(1)).font(.system(size: side * 0.48, weight: .semibold))
            if let u = Library.front.people.first(where: { $0.id == p.id })?.face {
                Seen(url: u).id(u)  // the account is changed under this very view: another picture, another view
            }
        }.frame(width: side, height: side).clipShape(Circle()).contentShape(Circle())
    }
    private struct Seen: View {
        var url: String
        @State private var image: NSImage?
        var body: some View {
            ZStack { if let i = image ?? Pictures.shared.face(url) { Image(nsImage: i).resizable().scaledToFill() } }
                .task {
                    // Kept here too: the store of pictures lets go of what was long not asked for.
                    if let i = Pictures.shared.face(url) {
                        image = i
                    } else {
                        image = await Pictures.shared.load(face: url)
                    }
                }
        }
    }
    /// A menu takes a picture as it is, so it is cut round beforehand.
    private static func small(_ c: Person.Card) -> NSImage? {
        guard let i = c.face.flatMap(Pictures.shared.face) else { return nil }
        return NSImage(size: NSSize(width: 24, height: 24), flipped: false) { r in
            NSBezierPath(ovalIn: r).addClip()
            i.draw(in: r)
            return true
        }
    }
}
