import AppKit
import Carbon.HIToolbox

/// One key and what it does. An action may have several keys, and one with an amount may stand several times (three
/// speeds, two lengths of a jump).
struct Shortcut: Codable, Identifiable, Equatable, Sendable {
    enum Act: String, Codable, CaseIterable, Sendable {
        case speed, faster, slower, louder, quieter, mute, play, ahead, back, end, next, previous, chapter, unchapter,
            frame, unframe, subtitles, full, small, show
    }
    var id = UUID()
    var act: Act
    var value: Double?
    /// The key by its place on the keyboard, so that it is the same in any alphabet; nil: none given yet.
    var code: Int?
    var mods: UInt = 0
    /// Heard while another app is in front too.
    var wide: Bool?

    init(_ a: Act, _ v: Double? = nil, _ code: Int? = nil, _ m: NSEvent.ModifierFlags = []) {
        act = a
        value = v ?? a.usual
        self.code = code
        mods = m.rawValue
    }
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mods) }
    var keys: String? { code.map { Keycap.name($0, flags) } }
    /// A bare letter would be taken away from every other app.
    var mayBeWide: Bool { act.far && code != nil && !flags.intersection([.command, .option, .control]).isEmpty }
}

extension Shortcut.Act {
    enum Group: String, CaseIterable {
        case speed = "Speed"
        case volume = "Volume"
        case playback = "Playback"
        case picture = "Picture"
    }
    var group: Group {
        switch self {
        case .speed, .faster, .slower: .speed
        case .louder, .quieter, .mute: .volume
        case .subtitles, .full, .small, .show: .picture
        default: .playback
        }
    }
    var name: String {
        switch self {
        case .speed: "Speed"
        case .faster: "Faster by"
        case .slower: "Slower by"
        case .louder: "Volume Up"
        case .quieter: "Volume Down"
        case .mute: "Mute"
        case .play: "Play or Pause"
        case .ahead: "Forward"
        case .back: "Back"
        case .end: "Go to End"
        case .next: "Next Video"
        case .previous: "Previous Video"
        case .chapter: "Next Chapter"
        case .unchapter: "Previous Chapter"
        case .frame: "Next Frame"
        case .unframe: "Previous Frame"
        case .subtitles: "Subtitles"
        case .full: "Full Screen"
        case .small: "Picture in Picture"
        case .show: "Show Controls"
        }
    }
    /// What it begins with; nil: it has no amount.
    var usual: Double? {
        switch self {
        case .speed: 1.5
        case .faster, .slower: 0.25
        case .louder, .quieter: 5
        case .ahead, .back: 10
        default: nil
        }
    }
    /// To choose from in the window; a terminal may give any other within `limits`.
    var amounts: [Double] {
        switch self {
        case .speed:
            [0.25, 0.5, 0.75, 1, 1.1, 1.2, 1.25, 1.3, 1.4, 1.5, 1.6, 1.7, 1.75, 1.8, 1.9, 2, 2.25, 2.5, 2.75, 3]
        case .faster, .slower: [0.05, 0.1, 0.25, 0.5, 1]
        case .louder, .quieter: [1, 2, 5, 10, 20, 25]
        case .ahead, .back: [1, 2, 3, 5, 10, 15, 20, 30, 60, 90, 120, 300]
        default: []
        }
    }
    var limits: ClosedRange<Double>? {
        switch self {
        case .speed: 0.25...3
        case .faster, .slower: 0.01...2
        case .louder, .quieter: 1...100
        case .ahead, .back: 0.5...3600
        default: nil
        }
    }
    func told(_ v: Double) -> String {
        switch self {
        case .speed, .faster, .slower: Player.name(Float(v))
        case .louder, .quieter: "\(v.formatted(.number.precision(.fractionLength(0...1))))%"
        default:
            v < 60 || v.truncatingRemainder(dividingBy: 60) != 0
                ? "\(v.formatted(.number.precision(.fractionLength(0...1)))) s" : "\(Int(v / 60)) min"
        }
    }
    /// Of use while the app is not seen.
    var far: Bool {
        switch self {
        case .next, .previous, .chapter, .unchapter, .frame, .unframe, .subtitles, .full, .show: false
        default: true
        }
    }
    /// Held down it goes on.
    var repeats: Bool {
        switch self {
        case .faster, .slower, .louder, .quieter, .ahead, .back, .frame, .unframe: true
        default: false
        }
    }
}

/// The keys as they are set, for every window; and the hearing of a new one.
@MainActor @Observable final class Keys {
    static let shared = Keys()
    static let usual: [Shortcut] = [
        Shortcut(.speed, 1, kVK_ANSI_1, .control), Shortcut(.speed, 1.25, kVK_ANSI_2, .control),
        Shortcut(.speed, 1.5, kVK_ANSI_3, .control), Shortcut(.speed, 2, kVK_ANSI_4, .control),
        Shortcut(.speed, 3, kVK_ANSI_5, .control),
        Shortcut(.faster, 0.25, kVK_ANSI_Period, .shift), Shortcut(.slower, 0.25, kVK_ANSI_Comma, .shift),
        Shortcut(.louder, 5, kVK_UpArrow), Shortcut(.quieter, 5, kVK_DownArrow), Shortcut(.mute, nil, kVK_ANSI_M),
        Shortcut(.play, nil, kVK_Space), Shortcut(.play, nil, kVK_ANSI_K), Shortcut(.back, 5, kVK_LeftArrow),
        Shortcut(.ahead, 5, kVK_RightArrow), Shortcut(.back, 10, kVK_ANSI_J), Shortcut(.ahead, 10, kVK_ANSI_L),
        Shortcut(.previous, nil, kVK_ANSI_P, .shift), Shortcut(.next, nil, kVK_ANSI_N, .shift),
        Shortcut(.unframe, nil, kVK_ANSI_Comma), Shortcut(.frame, nil, kVK_ANSI_Period),
        Shortcut(.subtitles, nil, kVK_ANSI_C), Shortcut(.full, nil, kVK_ANSI_F),
    ]
    private(set) var all: [Shortcut]
    /// Why the last key asked for was not taken, or from what it was.
    private(set) var refused: String?
    private init() {
        all =
            UserDefaults.standard.data(forKey: "shortcuts").flatMap {
                try? JSONDecoder().decode([Shortcut].self, from: $0)
            } ?? Self.usual
    }

    func of(_ g: Shortcut.Act.Group) -> [Shortcut] { all.filter { $0.act.group == g } }
    /// The digits of the number pad are the digits, unless they have been given something of their own.
    func at(_ code: Int, _ m: NSEvent.ModifierFlags) -> Shortcut? {
        func find(_ c: Int) -> Shortcut? { all.first { $0.code == c && $0.flags == m } }
        return find(code) ?? Keycap.pad[code].flatMap(find)
    }
    /// For the name of a button under a resting pointer: its first key, or nothing.
    func hint(_ a: Shortcut.Act) -> String {
        all.first { $0.act == a && $0.code != nil }?.keys.map { " (\($0))" } ?? ""
    }
    /// The speeds that have a key: they stand in the speed menu too.
    var speeds: [Float] { all.filter { $0.act == .speed }.compactMap { $0.value.map(Float.init) } }

    // MARK: changing them

    private func save() {
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: "shortcuts") }
        hear()
    }
    @discardableResult func add(_ a: Shortcut.Act, _ v: Double? = nil) -> UUID {
        let s = Shortcut(a, v)
        all.append(s)
        save()
        return s.id
    }
    func remove(_ id: UUID) {
        if recording == id { stop() }
        all.removeAll { $0.id == id }
        refused = nil
        save()
    }
    func amount(_ id: UUID, _ v: Double) {
        if let i = all.firstIndex(where: { $0.id == id }) {
            all[i].value = v
            save()
        }
    }
    func wide(_ id: UUID, _ on: Bool) {
        if let i = all.firstIndex(where: { $0.id == id }) {
            all[i].wide = on && all[i].mayBeWide ? true : nil
            refused = nil
            save()
        }
    }
    func reset() {
        stop()
        all = Self.usual
        refused = nil
        UserDefaults.standard.removeObject(forKey: "shortcuts")
        hear()
    }
    /// A key does one thing: taken by this one, it is gone from the one that had it. False: it is not to be had,
    /// `refused` says why.
    @discardableResult func give(_ id: UUID, _ code: Int?, _ m: NSEvent.ModifierFlags) -> Bool {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return false }
        if let code, let why = Self.taken(code, m) {
            refused = why
            return false
        }
        refused = nil
        if let code {
            for j in all.indices where j != i && all[j].code == code && all[j].flags == m {
                refused =
                    "\(Keycap.name(code, m)) was \(all[j].act.name)\(all[j].value.map { " " + all[j].act.told($0) } ?? "")."
                all[j].code = nil
                all[j].mods = 0
                all[j].wide = nil
            }
        }
        all[i].code = code
        all[i].mods = code == nil ? 0 : m.rawValue
        if !all[i].mayBeWide { all[i].wide = nil }
        save()
        return true
    }
    /// The menus' keys and the tabs' and the zoom's, which the window hears before these.
    static func taken(_ code: Int, _ m: NSEvent.ModifierFlags) -> String? {
        let n = Keycap.name(code, m)
        if [kVK_Escape, kVK_Tab, kVK_Delete, kVK_ForwardDelete].contains(code), m.isEmpty {
            return "\(n) has its own use."
        }
        if m == .command, Keycap.digits.contains(code) {
            return code == kVK_ANSI_0 ? "\(n) is Actual Size." : "\(n) goes to a tab."
        }
        if m.subtracting(.shift) == .command,
            let z = [
                kVK_ANSI_Equal: "Zoom In", kVK_ANSI_KeypadPlus: "Zoom In", kVK_ANSI_Minus: "Zoom Out",
                kVK_ANSI_KeypadMinus: "Zoom Out", kVK_ANSI_0: "Actual Size", kVK_ANSI_Keypad0: "Actual Size",
            ][code]
        {
            return "\(n) is \(z)."
        }
        func look(_ menu: NSMenu) -> String? {
            for i in menu.items {
                if let s = i.submenu {
                    if let f = look(s) { return f }
                    continue
                }
                guard !i.keyEquivalent.isEmpty, i.action != #selector(Delegate.playPause) else { continue }
                let big = i.keyEquivalent != i.keyEquivalent.lowercased()
                let want = i.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]).union(
                    big ? .shift : [])
                if want == m, i.keyEquivalent.lowercased() == Keycap.sign(code) { return i.title }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(look).map { "\(n) is \($0)." }
    }

    // MARK: hearing a new one

    private(set) var recording: UUID?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var away: NSObjectProtocol?
    /// The next key pressed is this one's. Esc leaves all as it was, Delete takes its key away, a press of the mouse or
    /// another window ends it.
    /// `new`: its row was made for this, and goes with Esc.
    func record(_ id: UUID, new: Bool = false) {
        stop()
        recording = id
        young = new
        refused = nil
        hear()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self] e in
            guard let self else { return e }
            if e.type != .keyDown {
                stop()
                return e
            }
            let m = e.modifierFlags.intersection([.command, .option, .control, .shift])
            let c = Int(e.keyCode)
            if m.isEmpty, c == kVK_Escape {
                stop(undone: true)
            } else if m.isEmpty, c == kVK_Delete || c == kVK_ForwardDelete {
                give(id, nil, [])
                stop()
            } else if give(id, c, m) {
                stop()
            }
            return nil
        }
        away = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
    }
    @ObservationIgnored private var young = false
    func stop(undone: Bool = false) {
        if undone, young, let r = recording {
            if all.first(where: { $0.id == r })?.code == nil {
                all.removeAll { $0.id == r }
                save()
            }
        }
        young = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let away { NotificationCenter.default.removeObserver(away) }
        away = nil
        if recording != nil {
            recording = nil
            hear()
        }
    }

    // MARK: in other apps

    @ObservationIgnored private var hot: [EventHotKeyRef] = []
    @ObservationIgnored private var heard: [UInt32: UUID] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    /// The system hands these over from any app, with no permission asked; while a new key is being heard they are let
    /// go, or it would never come.
    func hear() {
        hot.forEach { UnregisterEventHotKey($0) }
        hot = []
        heard = [:]
        guard recording == nil else { return }
        for (n, s) in all.enumerated() where s.wide == true && s.mayBeWide {
            if handler == nil {
                var kind = EventTypeSpec(
                    eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                InstallEventHandler(
                    GetApplicationEventTarget(),
                    { _, e, _ in
                        var k = EventHotKeyID()
                        GetEventParameter(
                            e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                            MemoryLayout<EventHotKeyID>.size, nil, &k)
                        let n = k.id
                        MainActor.assumeIsolated { Keys.shared.far(n) }
                        return noErr
                    }, 1, &kind, nil, &handler)
            }
            let f = s.flags
            var m = 0
            if f.contains(.command) { m |= cmdKey }
            if f.contains(.option) { m |= optionKey }
            if f.contains(.control) { m |= controlKey }
            if f.contains(.shift) { m |= shiftKey }
            var r: EventHotKeyRef?
            if RegisterEventHotKey(
                UInt32(s.code!), UInt32(m), EventHotKeyID(signature: 0x5644_4D53, id: UInt32(n)),
                GetApplicationEventTarget(), 0, &r) == noErr, let r
            {
                hot.append(r)
                heard[UInt32(n)] = s.id
            } else {
                refused = "\(s.keys ?? "") is taken by another app."
            }
        }
    }
    private func far(_ n: UInt32) {
        guard let s = heard[n].flatMap({ id in all.first { $0.id == id } }) else { return }
        // In front it is the open video's, as every key; from another app, that of the video that played last.
        let p = NSApp.isActive ? Library.front.player : Player.front ?? Library.front.player
        if p.video != nil { p.does(s) }
    }
}

extension Player {
    /// What is the player's own; the rest (the whole screen, the neighbours of a list) is the window's.
    @discardableResult func does(_ s: Shortcut) -> Bool {
        let v = s.value ?? s.act.usual ?? 0
        // A jump is of so many seconds of watching, as on YouTube: at 2× five of them are ten of the film.
        switch s.act {
        case .speed: turn(Float(v))
        case .faster: faster(Float(v))
        case .slower: faster(-Float(v))
        case .louder: louder(Float(v / 100))
        case .quieter: louder(-Float(v / 100))
        case .mute: hush()
        case .play: toggle()
        case .ahead: skip(v * Double(rate))
        case .back: skip(-v * Double(rate))
        case .end: seek(place.length)
        case .frame: frame(1)
        case .unframe: frame(-1)
        case .subtitles: if hasSubtitles { subtitles.toggle() }
        case .small: shrink()
        case .show: called += 1
        case .next, .previous, .chapter, .unchapter, .full: return false
        }
        // Paused, the controls are away; what a key has done to the place or the sound is seen on them.
        // (Play shows them itself on a pause; a frame is stepped to by who looks at the picture.)
        if !playing, ![.small, .play, .frame, .unframe].contains(s.act) { called += 1 }
        return true
    }
}

/// The names of keys. A letter is told as the Latin keyboard has it, whatever is typed in now.
enum Keycap {
    static let digits = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8,
        kVK_ANSI_9,
    ]
    /// The number pad's digits to those of the row.
    static let pad = Dictionary(
        uniqueKeysWithValues: zip(
            [
                kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9,
            ], digits))
    private static let named: [Int: (String, [String])] = [
        kVK_Space: ("Space", ["space"]), kVK_Return: ("↩", ["return"]), kVK_ANSI_KeypadEnter: ("⌤", ["enter"]),
        kVK_Tab: ("⇥", ["tab"]), kVK_Escape: ("Esc", ["esc"]), kVK_Delete: ("⌫", ["delete"]),
        kVK_ForwardDelete: ("⌦", ["forward-delete"]),
        kVK_LeftArrow: ("←", ["left"]), kVK_RightArrow: ("→", ["right"]), kVK_UpArrow: ("↑", ["up"]),
        kVK_DownArrow: ("↓", ["down"]), kVK_Home: ("↖", ["home"]), kVK_End: ("↘", ["end"]),
        kVK_PageUp: ("⇞", ["page-up"]), kVK_PageDown: ("⇟", ["page-down"]),
        kVK_F1: ("F1", ["f1"]), kVK_F2: ("F2", ["f2"]), kVK_F3: ("F3", ["f3"]), kVK_F4: ("F4", ["f4"]),
        kVK_F5: ("F5", ["f5"]), kVK_F6: ("F6", ["f6"]), kVK_F7: ("F7", ["f7"]), kVK_F8: ("F8", ["f8"]),
        kVK_F9: ("F9", ["f9"]), kVK_F10: ("F10", ["f10"]),
        kVK_F11: ("F11", ["f11"]), kVK_F12: ("F12", ["f12"]), kVK_F13: ("F13", ["f13"]), kVK_F14: ("F14", ["f14"]),
        kVK_F15: ("F15", ["f15"]), kVK_F16: ("F16", ["f16"]), kVK_F17: ("F17", ["f17"]), kVK_F18: ("F18", ["f18"]),
        kVK_F19: ("F19", ["f19"]),
    ]
    static func name(_ code: Int, _ m: NSEvent.ModifierFlags) -> String {
        (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "")
            + (m.contains(.command) ? "⌘" : "")
            + (named[code]?.0 ?? letter(code).map { (pad[code] != nil ? "Pad " : "") + $0.uppercased() }
                ?? "Key \(code)")
    }
    /// As a menu holds it.
    static func sign(_ code: Int) -> String {
        [
            kVK_LeftArrow: "\u{F702}", kVK_RightArrow: "\u{F703}", kVK_UpArrow: "\u{F700}", kVK_DownArrow: "\u{F701}",
            kVK_Space: " ", kVK_Tab: "\t", kVK_Delete: "\u{8}", kVK_Return: "\r",
        ][code] ?? letter(code)?.lowercased() ?? ""
    }
    private static func letter(_ code: Int) -> String? {
        guard let s = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var n = 0
        var c = [UniChar](repeating: 0, count: 4)
        let e = d.withUnsafeBytes {
            UCKeyTranslate(
                $0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &c)
        }
        guard e == noErr, n > 0 else { return nil }
        let t = String(utf16CodeUnits: c, count: n).trimmingCharacters(
            in: .whitespacesAndNewlines.union(.controlCharacters))
        return t.isEmpty ? nil : t
    }
    /// «ctrl+1», «shift+.», «cmd+alt+right» from a terminal.
    static func read(_ s: String) -> (Int, NSEvent.ModifierFlags)? {
        var m: NSEvent.ModifierFlags = []
        var parts = s.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        for p in parts {
            switch p {
            case "ctrl", "control": m.insert(.control)
            case "alt", "option", "opt": m.insert(.option)
            case "shift": m.insert(.shift)
            case "cmd", "command": m.insert(.command)
            default: return nil
            }
        }
        if let c = named.first(where: { $0.value.1.contains(last) })?.key { return (c, m) }
        return (0..<128).first { pad[$0] == nil && letter($0)?.lowercased() == last }.map { ($0, m) }
    }
}
