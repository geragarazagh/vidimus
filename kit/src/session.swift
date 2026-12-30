import Foundation
import Security
import Synchronization
// The accounts the app is signed in to, and their sign-ins in the Keychain. Signing in: signin.swift.

/// An account the app is signed in to, one of any number. The id names its files and stands in screens and tabs; what
/// it is called lies in accounts.json, in the order they were added, which is the order of the sidebar.
struct Person: Codable, Hashable, Identifiable, Sendable {
    let id: String
    init(_ id: String) { self.id = id }
    init(from d: any Decoder) throws { id = try d.singleValueContainer().decode(String.self) }
    func encode(to e: any Encoder) throws {
        var c = e.singleValueContainer()
        try c.encode(id)
    }

    /// `name`: as Google had it at the sign-in; `handle`: how others see the account.
    /// `page`: the number of a channel the Google account runs besides its own.
    struct Card: Codable, Hashable, Sendable {
        var id: String, name: String, handle: String, face: String?, page: String? = nil
    }
    private static let file = Session.folder.appending(path: "accounts.json")
    private static let kept = Mutex<[Card]>(Disk.read([Card].self, file) ?? [])
    static var cards: [Card] { kept.withLock { $0 } }
    static var all: [Person] { cards.map { Person($0.id) } }
    var card: Card? { Self.cards.first { $0.id == id } }
    var name: String { card?.name ?? "" }
    /// What makes a request this channel's, where the account has several.
    var page: [String: String] { card?.page.map { ["X-Goog-PageId": $0] } ?? [:] }
    static func put(_ c: Card) {
        change { l in if let i = l.firstIndex(where: { $0.id == c.id }) { l[i] = c } else { l.append(c) } }
    }
    static func remove(_ p: Person) { change { l in l.removeAll { $0.id == p.id } } }
    private static func change(_ f: (inout [Card]) -> Void) {
        kept.withLock { l in
            f(&l)
            Disk.write(l, file)
        }
    }
    /// By what a terminal gives: the id, the name or the handle, in any case.
    static func find(_ s: String) -> Person? {
        let s = s.lowercased()
        return cards.first {
            [$0.id, $0.name, $0.handle, String($0.handle.dropFirst())].contains { $0.lowercased() == s }
        }.map { Person($0.id) }
    }
}

/// The app's own sign-ins, one an account, apart from the browser and from the other app: signing out there does not
/// touch them. The cookies are made in a window of its own (signin.swift), and no page is opened with them afterwards (Google renews the
/// cookies of an open page, and a set kept elsewhere goes stale and may be shut out with the whole session); the one
/// that must be, Vidimus's player (site.swift), writes back what is renewed. They lie in the Keychain, readable by this
/// app alone. Every request asks for them, so what was read is remembered while the app is open.
enum Session {
    static let folder = AppFolder.url  // the app says where
    private static let kept = Mutex<[Person: [String: String]]>([:])
    static func read(_ p: Person) -> [String: String]? {
        if let c = kept.withLock({ $0[p] }) { return c }
        guard let d = Safe.read(p.id), let c = try? JSONDecoder().decode([String: String].self, from: d),
            c["__Secure-3PAPISID"] != nil
        else { return nil }
        kept.withLock { $0[p] = c }
        return c
    }
    /// false: the Keychain has kept them.
    @discardableResult static func remove(_ p: Person) -> Bool {
        kept.withLock { $0[p] = nil }
        return Safe.remove(p.id)
    }
    /// Cookies Google has renewed: the channels of one account share them, and by an old set the others would be signed
    /// out.
    static func renew(_ c: [String: String], _ p: Person) {
        let old = read(p)?["__Secure-3PAPISID"]  // by the one before: Google may renew this one too
        for q in Person.all where q == p || (old != nil && read(q)?["__Secure-3PAPISID"] == old) { try? write(c, q) }
    }
    static func write(_ c: [String: String], _ p: Person) throws {
        try Safe.write(JSONEncoder().encode(c), p.id)
        kept.withLock { $0[p] = c }
    }
}

/// The Keychain, an item an account. With a folder of its own (a check) the app keeps them there as files, and the real
/// ones are not touched.
private enum Safe {
    private static func item(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: AppFolder.id, kSecAttrAccount: id]
    }
    private static func file(_ id: String) -> URL? { AppFolder.test?.appending(path: "session-\(id).json") }
    static func read(_ id: String) -> Data? {
        if let f = file(id) { return try? Data(contentsOf: f) }
        var q = item(id)
        var out: CFTypeRef?
        q[kSecReturnData] = true
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func remove(_ id: String) -> Bool {
        if let f = file(id) { return (try? FileManager.default.removeItem(at: f)) != nil }
        let r = SecItemDelete(item(id) as CFDictionary)
        return r == errSecSuccess || r == errSecItemNotFound
    }
    static func write(_ d: Data, _ id: String) throws {
        if let f = file(id) {
            try d.write(to: f, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
            return
        }
        var r = SecItemUpdate(item(id) as CFDictionary, [kSecValueData: d] as CFDictionary)
        if r == errSecItemNotFound {
            var q = item(id)
            q[kSecValueData] = d
            q[kSecAttrLabel] = AppFolder.name
            // nosemgrep (a question at every request to YouTube would make the app of no use; other apps cannot read it)
            r = SecItemAdd(q as CFDictionary, nil)
        }
        guard r == errSecSuccess else {
            throw NSError(
                domain: NSOSStatusErrorDomain, code: Int(r),
                userInfo: [
                    NSLocalizedDescriptionKey: SecCopyErrorMessageString(r, nil) as String?
                        ?? "The Keychain did not take the sign-in."
                ])
        }
    }
}
