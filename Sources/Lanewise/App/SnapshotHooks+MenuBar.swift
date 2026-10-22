import Foundation

extension SnapshotHooks {
    /// Menu bar track: session games, the tilt reminder and the Discord payloads.
    static func prepareMenuBar(_ scene: String) async {
        guard scene == "menubar" || scene == "tilt" else { return }
        // The champion icons in the menu's results strip.
        let urls = Set(SessionStore.shared.today.prefix(5).compactMap { DataDragon.shared.championIcon($0.championId) })
        await withTaskGroup(of: Void.self) { group in
            for url in urls { group.addTask { _ = await ImageCache.shared.image(for: url) } }
        }
        // (`tilt` also prints when the reminder fires and when it doesn't.)
        if scene == "tilt" { TiltDiagnostics.run() }
    }
}
