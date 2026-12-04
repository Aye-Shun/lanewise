import Foundation

/// The last things Lanewise did with the League client, as short lines: what a rune import found and changed, how the
/// players of a game loaded, which phase followed which. Copy Diagnostics includes them, so a problem that only shows
/// in a real game can be worked out afterwards. A line carries counts, steps and League's own error text; never a Riot
/// ID, a player's name or a champion. The last 80 lines are kept on this Mac, and a preview writes none.
final class ActivityLog: @unchecked Sendable {
    static let shared = ActivityLog()
    static let limit = 80
    private static let key = "activityLog"

    private let lock = NSLock()
    private var lines: [String]
    private let defaults: UserDefaults?

    /// `defaults` nil keeps the lines in memory only (diagnostics).
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        lines = defaults?.stringArray(forKey: Self.key) ?? []
    }

    func record(_ text: String, at date: Date = Date()) {
        let line = "\(Self.stamp(date))  \(text)"
        lock.lock()
        lines.append(line)
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        let kept = lines
        lock.unlock()
        defaults?.set(kept, forKey: Self.key)
    }

    /// Oldest first.
    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }

    func clear() {
        lock.lock()
        lines = []
        lock.unlock()
        defaults?.removeObject(forKey: Self.key)
    }

    /// An error's text as a line may carry it: without the champion it was about (a rune page is named for one) and
    /// without long numbers (the ids of an account or a page), and no longer than a line should be.
    static func scrub(_ text: String, champion: String? = nil) -> String {
        var result = text.replacingOccurrences(of: "\n", with: " ")
        if let champion, !champion.isEmpty { result = result.replacingOccurrences(of: champion, with: "<champion>") }
        result = result.replacingOccurrences(of: "[0-9]{6,}", with: "#", options: .regularExpression)
        return result.count > 240 ? String(result.prefix(240)) + "…" : result
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
    }
}
