import SwiftUI
import ClaudeWorkersShared

/// A floating status badge rendered as a RealityView attachment above each worker character.
///
/// Displays the agent name/ID, current state label, and current tool name.
/// Color-coded based on `AgentState.badgeColorHex`. Uses a rounded capsule
/// shape with a semi-transparent background. Billboard behavior (always
/// facing the camera) is handled automatically by RealityView attachments.
struct StatusBadgeView: View {

    let agentName: String?
    let state: AgentState
    let currentTool: String?

    var body: some View {
        VStack(spacing: 4) {
            // Agent name or placeholder
            Text(agentName ?? "Worker")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)

            // State label
            Text(state.displayLabel)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))

            // Current tool (if any)
            if let tool = currentTool {
                Text(tool)
                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            Capsule()
                .fill(badgeColor.opacity(0.85))
                .overlay {
                    Capsule()
                        .stroke(.white.opacity(0.2), lineWidth: 1)
                }
        }
        .shadow(color: badgeColor.opacity(0.4), radius: 8, y: 2)
        // Pulsing animation for attention-needed states
        .modifier(PulseModifier(shouldPulse: state == .waitingApproval || state == .error))
    }

    /// The badge color derived from the agent state.
    private var badgeColor: Color {
        Color(hex: state.badgeColorHex) ?? .gray
    }
}

// MARK: - Pulse Modifier

/// Applies a pulsing scale animation for states that require attention.
private struct PulseModifier: ViewModifier {
    let shouldPulse: Bool

    @State private var isPulsed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shouldPulse && isPulsed ? 1.08 : 1.0)
            .animation(
                shouldPulse
                    ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                    : .default,
                value: isPulsed
            )
            .onChange(of: shouldPulse) { _, newValue in
                isPulsed = newValue
            }
            .onAppear {
                isPulsed = shouldPulse
            }
    }
}

// MARK: - Preview

#Preview("Idle Badge") {
    StatusBadgeView(
        agentName: "researcher",
        state: .idle,
        currentTool: nil
    )
    .padding()
    .background(.black)
}

#Preview("Typing Badge") {
    StatusBadgeView(
        agentName: "engineer",
        state: .typing,
        currentTool: "Write"
    )
    .padding()
    .background(.black)
}

#Preview("Waiting Approval Badge") {
    StatusBadgeView(
        agentName: "team-lead",
        state: .waitingApproval,
        currentTool: "Bash"
    )
    .padding()
    .background(.black)
}
