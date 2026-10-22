import Foundation

extension SnapshotHooks {
    /// HUD track: the usual rune page of each enemy (for the Lanes tile's badge), and the Augments tile in the
    /// in-game ARAM scene, where it is off unless you turn it on (a scene never writes settings).
    static func prepareHUD(_ scene: String) async {
        let monitor = GameMonitor.shared
        if let live = monitor.live {
            let allyIsBlue = monitor.activeLivePlayer?.isBlueSide ?? monitor.myTeamIsBlue
            for enemy in live.allPlayers where enemy.isBlueSide != allyIsBlue {
                await MetaStore.shared.ensureChampion(DataDragon.shared.championKey(live: enemy), MetaPosition(clientPosition: enemy.position), monitor.gameMode,
                                                      sample: .other)
            }
        }
        if scene == "overlays-aram" {
            OverlayManager.shared.debugPanels = AppSettings.shared.enabledPanels.union([.augments])
            OverlayManager.shared.updateVisibility()
        }
    }
}
