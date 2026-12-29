// Updates through Sparkle (sparkle-project.org), the usual open source updater for Mac apps.
//
// - Once a day the app reads the feed named in Info.plist (SUFeedURL): appcast.xml attached to the newest GitHub
//   release. Nothing about the Mac is sent. A newer version is shown in Sparkle's window and installed only when
//   Install Update is clicked; nothing is downloaded before that.
// - `<app>-cli update` is Check for Updates… typed in a terminal: the command itself is the yes, so that one check
//   answers Sparkle's questions by itself (install) and keeps its steps for the command, which asks for them twice a
//   second (`steps`). Every other check goes to Sparkle's standard window.
// - The feed and the disk image are signed with an EdDSA key (SUPublicEDKey) and refused when a signature does not fit.
// - Sparkle downloads through URLSessionConfiguration.default, which keeps a disk cache and cookies in ~/Library, and
//   it has no setting for that. So before it starts, the default configuration is swapped for the ephemeral one, memory
//   only. It also leaves its emptied working folders after an install; they are removed at the next launch, only when
//   no file is left in them.

import AppKit
import Sparkle

extension URLSessionConfiguration {
    @objc fileprivate class func memoryOnly() -> URLSessionConfiguration { .ephemeral }
}

/// Sparkle opens «You're up to date» and its errors from a block of the main queue, which then stands until the alert
/// is closed: nothing sent there runs, and macOS tells the app of no change of the keyboard layout (27.2, 2026-12-24).
/// Opened from the run loop the same alert holds nothing.
private final class Driver: SPUStandardUserDriver {
    private func later(_ act: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { act() } }
    }
    override func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        later { super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement) }
    }
    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        later { super.showUpdaterError(error, acknowledgement: acknowledgement) }
    }
}

@MainActor final class Updates: NSObject, SPUStandardUserDriverDelegate, SPUUserDriver {
    static let shared = Updates()
    private var updater: SPUUpdater!
    private var standard: SPUStandardUserDriver!
    private var waiting = false  // a found update sits behind other windows
    private var offered = false  // Sparkle's window with a found update is open, in front or behind
    private var asked = false  // the running check was asked by the command line, which reads its steps
    // «<state> <text>»: progress (more follows), current, installing (the app quits and Sparkle opens the new one),
    // busy, error
    private var steps: [String] = []
    private var found: String?  // the version that check found
    private var off: String?  // why Sparkle did not start

    /// The feed is in the released app alone: a copy somebody builds would be offered the author's in its own place.
    private static let fed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil

    override init() {
        guard Self.fed else {
            off = "this copy was built from source"
            super.init()
            return
        }
        let c: AnyClass = URLSessionConfiguration.self
        if let a = class_getClassMethod(c, NSSelectorFromString("defaultSessionConfiguration")),
            let b = class_getClassMethod(c, #selector(URLSessionConfiguration.memoryOnly))
        {
            method_exchangeImplementations(a, b)
        }
        Self.removeEmptyLeftovers()
        super.init()
        standard = Driver(hostBundle: .main, delegate: self)
        updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
        do { try updater.start() } catch {
            off = "Sparkle did not start, \(error.localizedDescription)"
            FileHandle.standardError.write(Data("Updates off: \(error)\n".utf8))
        }
    }

    private static func removeEmptyLeftovers() {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
            let id = Bundle.main.bundleIdentifier
        else { return }
        let mine = caches.appendingPathComponent(id)
        let sparkle = mine.appendingPathComponent("org.sparkle-project.Sparkle")
        let files =
            (fm.enumerator(at: sparkle, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? [])
            .contains { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        if !files { try? fm.removeItem(at: sparkle) }
        if (try? fm.contentsOfDirectory(atPath: mine.path))?.isEmpty == true { try? fm.removeItem(at: mine) }
    }

    @objc func check() {
        if let off {
            let a = NSAlert()
            a.messageText = "Updates are off: \(off)."
            a.runModal()
        } else {
            updater.checkForUpdates()
        }
    }

    /// A found update that waits behind other windows comes to the front with the app.
    static func appOpened() { if AppFolder.test == nil, shared.waiting { shared.check() } }

    /// `update`: begins the check. What it says is read by `answer`.
    func ask() {
        if asked { return }  // two commands at once read the same steps
        steps = []
        if offered {
            check()
            return reply("error", "\(name) already offers an update; its window is in front now.")
        }
        if let off { return reply("error", "Updates are off: \(off).") }
        // Right after a launch Sparkle's own first check runs: the command asks again a few times.
        guard updater.sessionInProgress == false, updater.canCheckForUpdates else {
            return reply("busy", "An update is already being checked or installed; try again in a minute.")
        }
        asked = true
        found = nil
        updater.checkForUpdates()
    }
    /// The steps so far.
    var answer: String { steps.joined(separator: "\n") }
    private func reply(_ state: String, _ text: String) {
        steps.append(state + " " + text)
        if state != "progress" { asked = false }
    }

    /// What the command does: asks, reads the steps, ends with the last. `send`: one line to the running app, its
    /// answer or nil when it has gone.
    nonisolated static func run(_ send: (String) -> String?) -> Never {
        func fail(_ s: String) -> Never {
            FileHandle.standardError.write(Data((s + "\n").utf8))
            exit(1)
        }
        var told = 0
        var busy = 0
        var still = 0
        guard send("update") != nil else { fail("The app did not answer.") }
        while true {
            usleep(500_000)
            still += 1
            guard let a = send("update-steps") else {
                if told > 0 {
                    print("Installing; it opens again by itself.")
                    exit(0)
                } /* it has quit for the new one to take its place */
                fail("The app did not answer.")
            }
            for l in a.split(separator: "\n").dropFirst(told) {
                let p = l.split(separator: " ", maxSplits: 1).map(String.init)
                let text = p.count > 1 ? p[1] : ""
                if p[0] == "busy" {
                    busy += 1
                    if busy > 30 { fail(text) }
                    usleep(1_500_000)
                    _ = send("update")
                    told = -1
                    break
                }
                if p[0] == "error" { fail(text) }
                print(text)
                fflush(stdout)
                told += 1
                still = 0
                if p[0] != "progress" { exit(0) }
            }
            told = max(0, told)
            if still > 600 { fail("No answer from the update in five minutes.") }
        }
    }

    private var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "The app" }

    // MARK: SPUStandardUserDriverDelegate

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        let behind = !state.userInitiated
        MainActor.assumeIsolated {
            waiting = behind
            offered = true
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { waiting = false }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            waiting = false
            offered = false
        }
    }

    // MARK: SPUUserDriver: Sparkle's own window, or the command's answers while `asked`

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        standard.show(request, reply: reply)
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        if asked {
            reply("progress", "Checking for updates…")
        } else {
            standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
        }
    }

    func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
        reply choice: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard asked else { return standard.showUpdateFound(with: appcastItem, state: state, reply: choice) }
        let v = appcastItem.displayVersionString
        if appcastItem.isInformationOnlyUpdate {
            reply("error", "\(name) \(v) is only described, not downloadable.")
            return choice(.dismiss)
        }
        found = v
        reply("progress", "Found \(name) \(v); downloading…")
        choice(.install)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        if !asked { standard.showUpdateReleaseNotes(with: downloadData) }
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
        if !asked { standard.showUpdateReleaseNotesFailedToDownloadWithError(error) }
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard asked else { return standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement) }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        reply("current", "\(name) \(current) is the newest version.")
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard asked else { return standard.showUpdaterError(error, acknowledgement: acknowledgement) }
        reply("error", "Update failed: \(error.localizedDescription)")
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        if !asked { standard.showDownloadInitiated(cancellation: cancellation) }
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if !asked { standard.showDownloadDidReceiveExpectedContentLength(expectedContentLength) }
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        if !asked { standard.showDownloadDidReceiveData(ofLength: length) }
    }

    func showDownloadDidStartExtractingUpdate() {
        if !asked { standard.showDownloadDidStartExtractingUpdate() }
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        if !asked { standard.showExtractionReceivedProgress(progress) }
    }

    func showReady(toInstallAndRelaunch choice: @escaping (SPUUserUpdateChoice) -> Void) {
        guard asked else { return standard.showReady(toInstallAndRelaunch: choice) }
        reply("installing", "Installing \(name) \(found ?? "update"); it opens again by itself.")
        choice(.install)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {
        standard.showInstallingUpdate(
            withApplicationTerminated: applicationTerminated, retryTerminatingApplication: retryTerminatingApplication)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        standard.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
    }

    func showUpdateInFocus() { standard.showUpdateInFocus() }

    func dismissUpdateInstallation() {
        // A session that ends without an answer yet (cancelled, or ended by Sparkle) still ends the command's wait.
        if asked { reply("error", "The update check ended.") }
        standard.dismissUpdateInstallation()
    }
}
