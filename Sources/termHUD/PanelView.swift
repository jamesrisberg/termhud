import SwiftUI

/// Compact top header bar for the hover terminal panel: displays the working directory,
/// Secure Keyboard Entry indicator when active, and quick session actions.
struct PanelHeaderView: View {
    @ObservedObject var model: AppModel
    var onOpenInTerminal: () -> Void
    var onNewSession: () -> Void
    var onHide: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Text(model.displayDirectory)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.head)

            if model.secureInputActive {
                HStack(spacing: 3) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Secure Input")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.yellow.opacity(0.95))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.yellow.opacity(0.14), in: Capsule())
            } else if !model.isSessionRunning, model.lastExitCode != nil {
                Text("Exited")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange.opacity(0.9))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.orange.opacity(0.14), in: Capsule())
            }

            Spacer(minLength: 8)

            HeaderIconButton(symbol: "arrow.up.forward.app", help: "Open directory in Terminal", action: onOpenInTerminal)
            HeaderIconButton(symbol: "arrow.clockwise", help: "New terminal session", action: onNewSession)
            HeaderIconButton(symbol: "xmark", help: "Hide termHUD (Esc Esc)", action: onHide)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
    }
}

private struct HeaderIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(hovered ? Color.white.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}
