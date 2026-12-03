import AppKit
import SwiftUI

/// The Update button and what it is doing: always in Settings → General → Updates, and on Overview when a newer
/// version is out. Nothing is downloaded or replaced until the button is clicked.
struct UpdateRow: View {
    @Environment(GameMonitor.self) private var monitor
    private let updater = AppUpdater.shared

    var body: some View {
        let state = updater.state
        // Only worth working out when there is something to install.
        let blocker: String? = updater.update == nil ? nil : AppUpdater.installBlocker()
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(state))
                if let detail = detail(state, blocker: blocker) {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control(state, blocker: blocker)
        }
    }

    private var current: String { AppUpdater.currentVersion }

    /// A real game, not a preview of one.
    private var inGame: Bool { monitor.status != .demo && monitor.phase.isInGame }

    private func title(_ state: AppUpdater.State) -> String {
        switch state {
        case .idle, .failed: current == "dev" ? "Lanewise, built from source" : "Lanewise \(current)"
        case .checking: "Checking for updates…"
        case .upToDate: "Lanewise \(current) is up to date"
        case .available(let update): "Lanewise \(update.version) is available"
        case .downloading(let update): "Downloading Lanewise \(update.version)…"
        case .installing(let update): "Installing Lanewise \(update.version)…"
        }
    }

    private func detail(_ state: AppUpdater.State, blocker: String?) -> String? {
        switch state {
        case .idle, .upToDate:
            return updater.lastChecked.map { "Last checked \(Format.relative($0))" }
        case .checking, .downloading:
            return nil
        case .installing:
            return "Lanewise reopens in a moment."
        case .available:
            if let blocker { return blocker }
            if inGame { return "You're in a game. Update after it: Lanewise has to reopen." }
            return "You have \(current). Lanewise downloads it, replaces this copy and reopens."
        case .failed(let message):
            return message
        }
    }

    @ViewBuilder private func control(_ state: AppUpdater.State, blocker: String?) -> some View {
        switch state {
        case .idle, .upToDate:
            Button("Check for Updates") { Task { await updater.check() } }
        case .failed:
            Button("Try Again") { Task { await updater.check() } }
        case .checking, .downloading, .installing:
            ProgressView().controlSize(.small)
        case .available(let update):
            if blocker != nil {
                Button("Download Page") {
                    if let page = update.page { NSWorkspace.shared.open(page) }
                }
                .disabled(update.page == nil)
            } else {
                Button("Update and Reopen") { Task { await updater.install() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(inGame)
            }
        }
    }
}
