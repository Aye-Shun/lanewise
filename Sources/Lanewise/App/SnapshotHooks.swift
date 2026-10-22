import Foundation

/// Where each feature track prepares its own data for a snapshot scene (see the `SnapshotHooks+*.swift`
/// files). The runner owns the scene list; the hooks only warm caches and set in-memory overrides,
/// and never write settings.
@MainActor
enum SnapshotHooks {
    /// The pick board's sort for the `pickboard` scene (`--sort`), applied in memory only.
    static var pickBoardSort: PickBoardSort?
}
