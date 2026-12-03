import Foundation

/// The `update-test` and `update-install-test` snapshot scenes: the in-app updater's rules, checked without replacing
/// anything real.
enum UpdateDiagnostics {
    private static func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }

    /// GitHub's "latest release" answer, trimmed to what the updater reads, with a second asset that must be ignored.
    static func sampleRelease(tag: String = "v9.9.9", draft: Bool = false, prerelease: Bool = false,
                              asset: String = "https://github.com/Aye-Shun/lanewise/releases/download/v9.9.9/Lanewise.zip") -> Data {
        let json = """
        {"tag_name": "\(tag)", "name": "Lanewise", "draft": \(draft), "prerelease": \(prerelease),
         "html_url": "https://github.com/Aye-Shun/lanewise/releases/tag/\(tag)",
         "body": "- First point\\r\\n- **Second** point with `code`\\n\\nNot a list line",
         "assets": [{"name": "Notes.txt", "browser_download_url": "https://github.com/Aye-Shun/lanewise/releases/download/v9.9.9/Notes.txt", "size": 10},
                    {"name": "Lanewise.zip", "browser_download_url": "\(asset)", "size": 4942780}]}
        """
        return Data(json.utf8)
    }

    /// `update-test`: version numbers, reading a release, what is never offered, and where this copy stands. The last
    /// line asks GitHub for the real latest release; it reports and never fails (shared networks get rate limited).
    @MainActor
    static func run() async {
        // Versions.
        let newer: [(String, String)] = [("1.3.1", "1.3.0"), ("v1.4", "1.3.9"), ("1.10.0", "1.9.9"), ("2.0", "1.99.99"), ("1.3.0.1", "1.3")]
        let notNewer: [(String, String)] = [("1.3.0", "1.3.0"), ("1.3", "1.3.0"), ("v1.2.9", "1.3"), ("1.3.0-beta", "1.3.0"), ("nightly", "1.0"), ("", "1.0")]
        var versionsOK = true
        for pair in newer where !AppVersion.isNewer(pair.0, than: pair.1) { versionsOK = false }
        for pair in notNewer where AppVersion.isNewer(pair.0, than: pair.1) { versionsOK = false }
        check("update versions", versionsOK,
              "\(newer.count) newer pairs and \(notNewer.count) that aren't (1.10 is after 1.9, 1.3 is 1.3.0, a tag that isn't a version is never newer)")

        // A release that is newer.
        let offered: AppUpdate? = try? AppUpdater.update(from: sampleRelease(), current: "1.3.0")
        let expectedNotes: [String] = ["First point", "Second point with code"]
        let expectedDownload: String = AppUpdater.downloadPrefix + "v9.9.9/Lanewise.zip"
        let offeredNotes: [String] = offered?.notes ?? []
        let offeredDownload: String = offered?.download.absoluteString ?? ""
        let offeredOK: Bool = offered?.version == "9.9.9" && offeredNotes == expectedNotes && offered?.size == 4942780
            && offeredDownload == expectedDownload
        check("update offered", offeredOK,
              "version \(offered?.version ?? "none"), \(offered?.notes.count ?? 0) notes, from \(offered?.download.absoluteString ?? "nowhere")")

        // What is never offered.
        let same: AppUpdate? = try? AppUpdater.update(from: sampleRelease(), current: "9.9.9")
        let older: AppUpdate? = try? AppUpdater.update(from: sampleRelease(tag: "v1.2.0"), current: "1.3.0")
        let draft: AppUpdate? = try? AppUpdater.update(from: sampleRelease(draft: true), current: "1.3.0")
        let beta: AppUpdate? = try? AppUpdater.update(from: sampleRelease(prerelease: true), current: "1.3.0")
        let quiet: Bool = same == nil && older == nil && draft == nil && beta == nil
        check("update not offered", quiet, "the same version, an older one, a draft and a pre-release are all passed over")

        // A download from anywhere but this repository's releases is refused, and so is an answer that isn't a release.
        func refuses(_ data: Data) -> Bool {
            do {
                _ = try AppUpdater.update(from: data, current: "1.3.0")
                return false
            } catch {
                return true
            }
        }
        let elsewhere: Bool = refuses(sampleRelease(asset: "https://example.com/Aye-Shun/lanewise/releases/download/v9.9.9/Lanewise.zip"))
        let insecure: Bool = refuses(sampleRelease(asset: "http://github.com/Aye-Shun/lanewise/releases/download/v9.9.9/Lanewise.zip"))
        let otherRepo: Bool = refuses(sampleRelease(asset: "https://github.com/someone/else/releases/download/v9.9.9/Lanewise.zip"))
        let garbage: Bool = refuses(Data("<html>rate limited</html>".utf8))
        check("update download source", elsewhere && insecure && otherRepo && garbage,
              "another host \(elsewhere ? "refused" : "ACCEPTED"), plain http \(insecure ? "refused" : "ACCEPTED"), another repository \(otherRepo ? "refused" : "ACCEPTED"), not a release \(garbage ? "refused" : "ACCEPTED")")

        // Copies that can't replace themselves say why.
        let source = AppUpdater.installBlocker(bundle: URL(fileURLWithPath: "/tmp/build/debug"))
        let moved = AppUpdater.installBlocker(bundle: URL(fileURLWithPath: "/private/var/folders/ab/T/AppTranslocation/1234/d/Lanewise.app"))
        let locked = AppUpdater.installBlocker(bundle: URL(fileURLWithPath: "/System/Applications/Lanewise.app"))
        let blockersOK: Bool = source?.contains("built from source") == true && moved?.contains("Applications folder") == true && locked != nil
        check("update blockers", blockersOK, "built from source, opened from a download without moving it, and a folder it can't change each get a reason")

        // The notification for a new version: once per version, and only with its setting on.
        let announces: Bool = AppUpdater.shouldAnnounce("1.4.0", lastAnnounced: nil, enabled: true)
            && AppUpdater.shouldAnnounce("1.4.1", lastAnnounced: "1.4.0", enabled: true)
        let silent: Bool = !AppUpdater.shouldAnnounce("1.4.0", lastAnnounced: "1.4.0", enabled: true)
            && !AppUpdater.shouldAnnounce("1.4.0", lastAnnounced: nil, enabled: false)
        check("update notification", announces && silent, "a new version is announced once; the same one again, or with the setting off, isn't")

        // The automatic check: a day after an answer, an hour after a failure.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let never: Bool = AppUpdater.isDue(now: now, lastChecked: nil, retryAfter: nil)
        let recent: Bool = AppUpdater.isDue(now: now, lastChecked: now.addingTimeInterval(-3600), retryAfter: nil)
        let yesterday: Bool = AppUpdater.isDue(now: now, lastChecked: now.addingTimeInterval(-25 * 3600), retryAfter: nil)
        let failedJustNow: Bool = AppUpdater.isDue(now: now, lastChecked: nil, retryAfter: now.addingTimeInterval(AppUpdater.retryInterval - 60))
        let failedLongAgo: Bool = AppUpdater.isDue(now: now, lastChecked: nil, retryAfter: now.addingTimeInterval(-60))
        check("update check timing", never && !recent && yesterday && !failedJustNow && failedLongAgo,
              "due when never checked \(never), an hour after an answer \(recent), a day after \(yesterday); after a failure it waits "
              + "\(Int(AppUpdater.retryInterval / 60)) minutes (\(failedJustNow) before, \(failedLongAgo) after), not a day")

        // A version that asks for a newer macOS than this Mac has isn't installed over one that runs.
        func system(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
        }
        let runs: Bool = AppUpdateInstaller.runs(on: system(14, 0), minimum: "14.0") && AppUpdateInstaller.runs(on: system(15, 1), minimum: "14.0")
            && AppUpdateInstaller.runs(on: system(14, 2, 1), minimum: "14.2") && AppUpdateInstaller.runs(on: system(14, 0), minimum: nil)
            && AppUpdateInstaller.runs(on: system(14, 0), minimum: "14")
        let tooOld: Bool = !AppUpdateInstaller.runs(on: system(13, 6), minimum: "14.0") && !AppUpdateInstaller.runs(on: system(14, 1), minimum: "14.2")
            && !AppUpdateInstaller.runs(on: system(14, 6), minimum: "15")
        check("update macOS minimum", runs && tooOld, "14.0 runs on 14.0 and 15.1, nothing asked runs anywhere: \(runs); 14.0 on 13.6 and 15 on 14.6 don't: \(tooOld)")

        // The real thing, read only: nothing is saved and nothing is downloaded.
        do {
            if let latest = try await AppUpdater.fetchLatest(current: "0.0.1") {
                let sound: Bool = AppVersion.isNewer(latest.version, than: "1.1.9") && latest.download.absoluteString.hasPrefix(AppUpdater.downloadPrefix)
                check("update from GitHub", sound, "the latest release is \(latest.version), \(latest.size.map { "\($0 / 1024) KB" } ?? "size unknown"), \(latest.notes.count) notes, from \(latest.download.absoluteString)")
            } else {
                print("note update from GitHub: the latest release isn't a version this could offer")
            }
        } catch {
            print("note update from GitHub: not checked (\(error.localizedDescription))")
        }
    }

    /// `update-install-test --zip <Lanewise.zip> --target <an installed copy> [--bad-zip <a tampered one>]`: the step that
    /// touches the disk, on throwaway bundles made by `scripts/ci-checks.sh`.
    @MainActor
    static func installTest(arguments: [String]) async {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let zipPath = value("--zip"), let targetPath = value("--target") else {
            check("update install", false, "needs --zip and --target")
            return
        }
        let files = FileManager.default
        let target = URL(fileURLWithPath: targetPath)
        let bundleID = "local.lanewise.app"
        func version(_ app: URL) -> String {
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
            return info?["CFBundleShortVersionString"] as? String ?? "none"
        }
        func workDirectory() throws -> URL {
            try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        }
        /// Tries an install and says how it ended: the version installed, or the error.
        func attempt(_ zip: String, id: String?, newerThan current: String,
                     macOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) async -> Result<String, Error> {
            do {
                let work = try workDirectory()
                defer { try? files.removeItem(at: work) }
                let installed = try await AppUpdateInstaller.install(zip: URL(fileURLWithPath: zip), replacing: target, workDirectory: work,
                                                                     bundleID: id, newerThan: current, macOS: macOS)
                return .success(installed)
            } catch {
                return .failure(error)
            }
        }
        func refusal(_ result: Result<String, Error>) -> AppUpdateInstaller.InstallError? {
            if case .failure(let error) = result { return error as? AppUpdateInstaller.InstallError }
            return nil
        }
        let before = version(target)

        // A download that was changed after it was signed is refused, and the installed copy stays.
        if let bad = value("--bad-zip") {
            let result = await attempt(bad, id: bundleID, newerThan: before)
            var refused = false
            if case .signature? = refusal(result) { refused = true }
            check("update refuses a changed app", refused && version(target) == before,
                  "\(refusal(result)?.localizedDescription ?? "it was installed"); the installed copy is still \(version(target))")
        }
        // An app that isn't Lanewise is refused.
        let foreign = await attempt(zipPath, id: "com.example.other", newerThan: before)
        var wrongApp = false
        if case .wrongApp? = refusal(foreign) { wrongApp = true }
        check("update refuses another app", wrongApp && version(target) == before, refusal(foreign)?.localizedDescription ?? "it was installed")

        // A version this Mac is too old for is refused (the bundle asks for macOS 14; this pretends to be 13.6).
        let old = await attempt(zipPath, id: bundleID, newerThan: before, macOS: OperatingSystemVersion(majorVersion: 13, minorVersion: 6, patchVersion: 0))
        var needsNewer = false
        if case .needsNewerMacOS? = refusal(old) { needsNewer = true }
        check("update refuses a version this Mac can't run", needsNewer && version(target) == before, refusal(old)?.localizedDescription ?? "it was installed")

        // The real install: the new version takes the installed copy's place, signature intact.
        let installed = await attempt(zipPath, id: bundleID, newerThan: before)
        let after = version(target)
        var installedVersion = "nothing"
        if case .success(let found) = installed { installedVersion = found }
        let signature = try? await AppUpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
        let binary = files.isExecutableFile(atPath: target.appendingPathComponent("Contents/MacOS/Lanewise").path)
        let installedOK: Bool = installedVersion == after && AppVersion.isNewer(after, than: before) && signature?.status == 0 && binary
        check("update installs", installedOK,
              "\(before) was replaced by \(after); signature \(signature?.status == 0 ? "intact" : "BROKEN"); executable \(binary ? "in place" : "MISSING")"
                + (refusal(installed).map { " (\($0.localizedDescription))" } ?? ""))

        // The same download again isn't newer any more.
        let again = await attempt(zipPath, id: bundleID, newerThan: after)
        var stale = false
        if case .notNewer? = refusal(again) { stale = true }
        check("update refuses the same version", stale && version(target) == after, refusal(again)?.localizedDescription ?? "it was installed again")

        relaunchTest()
    }

    /// The script that reopens Lanewise after an update, with stand-ins: folders for the apps, and in place of `open` a
    /// script that "opens" only an app with a file named `opens` in it, and writes down what it was asked.
    @MainActor
    private static func relaunchTest() {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("lanewise-relaunch-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let log = root.appendingPathComponent("opened.log")
        let opener = root.appendingPathComponent("open.sh")
        /// A process that has already ended, for the script to wait on.
        func endedProcess() -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            try? process.run()
            process.waitUntilExit()
            return process.processIdentifier
        }
        /// Lays out an installed app (new) and the folder with the previous one, runs the script, and reports.
        func run(_ name: String, newOpens: Bool) -> (app: URL, work: URL, opened: [String]) {
            let app = root.appendingPathComponent("\(name)/Lanewise.app", isDirectory: true)
            let work = root.appendingPathComponent("\(name)/work", isDirectory: true)
            let previous = work.appendingPathComponent("previous.app", isDirectory: true)
            try? files.createDirectory(at: app, withIntermediateDirectories: true)
            try? files.createDirectory(at: previous, withIntermediateDirectories: true)
            try? Data("new".utf8).write(to: app.appendingPathComponent("version"))
            try? Data("old".utf8).write(to: previous.appendingPathComponent("version"))
            try? Data().write(to: previous.appendingPathComponent("opens"))
            if newOpens { try? Data().write(to: app.appendingPathComponent("opens")) }
            try? files.removeItem(at: log)
            if let process = try? AppUpdater.startRelaunch(app, cleanup: work, pid: endedProcess(), opener: opener.path) {
                process.waitUntilExit()
            }
            let opened = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            return (app, work, opened)
        }
        func installed(_ app: URL) -> String { (try? String(contentsOf: app.appendingPathComponent("version"), encoding: .utf8)) ?? "nothing" }
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            let script = "#!/bin/sh\necho \"$*\" >> \"\(log.path)\"\n[ -e \"$1/opens\" ]\n"
            try Data(script.utf8).write(to: opener)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        } catch {
            check("update reopens", false, "couldn't set up: \(error.localizedDescription)")
            return
        }

        // The usual case: the new version opens, and the folder with the old copy goes.
        let fine = run("fine", newOpens: true)
        let fineOK: Bool = installed(fine.app) == "new" && !files.fileExists(atPath: fine.work.path) && fine.opened == [fine.app.path]
        check("update reopens", fineOK, "the new version was opened \(fine.opened.count) time(s), is still in place (\(installed(fine.app))), "
              + "and the old copy's folder is \(files.fileExists(atPath: fine.work.path) ? "STILL THERE" : "gone")")

        // The new version won't open: the old copy goes back where it was and is opened, told to say what happened.
        let broken = run("broken", newOpens: false)
        let expected: [String] = [broken.app.path, "\(broken.app.path) --args \(AppUpdater.rolledBackFlag)"]
        let brokenOK: Bool = installed(broken.app) == "old" && !files.fileExists(atPath: broken.work.path) && broken.opened == expected
        check("update puts the old version back", brokenOK, "a new version that wouldn't open was replaced by the \(installed(broken.app)) one, "
              + "which was opened with \(broken.opened.last?.components(separatedBy: " ").last ?? "nothing"); asked to open \(broken.opened.count) time(s)")
    }
}
