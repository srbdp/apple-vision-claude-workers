import SwiftUI
import RealityKit
import os

/// Main entry point for the Claude Workers visionOS application.
///
/// Provides a WindowGroup for the control panel and an ImmersiveSpace
/// for the mixed-reality worker visualization.
@main
struct ClaudeWorkersApp: App {

    // MARK: - State

    @State private var workerManager = WorkerManager()
    @State private var immersiveViewModel = ImmersiveViewModel()
    @State private var spatialAudioManager = SpatialAudioManager()

    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "App"
    )

    // MARK: - Body

    var body: some SwiftUI.Scene {
        WindowGroup {
            ContentView()
                .environment(workerManager)
                .environment(immersiveViewModel)
                .environment(spatialAudioManager)
                .onAppear {
                    // Wire the worker manager to the immersive view model and audio manager
                    workerManager.immersiveViewModel = immersiveViewModel
                    workerManager.audioManager = spatialAudioManager
                }
        }
        .defaultSize(width: 520, height: 640)

        ImmersiveSpace(id: "WorkerSpace") {
            ImmersiveView()
                .environment(workerManager)
                .environment(immersiveViewModel)
                .environment(spatialAudioManager)
                .onAppear {
                    immersiveViewModel.isImmersiveSpaceOpen = true
                    Self.logger.info("Immersive space opened")
                }
                .onDisappear {
                    immersiveViewModel.isImmersiveSpaceOpen = false
                    Self.logger.info("Immersive space closed")
                }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
