import ApplicationServices
import CoreGraphics
import Foundation
import MagicMouseCore

/// Synthesizes native macOS mouse click events (`CGEvent`) on a dedicated high-priority serial queue
/// with proper multi-click count (`kCGMouseEventClickState`), active keyboard modifiers, and self-tagging.
final class ClickSynthesizer: @unchecked Sendable {
    /// Tag stamped into `.eventSourceUserData` (`"MMSC"`) so `SystemEventMonitor` ignores our own synthetic clicks.
    static let syntheticEventTag: Int64 = 0x4D4D_5343

    private let queue = DispatchQueue(
        label: "io.github.sanghyun1128.magic-mouse-silence-click.click-synthesizer",
        qos: .userInteractive
    )
    private let debugLogging: Bool

    init(debugLogging: Bool = false) {
        self.debugLogging = debugLogging
    }

    func emitClick(_ action: TapClickAction) {
        queue.async { [debugLogging] in
            guard AXIsProcessTrusted() else {
                if debugLogging {
                    print("[ClickSynthesizer] Skipped click (\(action.button)): Accessibility permission not granted.")
                }
                return
            }

            let location = CGEvent(source: nil)?.location ?? .zero
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let source = CGEventSource(stateID: .hidSystemState)

            let downType: CGEventType
            let upType: CGEventType
            let cgButton: CGMouseButton

            switch action.button {
            case .left:
                downType = .leftMouseDown
                upType = .leftMouseUp
                cgButton = .left
            case .right:
                downType = .rightMouseDown
                upType = .rightMouseUp
                cgButton = .right
            }

            guard let downEvent = CGEvent(
                mouseEventSource: source,
                mouseType: downType,
                mouseCursorPosition: location,
                mouseButton: cgButton
            ),
            let upEvent = CGEvent(
                mouseEventSource: source,
                mouseType: upType,
                mouseCursorPosition: location,
                mouseButton: cgButton
            ) else {
                return
            }

            let clickCount = Int64(max(1, action.clickCount))

            downEvent.flags = flags
            downEvent.setIntegerValueField(.mouseEventClickState, value: clickCount)
            downEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

            upEvent.flags = flags
            upEvent.setIntegerValueField(.mouseEventClickState, value: clickCount)
            upEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

            downEvent.post(tap: .cghidEventTap)
            // Brief 8ms hold ensures Electron, games, webviews, and AppKit views reliably register every click
            // while remaining strictly ordered on this serial queue and imperceptible to the user.
            usleep(8_000)
            upEvent.post(tap: .cghidEventTap)

            if debugLogging {
                print(
                    String(
                        format: "[ClickSynthesizer] Emitted %@ click (count=%lld) at (%.1f, %.1f) from tap (x=%.2f, y=%.2f)",
                        action.button.rawValue,
                        clickCount,
                        location.x,
                        location.y,
                        action.normalizedX,
                        action.normalizedY
                    )
                )
            }
        }
    }
}
