import SwiftUI
import os
import ClaudeWorkersShared

/// A detail view shown when a user taps/selects a worker.
///
/// Displays full session details including session ID, tools used, time active,
/// and terminal content. Provides options to unassign the session or remove the worker.
struct WorkerDetailView: View {

    let workerId: UUID

    @Environment(WorkerManager.self) private var workerManager
    @Environment(ImmersiveViewModel.self) private var immersiveViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showRemoveConfirmation = false

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "WorkerDetailView"
    )

    private var worker: WorkerState? {
        immersiveViewModel.workers[workerId]
    }

    private var session: SessionInfo? {
        guard let sessionId = worker?.configuration.assignedSessionId else { return nil }
        return workerManager.allSessions[sessionId]
    }

    var body: some View {
        NavigationStack {
            Group {
                if let worker {
                    workerContent(worker)
                } else {
                    ContentUnavailableView(
                        "Worker Not Found",
                        systemImage: "questionmark.circle",
                        description: Text("This worker may have been removed.")
                    )
                }
            }
            .navigationTitle("Worker Details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                "Remove Worker",
                isPresented: $showRemoveConfirmation,
                titleVisibility: .visible
            ) {
                Button("Remove Worker", role: .destructive) {
                    removeWorker()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will remove the worker station from the scene. You can always place a new one.")
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func workerContent(_ worker: WorkerState) -> some View {
        List {
            // Status section
            Section("Status") {
                HStack {
                    Text("State")
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: worker.agentState.badgeColorHex) ?? .gray)
                            .frame(width: 8, height: 8)
                        Text(worker.agentState.displayLabel)
                            .foregroundStyle(.secondary)
                    }
                }

                if let tool = worker.currentTool {
                    HStack {
                        Text("Current Tool")
                        Spacer()
                        Text(tool)
                            .font(.body.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if let name = worker.agentName {
                    HStack {
                        Text("Agent Name")
                        Spacer()
                        Text(name)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Session section
            if let session {
                Section("Session") {
                    HStack {
                        Text("Session ID")
                        Spacer()
                        Text(session.id.prefix(20))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    if let teamName = session.teamName {
                        HStack {
                            Text("Team")
                            Spacer()
                            Text(teamName)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let path = session.projectPath {
                        HStack {
                            Text("Project")
                            Spacer()
                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    }

                    HStack {
                        Text("Started")
                        Spacer()
                        Text(session.startedAt, style: .relative)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("Last Event")
                        Spacer()
                        Text(session.lastEventAt, style: .relative)
                            .foregroundStyle(.secondary)
                    }

                    if session.isSubagent {
                        HStack {
                            Text("Type")
                            Spacer()
                            Label("Subagent", systemImage: "arrow.turn.down.right")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let task = session.currentTaskDescription {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Current Task")
                                .font(.subheadline)
                            Text(task)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // Terminal content
            if !worker.terminalLines.isEmpty {
                Section("Terminal") {
                    TerminalView(lines: worker.terminalLines)
                        .frame(height: 200)
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                }
            }

            // Worker info section
            Section("Worker") {
                HStack {
                    Text("Worker ID")
                    Spacer()
                    Text(workerId.uuidString.prefix(12))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Position")
                    Spacer()
                    let pos = worker.configuration.position
                    Text(String(format: "(%.2f, %.2f, %.2f)", pos.x, pos.y, pos.z))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Character")
                    Spacer()
                    Text(worker.configuration.characterModel.displayName)
                        .foregroundStyle(.secondary)
                }
            }

            // Actions section
            Section {
                if worker.configuration.assignedSessionId != nil {
                    Button {
                        unassignSession()
                    } label: {
                        Label("Unassign Session", systemImage: "xmark.circle")
                    }
                    .tint(.orange)
                }

                Button(role: .destructive) {
                    showRemoveConfirmation = true
                } label: {
                    Label("Remove Worker", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Actions

    private func unassignSession() {
        guard var worker = immersiveViewModel.workers[workerId] else { return }
        worker.configuration.assignedSessionId = nil
        worker.agentState = .inactive
        worker.agentName = nil
        worker.currentTool = nil
        worker.terminalLines = []
        immersiveViewModel.workers[workerId] = worker

        worker.entity?.updateAgentState(.inactive)
        worker.entity?.updateMonitorState(.inactive)

        Self.logger.info("Unassigned session from worker \(workerId.uuidString.prefix(8))")
    }

    private func removeWorker() {
        immersiveViewModel.removeWorker(workerId)
        Self.logger.info("Removed worker \(workerId.uuidString.prefix(8))")
        dismiss()
    }
}
