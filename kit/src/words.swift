import Foundation
import Observation
// What the requests and the checks need as well: no window in it.

/// What is asked for with no account: pictures, files, other services. Memory only, no cookies, so that nothing of it
/// is left in ~/Library.
let bareNet: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpShouldSetCookies = false
    c.httpCookieAcceptPolicy = .never
    return URLSession(configuration: c)
}()

/// Waits until YouTube can be reached again, till `end` at the latest: a line may be dead behind a Wi-Fi that stands,
/// and of that macOS tells nothing. The address answers with nothing (204).
func lineBack(till end: Date) async -> Bool {
    var r = URLRequest(url: URL(string: "https://www.youtube.com/generate_204")!, timeoutInterval: 5)
    r.httpMethod = "HEAD"
    while true {
        try? await Task.sleep(for: .seconds(5))
        // By the clock on the wall: a Mac opened hours later does not begin to sound.
        if Task.isCancelled || end < .now { return false }
        if let (_, a) = try? await bareNet.data(for: r), (a as? HTTPURLResponse)?.statusCode == 204 {
            return !Task.isCancelled && end > .now
        }
    }
}

/// What is being kept on the disk, and the one sign for it in both apps.
enum Keeping: Equatable {
    case no
    case on(Double)
    case stopped(String)
    case yes
}

/// The picture as it was given to YouTube, neither cut nor made bigger or smaller: Google's address without its size,
/// with =s0.
func original(_ s: String) -> URL? {
    URL(string: s.contains("googleusercontent.com") || s.contains("ggpht.com") ? s.prefix { $0 != "=" } + "=s0" : s)
}
struct Looking: Equatable { var url: URL, name: String }

/// A word for a moment about something that did not come; what has been done the buttons show themselves.
@MainActor @Observable final class Word {
    static let shared = Word(), long = 2.5  // seconds that it stands
    private(set) var text: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    func say(_ s: String) {
        text = s
        work?.cancel()
        work = Task {
            try? await Task.sleep(for: .seconds(Self.long))
            if !Task.isCancelled { text = nil }
        }
    }
}
