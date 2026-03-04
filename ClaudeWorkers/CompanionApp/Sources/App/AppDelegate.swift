import AppKit
import os

/// Application delegate managing the lifecycle of the companion app.
///
/// On launch, starts the HTTP/WebSocket server and begins Bonjour advertising.
/// On termination, gracefully shuts down the server.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "AppDelegate")

    /// The central session manager (shared with the SwiftUI views).
    let sessionManager = SessionManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        logger.info("Claude Workers Companion launching")
        sessionManager.startServer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        logger.info("Claude Workers Companion terminating")
        sessionManager.stopServer()
    }

    /// Keep the app running even when all windows are closed (menu bar app behavior).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
