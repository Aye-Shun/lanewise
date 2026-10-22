import SwiftUI

/// Suggests a break between games after a run of losses. Filled in by the menu bar track.
@MainActor
enum TiltReminder {
    /// Called by `SessionStore` after a real game is recorded.
    static func gameRecorded() {}
}

/// The reminder as the `tilt` snapshot scene shows it (the soft banner and the notification text).
struct TiltReminderPreview: View {
    var body: some View {
        EmptyView()
    }
}
