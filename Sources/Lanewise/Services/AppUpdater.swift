import AppKit
import Foundation
import Observation

/// Dotted version numbers: "1.3.0", "v1.3", "1.10".
enum AppVersion {
    /// The numbers of a version, without a leading "v" and without anything after them ("1.3.0-beta" is 1, 3, 0).
    static func parts(_ text: String) -> [Int] {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") { trimmed = trimmed.dropFirst() }
        var parts: [Int] = []
        for piece in trimmed.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = piece.prefix { $0.isASCII && $0.isNumber }
            guard let number = Int(digits) else { break }
            parts.append(number)
            if digits.count != piece.count { break }
        }
        return parts
    }

    /// Whether `candidate` is a later version than `current`. "1.3" and "1.3.0" are the same version, and something
    /// that isn't a version is never newer.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let new = parts(candidate)
        let old = parts(current)
        guard !new.isEmpty else { return false }
        for index in 0..<max(new.count, old.count) {
            let left = index < new.count ? new[index] : 0
            let right = index < old.count ? old[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}

/// A newer Lanewise on GitHub: what the Update button installs.
struct AppUpdate: Equatable {
    /// "1.3.1"
    var version: String
    /// What's new, one line per point of the release's notes.
    var notes: [String]
    /// The release's page, for when this copy can't replace itself.
    var page: URL?
    var download: URL
    var size: Int?
}

/// The part of GitHub's "latest release" answer the updater reads.
private struct GitHubRelease: Decodable {
    var tagName: String
    var body: String?
    var htmlUrl: String?
    var draft: Bool?
    var prerelease: Bool?
    var assets: [Asset]?

    struct Asset: Decodable {
        var name: String
        var browserDownloadUrl: String
        var size: Int?
    }
}

/// Updates Lanewise from inside the app: asks GitHub for this repository's latest release, and on the Update button
/// downloads its `Lanewise.zip`, checks the app inside and puts it in place of this copy, then reopens Lanewise.
/// Nothing is downloaded or replaced without that click.
@Observable @MainActor
final class AppUpdater {
    static let shared = AppUpdater()

    static let repository = "Aye-Shun/lanewise"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// The only place an update is ever downloaded from: this repository's release assets, over HTTPS.
    static let downloadPrefix = "https://github.com/\(repository)/releases/download/"
    static let assetName = "Lanewise.zip"
    /// The automatic check runs at most this often.
    static let checkInterval: TimeInterval = 24 * 3600

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppUpdate)
        case downloading(AppUpdate)
        case installing(AppUpdate)
        case failed(String)
    }

    enum UpdateError: LocalizedError {
        case badResponse
        case rateLimited
        case http(Int)
        case noDownload

        var errorDescription: String? {
            switch self {
            case .badResponse: "GitHub's answer couldn't be read."
            case .rateLimited: "GitHub is limiting requests from this network right now. Try again in a little while."
            case .http(let status): "GitHub answered with an error (\(status))."
            case .noDownload: "The latest release has no Lanewise.zip to download."
            }
        }
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "updateLastChecked") as? Date
    /// The check that is running, so a second request waits for its answer.
    @ObservationIgnored private var checkTask: Task<State, Never>?
    /// After an automatic check that failed: not again before this (kept only while Lanewise runs).
    @ObservationIgnored private var retryAfter: Date?
    /// How long an automatic check that failed waits before the next one.
    static let retryInterval: TimeInterval = 3600
    /// What the relaunch passes when the new version didn't open and the old one was put back.
    static let rolledBackFlag = "--update-rolled-back"

    private init() {
        if CommandLine.arguments.contains(Self.rolledBackFlag) {
            state = .failed("The new version didn't open on this Mac, so Lanewise put this one back. Nothing was lost. You can try again, or download it from its page.")
        }
    }

    /// A game is on (a preview isn't one): not the moment to check, announce or reopen.
    static var inGame: Bool {
        let monitor = GameMonitor.shared
        return monitor.status != .demo && monitor.phase.isInGame
    }

    /// "1.3.0", or "dev" for a copy that isn't an app bundle (`swift run`).
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// The update on offer, in any state that still has one.
    var update: AppUpdate? {
        switch state {
        case .available(let update), .downloading(let update), .installing(let update): update
        case .idle, .checking, .upToDate, .failed: nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        case .idle, .upToDate, .available, .failed: false
        }
    }

    // MARK: - Checking

    /// Reads GitHub's latest-release answer: the update it offers, or nil when this copy is already that version or
    /// newer. Drafts and pre-releases are never offered, and neither is a download from anywhere but the repository.
    static func update(from data: Data, current: String) throws -> AppUpdate? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let release = try? decoder.decode(GitHubRelease.self, from: data) else { throw UpdateError.badResponse }
        if release.draft == true || release.prerelease == true { return nil }
        guard AppVersion.isNewer(release.tagName, than: current) else { return nil }
        let assets = release.assets ?? []
        guard let asset = assets.first(where: { $0.name == assetName }),
              asset.browserDownloadUrl.hasPrefix(downloadPrefix),
              let download = URL(string: asset.browserDownloadUrl) else { throw UpdateError.noDownload }
        let version = AppVersion.parts(release.tagName).map(String.init).joined(separator: ".")
        return AppUpdate(version: version, notes: notes(release.body), page: release.htmlUrl.flatMap(URL.init(string:)),
                         download: download, size: asset.size)
    }

    /// The points of a release's notes: its list items, without the Markdown.
    static func notes(_ body: String?) -> [String] {
        var lines: [String] = []
        for raw in (body ?? "").split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else { continue }
            let text = line.dropFirst(2).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if !text.isEmpty { lines.append(text) }
        }
        return lines
    }

    /// GitHub's latest release of Lanewise, as an update for a copy at version `current` (nil when it isn't newer).
    /// Only the request: nothing is remembered.
    static func fetchLatest(current: String) async throws -> AppUpdate? {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.badResponse }
        if http.statusCode == 403 || http.statusCode == 429 { throw UpdateError.rateLimited }
        guard http.statusCode == 200 else { throw UpdateError.http(http.statusCode) }
        return try update(from: data, current: current)
    }

    /// Asks GitHub whether there is a newer Lanewise, and returns how that ended. A check that is already running is
    /// waited for, so whoever asked second gets its answer too.
    @discardableResult
    func check() async -> State {
        if let running = checkTask { return await running.value }
        guard !isBusy else { return state }
        let task = Task { await self.runCheck() }
        checkTask = task
        let outcome = await task.value
        checkTask = nil
        return outcome
    }

    private func runCheck() async -> State {
        state = .checking
        do {
            if let update = try await Self.fetchLatest(current: Self.currentVersion) {
                state = .available(update)
            } else {
                state = .upToDate
            }
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: "updateLastChecked")
        } catch {
            state = .failed(error.localizedDescription)
        }
        return state
    }

    /// Whether the automatic check should run: a day after the last one that got an answer, and an hour after one
    /// that didn't (a network that wasn't up yet at login shouldn't cost a whole day).
    static func isDue(now: Date, lastChecked: Date?, retryAfter: Date?) -> Bool {
        if let retryAfter, now < retryAfter { return false }
        if let lastChecked, now.timeIntervalSince(lastChecked) < checkInterval { return false }
        return true
    }

    /// The automatic check: once a day at most, never during a game or champ select, and only for an installed app.
    /// It stays quiet when it fails and tries again in an hour.
    func checkIfDue() async {
        guard AppSettings.shared.checksForUpdates, Bundle.main.bundleURL.pathExtension == "app", !isBusy, update == nil else { return }
        let monitor = GameMonitor.shared
        guard monitor.status != .demo, !monitor.phase.isInGame, monitor.phase != .champSelect else { return }
        guard Self.isDue(now: Date(), lastChecked: lastChecked, retryAfter: retryAfter) else { return }
        let outcome = await check()
        if case .available(let update) = outcome { announce(update) }
        if case .failed = outcome {
            retryAfter = Date().addingTimeInterval(Self.retryInterval)
            // Quiet: nobody asked. (Unless the menu's check joined this one and has the failure to show.)
            if case .failed = state { state = .idle }
        }
    }

    /// Whether the automatic check should post a notification for `version`: once per version, and only with the
    /// setting on.
    static func shouldAnnounce(_ version: String, lastAnnounced: String?, enabled: Bool) -> Bool {
        enabled && version != lastAnnounced
    }

    /// A notification that a newer version is out, once for each version. Clicking it opens Lanewise, where Overview
    /// has the Update button.
    private func announce(_ update: AppUpdate) {
        let defaults = UserDefaults.standard
        let last = defaults.string(forKey: "updateAnnouncedVersion")
        guard Self.shouldAnnounce(update.version, lastAnnounced: last, enabled: AppSettings.shared.notifyUpdates) else { return }
        defaults.set(update.version, forKey: "updateAnnouncedVersion")
        Notifier.postAskingFirst(identifier: "lanewise-update", title: "Lanewise \(update.version) is available",
                                 body: "Open Lanewise and click Update and Reopen.")
    }

    // MARK: - Installing

    /// Why this copy can't replace itself, or nil when it can.
    static func installBlocker(bundle: URL = Bundle.main.bundleURL) -> String? {
        guard bundle.pathExtension == "app" else {
            return "This copy was built from source and isn't an app, so it can't replace itself. Build it again to update."
        }
        if bundle.path.contains("/AppTranslocation/") {
            return "Move Lanewise to your Applications folder and open it from there. Then it can update itself."
        }
        let folder = bundle.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: folder), FileManager.default.isWritableFile(atPath: bundle.path) else {
            return "Lanewise can't change \(folder). Download the update from its page instead."
        }
        return nil
    }

    /// Downloads the update, checks it, puts it in place of this copy and reopens Lanewise. On any failure this copy
    /// is left as it was.
    func install() async {
        guard case .available(let update) = state else { return }
        if let blocker = Self.installBlocker() {
            state = .failed(blocker)
            return
        }
        state = .downloading(update)
        let target = Bundle.main.bundleURL
        var work: URL?
        do {
            // A folder on the same disk as the app, so putting the new one in place is a rename.
            let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
            work = folder
            let (file, response) = try await URLSession.shared.download(from: update.download)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.noDownload }
            let zip = folder.appendingPathComponent(Self.assetName)
            try FileManager.default.moveItem(at: file, to: zip)
            state = .installing(update)
            _ = try await AppUpdateInstaller.install(zip: zip, replacing: target, workDirectory: folder,
                                                     bundleID: Bundle.main.bundleIdentifier, newerThan: Self.currentVersion)
        } catch {
            // The folder holds the old copy while the new one is put in place, so it is only cleared when an app is
            // where it belongs. (If it isn't, the error says where the old copy is.)
            if let work, FileManager.default.fileExists(atPath: target.path) { try? FileManager.default.removeItem(at: work) }
            state = .failed("The update wasn't installed: \(error.localizedDescription)")
            return
        }
        // The new version is in place. Quit, and let a small script reopen it once this copy is gone.
        do {
            try Self.startRelaunch(target, cleanup: work)
            NSApp.terminate(nil)
        } catch {
            await reopenDirectly(target, version: update.version)
        }
    }

    /// What runs once this copy has quit: it opens the new version and then removes the folder the update was unpacked
    /// in (the old copy is in it). If the new version can't be opened, the old copy is put back and opened instead,
    /// told to say so. `$1` is this process, `$2` the app, `$3` the folder, `$4` the tool that opens an app.
    static let relaunchScript = """
    while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
    if "$4" "$2"; then
      if [ -n "$3" ]; then /bin/rm -rf "$3"; fi
    elif [ -n "$3" ] && [ -d "$3/previous.app" ]; then
      if /bin/mv "$2" "$3/failed.app"; then
        if /bin/mv "$3/previous.app" "$2"; then
          /bin/rm -rf "$3"
          "$4" "$2" --args \(rolledBackFlag)
        else
          /bin/mv "$3/failed.app" "$2"
        fi
      fi
    fi
    """

    /// Starts the script that reopens `app` once the process `pid` is gone.
    @discardableResult
    static func startRelaunch(_ app: URL, cleanup: URL?, pid: Int32 = ProcessInfo.processInfo.processIdentifier,
                              opener: String = "/usr/bin/open") throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", relaunchScript, "sh", String(pid), app.path, cleanup?.path ?? "", opener]
        try process.run()
        return process
    }

    /// The reopening script couldn't be started: open the new version from here and then quit. If even that fails the
    /// new version is still installed, and says so.
    private func reopenDirectly(_ app: URL, version: String) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            NSApp.terminate(nil)
        } catch {
            state = .failed("Lanewise \(version) is installed, but it couldn't reopen itself. Quit Lanewise and open it again.")
        }
    }

    // MARK: - The menu's flow

    /// Check for Updates… in the menus: checks, then says what it found and offers the update in a dialog.
    func checkInteractively() async {
        let outcome: State = update == nil ? await check() : state
        // From the menu bar there may be no window in front.
        NSApp.activate()
        let alert = NSAlert()
        switch outcome {
        case .available(let update):
            alert.messageText = "Lanewise \(update.version) is available"
            var text = "You have \(Self.currentVersion)."
            if !update.notes.isEmpty { text += "\n\n" + update.notes.prefix(6).map { "• \($0)" }.joined(separator: "\n") }
            if let blocker = Self.installBlocker() {
                alert.informativeText = text + "\n\n" + blocker
                alert.addButton(withTitle: "Open Download Page")
                alert.addButton(withTitle: "Later")
                if await Self.present(alert) == .alertFirstButtonReturn, let page = update.page { NSWorkspace.shared.open(page) }
            } else if Self.inGame {
                alert.informativeText = text + "\n\nYou're in a game. Update after it: Lanewise has to reopen."
                alert.addButton(withTitle: "OK")
                _ = await Self.present(alert)
            } else {
                alert.informativeText = text + "\n\nLanewise downloads it, replaces this copy and reopens."
                alert.addButton(withTitle: "Update and Reopen")
                alert.addButton(withTitle: "Later")
                if await Self.present(alert) == .alertFirstButtonReturn {
                    await install()
                    if case .failed(let message) = state { await Self.say("Couldn't update Lanewise", message) }
                }
            }
        case .upToDate:
            await Self.say("Lanewise is up to date", "\(Self.currentVersion) is the latest version.")
        case .failed(let message):
            await Self.say("Couldn't check for updates", message)
        case .downloading, .installing:
            await Self.say("Lanewise is updating", "The new version is being downloaded and put in place. Lanewise reopens when it is done.")
        case .idle, .checking:
            break
        }
    }

    /// Whether Overview shows the update row: there is something to install, it's being installed, or that went wrong.
    var wantsAttention: Bool {
        switch state {
        case .available, .downloading, .installing, .failed: true
        case .idle, .checking, .upToDate: false
        }
    }

    private static func say(_ title: String, _ text: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        _ = await present(alert)
    }

    /// Shows a dialog and waits for its answer. The dialog is run by the run loop itself, not from inside this task:
    /// a modal dialog opened inside a main-actor task holds up every other main-actor task until it is closed (the
    /// poll that follows the game among them), because the main queue isn't served again from inside one of its own
    /// jobs.
    private static func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform(inModes: [.common]) {
                let response = MainActor.assumeIsolated { alert.runModal() }
                continuation.resume(returning: response)
            }
        }
    }
}

/// The step that touches the disk: unpack a downloaded `Lanewise.zip`, check the app inside and swap it in.
/// Separate from the updater so the diagnostics can run it on a throwaway bundle.
enum AppUpdateInstaller {
    enum InstallError: LocalizedError, Equatable {
        case unzip(String)
        case noApp
        case wrongApp(String)
        case notNewer(found: String, current: String)
        case signature(String)
        case needsNewerMacOS(String)
        case replace(String)
        /// The new copy couldn't be put in place and the old one couldn't be moved back: where the old one is.
        case stranded(String)

        var errorDescription: String? {
            switch self {
            case .unzip(let detail): "The download couldn't be unpacked. \(detail)"
            case .noApp: "The download has no app in it."
            case .wrongApp(let detail): "The download isn't Lanewise (\(detail))."
            case .notNewer(let found, let current): "The download is version \(found), which isn't newer than \(current)."
            case .signature(let detail): "The downloaded app failed its integrity check. \(detail)"
            case .needsNewerMacOS(let minimum): "The new version needs macOS \(minimum) or later. Update macOS first; this copy keeps working."
            case .replace(let detail): "The new version couldn't be put in place. \(detail)"
            case .stranded(let path): "The new version couldn't be put in place, and the copy you had couldn't be moved back. It is at \(path): drag it to your Applications folder."
            }
        }
    }

    /// Unpacks `zip` into `workDirectory`, checks the app inside (the same bundle id, a later version, an intact
    /// signature) and puts it where `target` is. The old copy is moved into `workDirectory`, and moved back if the new
    /// one can't take its place. Returns the version now installed.
    static func install(zip: URL, replacing target: URL, workDirectory: URL, bundleID: String?, newerThan current: String,
                        macOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) async throws -> String {
        let files = FileManager.default
        let unpacked = workDirectory.appendingPathComponent("unpacked", isDirectory: true)
        try files.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let unzip = try await run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        guard unzip.status == 0 else { throw InstallError.unzip(unzip.output) }

        let contents = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
        guard let app = contents.first(where: { $0.pathExtension == "app" }) else { throw InstallError.noApp }
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String,
              let identifier = info["CFBundleIdentifier"] as? String else { throw InstallError.wrongApp("it has no version") }
        if let bundleID, identifier != bundleID { throw InstallError.wrongApp(identifier) }
        guard AppVersion.isNewer(version, than: current) else { throw InstallError.notNewer(found: version, current: current) }
        // A version this Mac can't run would take the place of one it can.
        let minimum = info["LSMinimumSystemVersion"] as? String
        guard runs(on: macOS, minimum: minimum) else { throw InstallError.needsNewerMacOS(minimum ?? "") }
        let signature = try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard signature.status == 0 else { throw InstallError.signature(signature.output) }
        // Lanewise downloaded it itself, so there is normally no quarantine mark; make sure of it.
        _ = try? await run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])

        // Two renames on one disk: the old copy steps aside, the new one takes its place.
        let old = workDirectory.appendingPathComponent("previous.app", isDirectory: true)
        do {
            try files.moveItem(at: target, to: old)
        } catch {
            throw InstallError.replace(error.localizedDescription)
        }
        do {
            try files.moveItem(at: app, to: target)
        } catch {
            // Put the old copy back; part of the new one may be in its way.
            try? files.removeItem(at: target)
            do {
                try files.moveItem(at: old, to: target)
            } catch {
                throw InstallError.stranded(old.path)
            }
            throw InstallError.replace(error.localizedDescription)
        }
        return version
    }

    /// Whether an app that asks for macOS `minimum` ("14.0") or later runs on `system`. No minimum runs anywhere.
    static func runs(on system: OperatingSystemVersion, minimum: String?) -> Bool {
        let wanted = AppVersion.parts(minimum ?? "")
        let have = [system.majorVersion, system.minorVersion, system.patchVersion]
        for index in 0..<min(wanted.count, have.count) where wanted[index] != have[index] {
            return have[index] > wanted[index]
        }
        return true
    }

    /// Runs a system tool and waits for it without blocking the app. The tools used here say very little.
    static func run(_ tool: String, _ arguments: [String]) async throws -> (status: Int32, output: String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.terminationHandler = { finished in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: (finished.terminationStatus, text))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
