import SwiftUI
import ClaudeWorkersShared

/// The main view displayed in the menu bar popover.
/// Shows connection status, active sessions, and configuration controls.
struct MenuBarView: View {
    let sessionManager: SessionManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Divider()
            connectionSection
            Divider()
            sessionsSection
            Divider()
            controlsSection
        }
        .frame(width: 320)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Image(systemName: "cube.transparent")
                .foregroundStyle(.blue)
                .font(.title3)
            Text("Claude Workers")
                .font(.headline)
            Spacer()
            serverStatusBadge
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var serverStatusBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(sessionManager.isServerRunning ? Color.green : Color.red)
                .frame(width: 8, height: 8)
            Text(sessionManager.isServerRunning ? "Running" : "Stopped")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Connection Status

    private var connectionSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "visionpro")
                .foregroundStyle(sessionManager.connectedClientCount > 0 ? .blue : .secondary)

            if sessionManager.connectedClientCount > 0 {
                Text("\(sessionManager.connectedClientCount) Vision Pro client\(sessionManager.connectedClientCount == 1 ? "" : "s") connected")
                    .font(.caption)
            } else {
                Text("No Vision Pro clients connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Sessions List

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Active Sessions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text("\(sessionManager.activeSessions.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            if sessionManager.activeSessions.isEmpty {
                Text("No active sessions")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(sessionManager.activeSessions) { session in
                            SessionRow(session: session)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - Controls

    private var controlsSection: some View {
        VStack(spacing: 4) {
            if sessionManager.areHooksConfigured {
                Button {
                    sessionManager.removeHooks()
                } label: {
                    Label("Remove Hooks", systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            } else {
                Button {
                    sessionManager.installHooks()
                } label: {
                    Label("Configure Hooks", systemImage: "gearshape.2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }

            Divider()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit Claude Workers", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Session Row

/// A single session entry in the sessions list.
struct SessionRow: View {
    let session: SessionInfo

    var body: some View {
        HStack(spacing: 8) {
            stateIcon
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if session.isSubagent {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(sessionDisplayName)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Text(session.state.displayLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let tool = session.currentTool {
                        Text("- \(tool)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            Text(timeAgo(session.lastEventAt))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var sessionDisplayName: String {
        if let name = session.agentName, !name.isEmpty {
            return name
        }
        // Show a truncated session ID.
        let id = session.id
        if id.count > 12 {
            return String(id.prefix(8)) + "..."
        }
        return id
    }

    private var stateIcon: some View {
        Group {
            switch session.state {
            case .inactive:
                Image(systemName: "circle.dashed")
                    .foregroundStyle(.gray)
            case .starting:
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundStyle(.blue)
            case .idle:
                Image(systemName: "brain")
                    .foregroundStyle(.orange)
            case .typing:
                Image(systemName: "keyboard.fill")
                    .foregroundStyle(.green)
            case .reading:
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(.blue)
            case .searching:
                Image(systemName: "globe")
                    .foregroundStyle(.purple)
            case .delegating:
                Image(systemName: "person.2.fill")
                    .foregroundStyle(.pink)
            case .planning:
                Image(systemName: "list.clipboard.fill")
                    .foregroundStyle(.yellow)
            case .waitingApproval:
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.red)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            case .celebrating:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .done:
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.gray)
            }
        }
        .font(.caption)
    }

    /// Format a date as a relative time string.
    private func timeAgo(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 5 {
            return "now"
        } else if interval < 60 {
            return "\(Int(interval))s"
        } else if interval < 3600 {
            return "\(Int(interval / 60))m"
        } else {
            return "\(Int(interval / 3600))h"
        }
    }
}
