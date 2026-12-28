import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import MagicMouseCore

/// Passive (`.listenOnly`) Quartz event monitor that tracks cursor motion, physical mouse button presses,
/// active surface scrolling, and coasting momentum scrolling without ever blocking or delaying macOS input.
final class SystemEventMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var cursorPosition: CGPoint = .zero
    private var pressedButtonMask: UInt32 = 0
    private var lastPhysicalClickTimestamp: TimeInterval = -1000
    private var lastActiveScrollTimestamp: TimeInterval = -1000
    private var isMomentumScrollActive: Bool = false
    private var lastMomentumScrollTimestamp: TimeInterval = -1000
    private var cachedDoubleClickInterval: TimeInterval = 0.5
    private var lastDoubleClickFetchTimestamp: TimeInterval = -1000

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init() {
        if let loc = CGEvent(source: nil)?.location {
            cursorPosition = loc
        }
    }

    deinit {
        stop()
    }

    func start() {
        guard eventTap == nil else { return }

        let types: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .mouseMoved,
            .scrollWheel
        ]

        var mask: CGEventMask = 0
        for type in types {
            mask |= (1 << CGEventMask(type.rawValue))
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<SystemEventMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handleCGEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    /// Ensures the passive event tap is created once permissions become available.
    func ensureStarted() {
        if eventTap == nil {
            start()
        }
    }

    func snapshot(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> SystemActivitySnapshot {
        // Refresh doubleClickInterval periodically (cheap read, avoids main-thread enforcement issues)
        let liveLoc = CGEvent(source: nil)?.location
        let systemPressedMask = UInt32(truncatingIfNeeded: NSEvent.pressedMouseButtons)

        lock.lock()
        if (now - lastDoubleClickFetchTimestamp) > 2.0 {
            cachedDoubleClickInterval = max(0.15, NSEvent.doubleClickInterval)
            lastDoubleClickFetchTimestamp = now
        }
        if let liveLoc {
            cursorPosition = liveLoc
        }
        // Auto-expire momentum scroll flag if no momentum events arrived in > 130ms
        if isMomentumScrollActive && (now - lastMomentumScrollTimestamp) > 0.13 {
            isMomentumScrollActive = false
        }

        // A missing mouse-up (e.g. event tap interrupted) must not suppress
        // every subsequent tap. Keep a short grace period for event ordering.
        if pressedButtonMask != 0, now - lastPhysicalClickTimestamp > 0.080 {
            pressedButtonMask &= systemPressedMask
        }
        let snap = SystemActivitySnapshot(
            cursorPosition: cursorPosition,
            isPhysicalButtonPressed: (pressedButtonMask != 0) || (systemPressedMask != 0 && (now - lastPhysicalClickTimestamp) < 5.0),
            lastPhysicalClickTimestamp: lastPhysicalClickTimestamp,
            isMomentumScrollActive: isMomentumScrollActive,
            lastActiveScrollTimestamp: lastActiveScrollTimestamp,
            doubleClickInterval: cachedDoubleClickInterval
        )
        lock.unlock()
        return snap
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        // Ignore synthetic clicks emitted by our own ClickSynthesizer
        if event.getIntegerValueField(.eventSourceUserData) == ClickSynthesizer.syntheticEventTag {
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let location = event.location

        lock.lock()
        defer { lock.unlock() }

        cursorPosition = location

        switch type {
        case .leftMouseDown:
            pressedButtonMask |= 1
            lastPhysicalClickTimestamp = now
        case .leftMouseUp:
            pressedButtonMask &= ~1
            lastPhysicalClickTimestamp = now
        case .rightMouseDown:
            pressedButtonMask |= 2
            lastPhysicalClickTimestamp = now
        case .rightMouseUp:
            pressedButtonMask &= ~2
            lastPhysicalClickTimestamp = now
        case .otherMouseDown:
            let btn = UInt32(clamping: event.getIntegerValueField(.mouseEventButtonNumber))
            pressedButtonMask |= (1 << min(btn, 30))
            lastPhysicalClickTimestamp = now
        case .otherMouseUp:
            let btn = UInt32(clamping: event.getIntegerValueField(.mouseEventButtonNumber))
            pressedButtonMask &= ~(1 << min(btn, 30))
            lastPhysicalClickTimestamp = now
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            lastPhysicalClickTimestamp = now
        case .scrollWheel:
            let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
            if momentumPhase != 0 {
                // MomentumPhase: 1 = begin, 2 = continue, 3 = end
                if momentumPhase == 1 || momentumPhase == 2 {
                    isMomentumScrollActive = true
                    lastMomentumScrollTimestamp = now
                } else {
                    isMomentumScrollActive = false
                }
            } else {
                let dyPt = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
                let dxPt = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
                let dyLine = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
                let dxLine = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
                let scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)

                if dyPt != 0 || dxPt != 0 || dyLine != 0 || dxLine != 0 || scrollPhase == 1 || scrollPhase == 2 {
                    lastActiveScrollTimestamp = now
                    isMomentumScrollActive = false
                }
            }
        default:
            break
        }
    }
}
