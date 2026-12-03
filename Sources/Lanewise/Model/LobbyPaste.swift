import Foundation

/// Riot IDs out of pasted text: the champ select chat ("Name #TAG joined the lobby", one per line or run together),
/// or a list separated by commas, spaces or new lines.
enum LobbyPaste {
    /// A lobby is five, both teams ten.
    static let limit = 10

    /// What the chat says after a name; each one ends that name.
    private static let chatSuffixes = ["joined the lobby", "left the lobby", "joined the room", "left the room"]
    /// A name (anything but the characters that separate entries), then # and a tag of 2 to 5 letters or digits
    /// that ends there.
    private static let pattern = try? NSRegularExpression(pattern: "([^#,;\\n\\r\\t]+?)\\s*#\\s*([A-Za-z0-9]{2,5})(?![A-Za-z0-9])")

    /// The Riot IDs in `text` as "Name#TAG", in the order they appear, each once (whatever its capitals), ten at most.
    static func riotIDs(from text: String) -> [String] {
        var cleaned = text
        for suffix in chatSuffixes {
            cleaned = cleaned.replacingOccurrences(of: suffix, with: ",", options: .caseInsensitive)
        }
        guard let pattern else { return [] }
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        var found: [String] = []
        var seen: Set<String> = []
        for match in pattern.matches(in: cleaned, range: range) {
            guard let nameRange = Range(match.range(at: 1), in: cleaned), let tagRange = Range(match.range(at: 2), in: cleaned) else { continue }
            // A timestamp or a colon from the chat line can sit in front of the name.
            let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":[]()"))
            let name = cleaned[nameRange].trimmingCharacters(in: edges)
                .replacingOccurrences(of: "^\\d{1,2}:\\d{2}(:\\d{2})?\\s*(?i:am|pm)?\\]?\\s*", with: "", options: .regularExpression)
                .trimmingCharacters(in: edges)
            guard !name.isEmpty else { continue }
            let riotID = "\(name)#\(cleaned[tagRange])"
            guard seen.insert(riotID.lowercased()).inserted else { continue }
            found.append(riotID)
            if found.count == limit { break }
        }
        return found
    }

    /// More than one Riot ID: the text is a lobby, not a single player.
    static func isLobby(_ text: String) -> Bool { riotIDs(from: text).count > 1 }

    /// What the clipboard holds, for the Paste Lobby button.
    enum Clipboard: Equatable {
        /// No text on it at all.
        case empty
        /// Text, but no Riot ID in it.
        case noRiotIDs
        case player(String)
        case lobby([String])

        /// What to tell the player when there is nobody to look up.
        var note: String? {
            switch self {
            case .empty: "There is no text on the clipboard. In champ select, select the chat's lines and press ⌘C first."
            case .noRiotIDs: "No Riot IDs in what you copied. In champ select, select the chat's “joined the lobby” lines and press ⌘C first."
            case .player, .lobby: nil
            }
        }
    }

    /// Reads what was copied. Going through the clipboard, not the one-line search field, keeps every line of the chat.
    static func clipboard(_ text: String?) -> Clipboard {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        let found = riotIDs(from: text)
        switch found.count {
        case 0: return .noRiotIDs
        case 1: return .player(found[0])
        default: return .lobby(found)
        }
    }
}
