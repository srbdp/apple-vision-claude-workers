import SwiftUI
import os
import ClaudeWorkersShared

/// Main window view showing connection status, worker list, and controls.
///
/// This serves as the control panel for the Claude Workers experience,
/// allowing users to connect to a Mac companion, manage the immersive
/// space, and view placed workers with their assigned sessions.
struct ContentView: View {

    @Environment(WorkerManager.self) private var workerManager
    @Environment(ImmersiveViewModel.self) private var immersiveViewModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    @State private var showSessionPicker = false
    @State private var selectedWorkerId: UUID?
    @State private var showWorkerDetail = false
    @State private var isTogglingImmersiveSpace = false

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "ContentView"
    )

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                connectionStatusHeader
                Divider()
                workerListSection
                Divider()
                controlsFooter
            }
            .navigationTitle("Claude Workers")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        workerManager.refreshSessions()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!workerManager.isConnected)
                }
            }
            .sheet(isPresented: $showSessionPicker) {
                if let workerId = selectedWorkerId {
                    SessionPickerView(workerId: workerId)
                        .environment(workerManager)
                }
            }
            .sheet(isPresented: $showWorkerDetail) {
                if let workerId = selectedWorkerId {
                    WorkerDetailView(workerId: workerId)
                        .environment(workerManager)
                        .environment(immersiveViewModel)
                }
            }
        }
    }

    // MARK: - Subviews

    private var connectionStatusHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(workerManager.isConnected ? Color.green : Color.red)
                    .frame(width: 10, height: 10)

                Text(workerManager.isConnected
                     ? "Connected to \(workerManager.companionHostName)"
                     : "Not Connected")
                    .font(.headline)

                Spacer()

                if workerManager.isConnecting {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            if !workerManager.isConnected {
                Button {
                    Task {
                        await workerManager.discoverAndConnect()
                    }
                } label: {
                    Label("Discover Mac Companion", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(workerManager.isConnecting)
            }

            if let error = workerManager.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding()
    }

    private var workerListSection: some View {
        Group {
            if immersiveViewModel.workers.isEmpty {
                ContentUnavailableView {
                    Label("No Workers Placed", systemImage: "person.3.fill")
                } description: {
                    Text("Open the immersive space and tap on a surface to place a worker station.")
                }
            } else {
                List {
                    ForEach(Array(immersiveViewModel.workers.values).sorted(by: {
                        $0.configuration.id.uuidString < $1.configuration.id.uuidString
                    })) { worker in
                        WorkerRowView(worker: worker) {
                            selectedWorkerId = worker.id
                            showSessionPicker = true
                        } onSelect: {
                            selectedWorkerId = worker.id
                            showWorkerDetail = true
                        }
                    }
                }
            }
        }
    }

    private var controlsFooter: some View {
        VStack(spacing: 12) {
            // Session count
            HStack {
                Text("Active Sessions: \(workerManager.allSessions.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Workers: \(immersiveViewModel.workers.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // Immersive space toggle
            Button {
                Task {
                    await toggleImmersiveSpace()
                }
            } label: {
                Label(
                    immersiveViewModel.isImmersiveSpaceOpen
                        ? "Close Immersive Space"
                        : "Open Immersive Space",
                    systemImage: immersiveViewModel.isImmersiveSpaceOpen
                        ? "xmark.circle.fill"
                        : "visionpro.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(immersiveViewModel.isImmersiveSpaceOpen ? .red : .blue)
            .disabled(isTogglingImmersiveSpace)
        }
        .padding()
    }

    // MARK: - Actions

    private func toggleImmersiveSpace() async {
        guard !isTogglingImmersiveSpace else { return }
        isTogglingImmersiveSpace = true
        defer { isTogglingImmersiveSpace = false }

        if immersiveViewModel.isImmersiveSpaceOpen {
            await dismissImmersiveSpace()
            Self.logger.info("Dismissed immersive space")
        } else {
            let result = await openImmersiveSpace(id: "WorkerSpace")
            switch result {
            case .opened:
                Self.logger.info("Immersive space opened successfully")
            case .userCancelled:
                Self.logger.info("User cancelled immersive space")
            case .error:
                Self.logger.error("Failed to open immersive space")
                workerManager.lastError = "Failed to open immersive space"
            @unknown default:
                Self.logger.warning("Unknown immersive space result")
            }
        }
    }
}

// MARK: - Worker Row

/// A single row in the worker list showing its assignment status.
private struct WorkerRowView: View {
    let worker: WorkerState
    let onAssign: () -> Void
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                // State indicator
                Circle()
                    .fill(Color(hex: worker.agentState.badgeColorHex) ?? .gray)
                    .frame(width: 12, height: 12)

                VStack(alignment: .leading, spacing: 2) {
                    if let sessionId = worker.configuration.assignedSessionId {
                        Text("Session: \(String(sessionId.prefix(12)))...")
                            .font(.subheadline.monospaced())
                    } else {
                        Text("Unassigned Worker")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Text(worker.agentState.displayLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let tool = worker.currentTool {
                        Text("Tool: \(tool)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                if worker.configuration.assignedSessionId == nil {
                    Button("Assign", action: onAssign)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Color Extension

extension Color {
    /// Initialize a Color from a hex string (e.g., "#FF0000").
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.hasPrefix("#") ? String(hexSanitized.dropFirst()) : hexSanitized

        guard hexSanitized.count == 6,
              let hexNumber = UInt64(hexSanitized, radix: 16) else {
            return nil
        }

        let r = Double((hexNumber & 0xFF0000) >> 16) / 255.0
        let g = Double((hexNumber & 0x00FF00) >> 8) / 255.0
        let b = Double(hexNumber & 0x0000FF) / 255.0

        self.init(red: r, green: g, blue: b)
    }
}
