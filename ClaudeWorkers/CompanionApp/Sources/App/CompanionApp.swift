import SwiftUI

/// Main entry point for the Claude Workers macOS Companion App.
///
/// This is a menu bar-only application (no dock icon, no main window).
/// It runs an HTTP/WebSocket server that receives events from Claude Code
/// hooks and forwards them to Vision Pro clients over the local network.
@main
struct CompanionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(sessionManager: appDelegate.sessionManager)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    /// The menu bar icon and badge showing active session count.
    private var menuBarLabel: some View {
        let count = appDelegate.sessionManager.activeSessions.count
        return HStack(spacing: 2) {
            Image(systemName: "cube.transparent.fill")
            if count > 0 {
                Text("\(count)")
                    .font(.caption2)
                    .monospacedDigit()
            }
        }
    }
}
