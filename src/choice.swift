import Foundation

/// Where the app keeps what it knows; a check gives a folder of its own.
enum AppFolder {
    static let id = "com.geragaraza.vidimus", name = "Vidimus"
    static let test = ProcessInfo.processInfo.environment["VIDIMUS_HOME"].map { URL(filePath: $0) }
    static let url = test ?? URL.applicationSupportDirectory.appending(path: name)
}

/// What is set once, in the window of ⌘, — read by the requests too, so it lies in the defaults and not in a view.
enum Choice {
    /// Called by its link in a terminal the program does not know its own bundle, and `standard` would then be another
    /// app's.
    private static var d: UserDefaults {
        Bundle.main.bundleIdentifier == AppFolder.id ? .standard : UserDefaults(suiteName: AppFolder.id) ?? .standard
    }
    /// In order: a title or a sound is taken in the first of them it has. They begin as the Mac's own.
    static var languages: [String] {
        get { d.stringArray(forKey: "languages") ?? usual }
        set { d.set(newValue, forKey: "languages") }
    }
    private static var usual: [String] {
        Locale.preferredLanguages.reduce(into: []) { l, s in if let c = Tongue.code(s), !l.contains(c) { l.append(c) } }
    }
    static var titles: Bool {
        get { d.bool(forKey: "titles") }
        set { d.set(newValue, forKey: "titles") }
    }  // translated, where YouTube has a translation
    static var audio: Bool {
        get { d.bool(forKey: "audio") }
        set { d.set(newValue, forKey: "audio") }
    }  // a dub, where there is one
    /// Where downloads go; nil: Movies/Vidimus.
    static var folder: String? {
        get { d.string(forKey: "folder") }
        set { d.set(newValue, forKey: "folder") }
    }
    /// Where «Save as Markdown» puts its files, set from a terminal; nil: Downloads.
    static var notes: String? {
        get { d.string(forKey: "notes") }
        set { d.set(newValue, forKey: "notes") }
    }
    /// Sponsors in a video: a button to skip them, by itself, or neither.
    enum Skipping: String, CaseIterable { case button, itself, off }
    static var sponsors: Skipping {
        get { d.string(forKey: "sponsors").flatMap(Skipping.init) ?? .button }
        set { d.set(newValue.rawValue, forKey: "sponsors") }
    }
    /// The height the picture is not to go over, for every video; 0: by the size of the picture and the line.
    static var height: Int {
        get { d.integer(forKey: "height") }
        set { d.set(newValue, forKey: "height") }
    }
    /// At the end of a video of a list the next one begins. Off at first: nothing plays by itself.
    static var onwards: Bool {
        get { d.bool(forKey: "onwards") }
        set { d.set(newValue, forKey: "onwards") }
    }
    /// The speed a tab begins at, and a speed's key pressed again leads back to.
    static var speed: Float {
        get { d.object(forKey: "speed") as? Float ?? 1 }
        set { d.set(newValue, forKey: "speed") }
    }
    /// The height a download is not to go over; 0: the best there is.
    static var quality: Int {
        get { d.integer(forKey: "quality") }
        set { d.set(newValue, forKey: "quality") }
    }
}

/// The languages YouTube speaks, by its own codes.
enum Tongue {
    static let all =
        "af am ar as az be bg bn bs ca cs da de el en es es-419 et eu fa fi fil fr fr-CA gl gu hi hr hu hy id is it iw ja ka kk km kn ko ky lo lt lv mk ml mn mr ms my ne nl no or pa pl pt pt-BR ro ru si sk sl sq sr sr-Latn sv sw ta te th tr uk ur uz vi zh-CN zh-HK zh-TW zu"
        .split(separator: " ").map(String.init)
    static func base(_ s: String) -> String {
        let b = s.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? s
        return ["he": "iw", "nb": "no", "nn": "no", "tl": "fil"][b] ?? b
    }
    /// The Mac's name of a language to YouTube's.
    static func code(_ s: String) -> String? {
        if all.contains(s) { return s }
        let b = base(s)
        if b == "zh" { return s.contains("Hant") ? s.contains("HK") ? "zh-HK" : "zh-TW" : "zh-CN" }
        return all.contains(b) ? b : nil
    }
    /// In its own words, as System Settings lists languages.
    static func name(_ c: String) -> String {
        let l = Locale(identifier: c)
        return l.localizedString(forIdentifier: c).map { $0.prefix(1).uppercased(with: l) + $0.dropFirst() } ?? c
    }
}
