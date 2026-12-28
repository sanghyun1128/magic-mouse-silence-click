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

    func emitClick(
        _ action: TapClickAction, at location: CGPoint, timestamp: TimeInterval,
        maxDrift: CGFloat, monitor: SystemEventMonitor, report: TapRecognizer.ContactReport?
    ) {
        queue.async { [debugLogging] in
            let start = ProcessInfo.processInfo.systemUptime
            var failure: String?
            var dispatchDrift: CGFloat?
            defer {
                if let report {
                    TouchLog.shared.record(report, at: Date(timeIntervalSinceNow: timestamp - ProcessInfo.processInfo.systemUptime),
                                           queueDelay: start - timestamp, failure: failure, dispatchDrift: dispatchDrift)
                }
            }
            guard AXIsProcessTrusted() else {
                failure = "accessibility"
                if debugLogging {
                    print("[ClickSynthesizer] Skipped click (\(action.button)): Accessibility permission not granted.")
                }
                return
            }

            // Never redirect a queued tap to a new cursor target or into a drag.
            let current = monitor.snapshot()
            let movement = hypot(current.cursorPosition.x - location.x, current.cursorPosition.y - location.y)
            dispatchDrift = movement
            guard ProcessInfo.processInfo.systemUptime - timestamp <= 0.150 else {
                failure = "staleTap"
                return
            }
            guard !current.isPhysicalButtonPressed, current.lastPhysicalClickTimestamp < timestamp,
                  !current.isMomentumScrollActive, current.lastActiveScrollTimestamp < timestamp else {
                failure = "interveningInput"
                return
            }
            guard movement <= maxDrift else {
                failure = "cursorMoved"
                return
            }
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
                failure = "eventCreation"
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
