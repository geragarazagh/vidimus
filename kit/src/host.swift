import SwiftUI
// What the kit asks of the app it is compiled into. The kit names these types and members itself, so the compiler tells
// what an app lacks; a change to one of them is a change to every app that has the kit.
//
// Besides `Library`, below, an app gives:
//   enum Screen: Hashable          everything a tab can show
//   class Own                      what the app keeps for one tab; `kept` and `Kept`: what of it a closed tab brings back
//   struct LeafMenu(t: Leaf)       the app's own lines in a tab's menu
//   func links(in: String)         the addresses in a text, with what they lead to
//   enum AppFolder                 id, name, site (the service, in words for people), url (its files), test (or nil)
//   class Updates                  check(): «Check for Updates…» (updates.swift, or the app's own)
//   a subclass of Shell            its menus and keys
//   actor YouTube: Wire            where google.swift and signin.swift are compiled in

/// One window of the app.
@MainActor protocol Host: AnyObject, Observable {
    /// The library of the first window, made at the launch.
    static var first: Library { get }
    var nav: Nav { get }
    var undo: UndoManager { get }

    // What stands in the window
    /// What a new tab and the launch begin with.
    var fresh: Screen { get }
    /// A picture over the window.
    var looking: Looking? { get set }
    /// A message that is read and put away.
    var notice: String? { get set }
    /// The front tab's screen has become this one.
    func shown(_ s: Screen)
    /// `first`: it has asked for nothing yet.
    func selected(_ t: Leaf, first: Bool)
    func closed(_ t: Leaf)
    /// `asked`: by the person, not by the app coming to the front.
    func refresh(asked: Bool)

    // Names and addresses
    func title(_ s: Screen) -> String
    /// On the tab: the title, or something shorter.
    func name(_ t: Leaf) -> String
    /// The site's address of a screen; nil: it has none.
    func address(_ s: Screen) -> String?
    /// How a link found in a text is copied.
    func address(_ u: URL) -> String
    /// Whether a link leads to a screen of this app.
    func leads(_ u: URL) -> Bool
    func follow(_ u: URL, aside: Bool)

    // The search field, and the tab's own
    var query: String { get set }
    /// One more: the keyboard goes to the search field.
    var askSearch: Int { get set }
    /// The words typed and not asked for are taken back.
    func unask()
    /// What stands in a tab's field when it opens; what was typed there.
    func typed(_ s: Screen) -> String
    func search(_ words: String)

    // Playing, and the whole screen
    func sounds(_ t: Leaf) -> Bool
    func playOrPause()
    var isWhole: Bool { get }
    var canWhole: Bool { get }
    func toggleWhole()
    /// One step out of it, as Esc; `endWhole`: the system has left it already.
    func leaveWhole()
    func endWhole()

    // Rows that can be marked, and names that are typed in the sidebar. An app without them leaves these out.
    var picked: Set<String> { get set }
    var canPickAll: Bool { get }
    func pickAll()
    var canRemovePicked: Bool { get }
    func removePicked()
    /// Whose name is being typed.
    var naming: String? { get set }
    func named(_ s: String)
}

extension Host {
    var picked: Set<String> {
        get { [] }
        set {}
    }
    var canPickAll: Bool { false }
    func pickAll() {}
    var canRemovePicked: Bool { false }
    func removePicked() {}
    var naming: String? {
        get { nil }
        set {}
    }
    func named(_ s: String) {}
}

extension Library: Host {}
