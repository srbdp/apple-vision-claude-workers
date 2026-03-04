import SwiftUI
import os

/// A SwiftUI view rendered as a RealityView attachment on the virtual monitor.
///
/// Displays scrolling terminal content with a monospace font on a dark background,
/// mimicking a real terminal. Auto-scrolls to the bottom when new content arrives.
/// Sized to fit the monitor entity dimensions.
struct TerminalView: View {

    let lines: [String]

    /// Maximum number of visible lines to render for performance.
    private let maxVisibleLines: Int = 50

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "TerminalView"
    )

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        let displayLines = Array(lines.suffix(maxVisibleLines))
                        ForEach(Array(displayLines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 14, weight: .medium, design: .monospaced))
                                .foregroundStyle(colorForLine(line))
                                .lineLimit(2)
                                .truncationMode(.tail)
                                .id(index)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: lines.count) { _, _ in
                    let targetIndex = min(lines.count, maxVisibleLines) - 1
                    if targetIndex >= 0 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            scrollProxy.scrollTo(targetIndex, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(Color(red: 0.06, green: 0.08, blue: 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Line Coloring

    /// Returns a color hint based on the content of a terminal line.
    private func colorForLine(_ line: String) -> Color {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        // Error lines
        if trimmed.hasPrefix("Error") || trimmed.hasPrefix("error")
            || trimmed.contains("FAILED") || trimmed.contains("FATAL") {
            return Color(red: 1.0, green: 0.35, blue: 0.35)
        }

        // Warning lines
        if trimmed.hasPrefix("Warning") || trimmed.hasPrefix("warning")
            || trimmed.hasPrefix("WARN") {
            return Color(red: 1.0, green: 0.85, blue: 0.30)
        }

        // Success lines
        if trimmed.contains("SUCCESS") || trimmed.contains("PASS")
            || trimmed.hasPrefix("+") {
            return Color(red: 0.30, green: 1.0, blue: 0.50)
        }

        // Diff removal lines
        if trimmed.hasPrefix("-") && !trimmed.hasPrefix("--") {
            return Color(red: 1.0, green: 0.45, blue: 0.45)
        }

        // Comment / dimmed lines
        if trimmed.hasPrefix("#") || trimmed.hasPrefix("//") {
            return Color(red: 0.55, green: 0.60, blue: 0.65)
        }

        // Prompt lines
        if trimmed.hasPrefix("$") || trimmed.hasPrefix(">") {
            return Color(red: 0.50, green: 0.85, blue: 1.0)
        }

        // Default bright terminal green
        return Color(red: 0.0, green: 1.0, blue: 0.4)
    }
}

// MARK: - Preview

#Preview {
    TerminalView(lines: [
        "$ claude --team build-feature",
        "Starting Claude Code session...",
        "# Reading project structure",
        "> Scanning 42 files",
        "Writing src/components/Button.swift",
        "+ Added new component",
        "- Removed deprecated code",
        "Warning: Unused import detected",
        "Error: Type mismatch on line 42",
        "SUCCESS: All tests passed",
    ])
    .frame(width: 400, height: 250)
}
