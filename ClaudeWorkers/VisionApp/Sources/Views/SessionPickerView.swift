import SwiftUI
import os
import ClaudeWorkersShared

/// A sheet/popover for assigning a Claude Code session to a worker station.
///
/// Shows a list of active sessions from the Mac companion that have not yet
/// been assigned to a worker. Each row displays the session ID, agent name,
/// team name, and current state. Tapping a row assigns the session.
struct SessionPickerView: View {

    let workerId: UUID

    @Environment(WorkerManager.self) private var workerManager
    @Environment(\.dismiss) private var dismiss

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "SessionPickerView"
    )

    var body: some View {
        NavigationStack {
            Group {
                if workerManager.availableSessions.isEmpty {
                    ContentUnavailableView {
                        Label("No Available Sessions", systemImage: "terminal")
                    } description: {
                        if workerManager.isConnected {
                            Text("All active sessions are already assigned to workers, or no sessions are running.")
                        } else {
                            Text("Connect to a Mac companion to see active Claude Code sessions.")
                        }
                    }
                } else {
                    List(workerManager.availableSessions) { session in
                        Button {
                            assignSession(session)
                        } label: {
                            SessionRowView(session: session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Assign Session")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        workerManager.refreshSessions()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func assignSession(_ session: SessionInfo) {
        workerManager.immersiveViewModel?.assignSession(session.id, to: workerId)

        // Update the worker's agent name
        if var worker = workerManager.immersiveViewModel?.workers[workerId] {
            worker.agentName = session.agentName
            worker.terminalLines = session.terminalLines
            workerManager.immersiveViewModel?.workers[workerId] = worker
        }

        Self.logger.info("Assigned session \(session.id.prefix(12)) to worker \(workerId.uuidString.prefix(8))")
        dismiss()
    }
}

// MARK: - Session Row

/// A single row showing session details in the picker.
private struct SessionRowView: View {

    let session: SessionInfo

    var body: some View {
        HStack(spacing: 12) {
            // State color indicator
            Circle()
                .fill(Color(hex: session.state.badgeColorHex) ?? .gray)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 4) {
                // Session ID
                Text(session.id.prefix(20))
                    .font(.subheadline.monospaced())
                    .lineLimit(1)

                // Agent name / team
                HStack(spacing: 6) {
                    if let agentName = session.agentName {
                        Label(agentName, systemImage: "person.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let teamName = session.teamName {
                        Label(teamName, systemImage: "person.3.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Current state
                HStack(spacing: 6) {
                    Text(session.state.displayLabel)
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    if let tool = session.currentTool {
                        Text("(\(tool))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Project path
                if let path = session.projectPath {
                    Text(path)
                        .font(.caption2)
                        .foregroundStyle(.quaternary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer()

            // Subagent indicator
            if session.isSubagent {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Time active
            Text(session.startedAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
