import AppKit
// The way from a terminal to the open app: one line of words there, one answer back. What the words mean is in the
// app's control.swift.

enum Port {
    /// A copy with a folder of its own (AppFolder.test) hears by another name, so what is meant for it never reaches
    /// the real one.
    private static let name =
        AppFolder.id + (AppFolder.test.map { $0.path.replacing("/", with: ".") } ?? "") + ".control"

    @MainActor private static var answer: ([String]) -> String = { _ in "" }

    /// false: another copy of the app is open and hears by this name already.
    @MainActor static func open(_ f: @escaping @MainActor ([String]) -> String) -> Bool {
        answer = f
        let port = CFMessagePortCreateLocal(
            nil, name as CFString,
            { _, _, d, _ in
                let w = (d as Data?).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
                let out = MainActor.assumeIsolated { Port.answer(w) }
                return Unmanaged.passRetained(Data(out.utf8) as CFData)
            }, nil, nil)
        guard let port else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
        return true
    }
    /// Two copies would write over each other's files. The one that is open is shown, and this one goes. If there is
    /// none, the port has failed for a reason of its own: the app goes on without it.
    @MainActor static func leaveToTheOther() {
        let me = NSRunningApplication.current
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: AppFolder.id)
        guard let other = all.first(where: { $0 != me }) else { return }
        other.activate()
        exit(0)
    }

    /// One line to the running app and its answer; nil: it is not open, or silent.
    static func send(_ w: [String]) -> String? {
        guard let p = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        var back: Unmanaged<CFData>?
        let d = (try? JSONEncoder().encode(w)) ?? Data()
        let r = CFMessagePortSendRequest(p, 0, d as CFData, 3, 5, CFRunLoopMode.defaultMode.rawValue, &back)
        guard r == kCFMessagePortSuccess, let d = back?.takeRetainedValue() as Data? else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    /// The line sent and its answer printed. An answer that begins with «!» is a refusal: it goes to the errors.
    static func run(_ w: [String]) -> Never {
        guard let s = send(w) else { fail("\(AppFolder.name) is not open, or did not answer.") }
        if s.hasPrefix("!") { fail(String(s.dropFirst())) }
        print(s)
        exit(0)
    }
    enum Reply {
        case say(String)
        case done  // the app answers with how it stands now
        case unknown
    }
    /// The lines about tabs and about going back and forward, the same in every app.
    @MainActor static func common(_ w: [String], _ lib: Library) -> Reply {
        func tab(_ s: String) -> Leaf? {
            guard let n = Int(s), lib.leaves.indices.contains(n - 1) else { return nil }
            return lib.leaves[n - 1]
        }
        let one = w.count == 2 ? tab(w[1]) : nil
        switch w.first {
        case "tabs":
            let l = lib.leaves.enumerated().map {
                "\($0 + 1)\t\($1 === lib.leaf ? "*" : " ")\t\(lib.sounds($1) ? "playing" : "still")\t\(lib.name($1))"
            }
            return .say(l.joined(separator: "\n"))
        case "tab" where w.count == 2 && Int(w[1]) == nil: return .unknown  // a tab by its name is the app's own word
        case "tab", "shut", "double":
            guard let one else { return .say("!\(w[0]) NUMBER of tabs") }
            switch w[0] {
            case "tab": lib.select(one)
            case "shut": lib.shut(one)
            default: lib.nav.double(one)
            }
        case "move":
            guard w.count == 3, let t = tab(w[1]), tab(w[2]) != nil else { return .say("!move NUMBER PLACE of tabs") }
            lib.nav.move(t, to: Int(w[2])! - 1)
        case "new-tab": lib.nav.new()
        case "reopen": lib.nav.reopen()
        case "back": lib.goBack()
        case "forward": lib.goForward()
        case "refresh": lib.refresh(asked: true)
        case "undo": lib.undo.undo()
        case "redo": lib.undo.redo()
        default: return .unknown
        }
        return .done
    }
    static func fail(_ s: String) -> Never {
        FileHandle.standardError.write(Data((s + "\n").utf8))
        exit(1)
    }
    /// Called by its link in ~/.local/bin the program does not know its own bundle.
    static var version: String {
        let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.flatMap(Bundle.init(url:))?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }
}
