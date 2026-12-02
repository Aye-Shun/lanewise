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
            let name = cleaned[nameRange].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":[]()")))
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
}
