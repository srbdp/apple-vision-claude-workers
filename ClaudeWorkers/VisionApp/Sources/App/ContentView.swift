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

    @State private var sessionPickerItem: SheetItem?
    @State private var workerDetailItem: SheetItem?
    @State private var isTogglingImmersiveSpace = false
    @AppStorage("lastConnectedIP") private var manualIP: String = "192.168.1.96"
    @State private var showManualConnect = false

    private struct SheetItem: Identifiable {
        let id: UUID
    }

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "ContentView"
    )

    #if DEBUG
    @State private var debugStateIndex: Int = 0
    #endif

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                connectionStatusHeader
                Divider()
                workerListSection
                Divider()
                controlsFooter
                #if DEBUG
                Divider()
                debugControlsSection
                #endif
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
            .sheet(item: $sessionPickerItem) { item in
                SessionPickerView(workerId: item.id)
                    .environment(workerManager)
                    .onAppear {
                        workerManager.refreshSessions()
                    }
            }
            .sheet(item: $workerDetailItem) { item in
                WorkerDetailView(workerId: item.id)
                    .environment(workerManager)
                    .environment(immersiveViewModel)
            }
        }
    }

    // MARK: - Subviews

    /// Color for the connection status dot: green = connected, yellow = reconnecting, red = disconnected.
    private var connectionStatusColor: Color {
        if workerManager.isConnected {
            return .green
        } else if workerManager.isReconnecting || workerManager.isConnecting {
            return .yellow
        } else {
            return .red
        }
    }

    /// Text describing the current connection state.
    private var connectionStatusText: String {
        if workerManager.isConnected {
            return "Connected to \(workerManager.companionHostName)"
        } else if workerManager.isReconnecting {
            return "Reconnecting..."
        } else if workerManager.isConnecting {
            return "Searching for companion..."
        } else {
            return "Not Connected"
        }
    }

    private var connectionStatusHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(connectionStatusColor)
                    .frame(width: 10, height: 10)

                Text(connectionStatusText)
                    .font(.headline)

                Spacer()

                if workerManager.isConnecting || workerManager.isReconnecting {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            if !workerManager.isConnected {
                Button {
                    Task {
                        // Reset stuck state before attempting
                        workerManager.isConnecting = false
                        await workerManager.discoverAndConnect()
                    }
                } label: {
                    Label("Discover Mac Companion", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showManualConnect.toggle()
                } label: {
                    Label("Connect by IP Address", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if showManualConnect {
                    HStack {
                        TextField("Mac IP (e.g. 192.168.1.96)", text: $manualIP)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                        Button("Connect") {
                            Task {
                                let ip = manualIP.trimmingCharacters(in: .whitespaces)
                                guard !ip.isEmpty,
                                      let url = URL(string: "ws://\(ip):8099/stream") else {
                                    workerManager.lastError = "Invalid IP address"
                                    return
                                }
                                workerManager.isConnecting = false
                                do {
                                    try await workerManager.connect(to: url, hostName: ip)
                                } catch {
                                    workerManager.lastError = "Connect failed: \(error.localizedDescription)"
                                    Self.logger.error("Direct connect failed: \(error.localizedDescription)")
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 4)
                }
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
                            sessionPickerItem = SheetItem(id: worker.id)
                        } onSelect: {
                            workerDetailItem = SheetItem(id: worker.id)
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

    // MARK: - Debug Controls

    #if DEBUG
    private var debugControlsSection: some View {
        VStack(spacing: 10) {
            Text("Debug Controls")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button {
                    let position = SIMD3<Float>(0, 0.75, -1.5)
                    immersiveViewModel.placeWorker(at: position)
                    Self.logger.info("Debug: placed test worker at (0, 0.75, -1.5)")
                } label: {
                    Label("Place Worker", systemImage: "plus.circle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!immersiveViewModel.isImmersiveSpaceOpen)

                Button {
                    let sessionId = "debug-session-\(UUID().uuidString.prefix(8))"
                    let session = SessionInfo(
                        id: sessionId,
                        agentName: "Debug Agent",
                        projectPath: "/tmp/test-project",
                        state: .idle,
                        currentTool: "Bash",
                        terminalLines: [
                            "$ claude \"Hello from debug session\"",
                            "Starting Claude Code...",
                            "> Running Bash: npm test",
                            "PASS  src/app.test.ts",
                            "Tests: 12 passed, 12 total"
                        ]
                    )
                    workerManager.allSessions[sessionId] = session
                    Self.logger.info("Debug: injected mock session \(sessionId)")
                } label: {
                    Label("Mock Session", systemImage: "doc.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Button {
                    let allStates = AgentState.allCases
                    guard !immersiveViewModel.workers.isEmpty else {
                        Self.logger.warning("Debug: no workers to cycle state on")
                        return
                    }
                    let workerId = immersiveViewModel.workers.keys.sorted(by: {
                        $0.uuidString < $1.uuidString
                    }).first!
                    let nextState = allStates[debugStateIndex % allStates.count]
                    immersiveViewModel.updateWorkerState(
                        workerId,
                        state: nextState,
                        tool: nextState == .typing ? "Edit" : nextState == .reading ? "Read" : nil
                    )
                    debugStateIndex += 1
                    Self.logger.info("Debug: cycled worker to state \(nextState.rawValue)")
                } label: {
                    Label("Cycle State", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(immersiveViewModel.workers.isEmpty)

                Button {
                    guard let firstWorkerId = immersiveViewModel.workers.keys.sorted(by: {
                        $0.uuidString < $1.uuidString
                    }).first,
                    let firstSessionId = workerManager.allSessions.keys.sorted().first else {
                        Self.logger.warning("Debug: need both a worker and a session to assign")
                        return
                    }
                    immersiveViewModel.assignSession(firstSessionId, to: firstWorkerId)
                    // Feed terminal lines from the session
                    if let session = workerManager.allSessions[firstSessionId] {
                        immersiveViewModel.updateTerminalLines(
                            firstWorkerId,
                            lines: session.terminalLines
                        )
                    }
                    Self.logger.info("Debug: assigned session \(firstSessionId) to first worker")
                } label: {
                    Label("Assign First", systemImage: "link")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(
                    immersiveViewModel.workers.isEmpty ||
                    workerManager.allSessions.isEmpty
                )
            }

            // Current state display
            if let firstWorker = immersiveViewModel.workers.values.first {
                HStack(spacing: 6) {
                    Image(systemName: firstWorker.agentState.sfSymbolName)
                        .foregroundStyle(
                            Color(hex: firstWorker.agentState.badgeColorHex) ?? .gray
                        )
                    Text(firstWorker.agentState.displayLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let tool = firstWorker.currentTool {
                        Text("(\(tool))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
    #endif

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
