import Foundation

/// The regions OP.GG's lookups accept.
enum OPGGRegion: String, CaseIterable, Identifiable {
    case NA, EUW, EUNE, KR, JP, BR, LAN, LAS, OCE, TR, RU, ME, SG, TW, VN, PH, TH

    var id: String { rawValue }

    /// From the client's region code ("NA", "EUW") or platform id ("NA1", "EUN1", "LA2").
    static func from(lcu: String) -> OPGGRegion? {
        let code = lcu.trimmingCharacters(in: .whitespaces).uppercased()
        if let region = OPGGRegion(rawValue: code) { return region }
        let platforms: [String: OPGGRegion] = [
            "NA1": .NA, "EUW1": .EUW, "EUN1": .EUNE, "KR": .KR, "JP1": .JP, "BR1": .BR,
            "LA1": .LAN, "LA2": .LAS, "OC1": .OCE, "TR1": .TR, "RU": .RU, "ME1": .ME,
            "SG2": .SG, "TW2": .TW, "VN2": .VN, "PH2": .PH, "TH2": .TH,
        ]
        return platforms[code]
    }
}
