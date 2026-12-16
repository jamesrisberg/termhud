import CoreGraphics
import Foundation

/// Computes the panel's resting frame along a screen edge when shown via hotkey or menu
/// without a MacHUD dock placement (`assignedFrame` / `anchor`).
public enum DropEdgeLayout {
    public static let defaultMargin: CGFloat = 12

    public static func frame(
        size: CGSize,
        edge: DropEdge,
        in visibleFrame: CGRect,
        margin: CGFloat = defaultMargin
    ) -> CGRect {
        let clampedWidth = min(size.width, max(100, visibleFrame.width - margin * 2))
        let clampedHeight = min(size.height, max(60, visibleFrame.height - margin * 2))
        let x: CGFloat
        let y: CGFloat
        switch edge {
        case .top:
            x = visibleFrame.midX - clampedWidth / 2
            y = visibleFrame.maxY - clampedHeight - margin
        case .bottom:
            x = visibleFrame.midX - clampedWidth / 2
            y = visibleFrame.minY + margin
        case .left:
            x = visibleFrame.minX + margin
            y = visibleFrame.midY - clampedHeight / 2
        case .right:
            x = visibleFrame.maxX - clampedWidth - margin
            y = visibleFrame.midY - clampedHeight / 2
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: clampedWidth.rounded(), height: clampedHeight.rounded())
    }
}
