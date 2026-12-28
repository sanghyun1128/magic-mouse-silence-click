import CoreGraphics
import Foundation

/// Configuration parameters for Magic Mouse tap-to-click recognition and anti-malfunction guards.
public struct TapRecognizerConfig: Equatable, Sendable {
    /// Minimum contact duration (seconds) to reject single-frame electrical noise / accidental micro-grazes.
    public var minTapDuration: TimeInterval = 0.018
    /// Maximum contact duration (seconds) for a tap; longer contacts are treated as resting fingers.
    public var maxTapDuration: TimeInterval = 0.220
    /// Maximum finger centroid travel on the Magic Mouse surface (in millimeters) allowed during a tap.
    public var maxTapTravelMM: Float = 2.2
    /// Maximum liftoff speed (mm/s) when combined with noticeable movement, rejecting fast flick starts.
    public var maxFlickLiftoffSpeedMMPerSec: Float = 45.0
    /// Travel threshold (mm) above which `maxFlickLiftoffSpeedMMPerSec` rejects a fast flick.
    public var flickMinTravelMM: Float = 1.1
    /// Maximum screen cursor movement (pixels/points) allowed while finger is touching.
    public var maxCursorTravelPx: CGFloat = 8.0
    /// Left/right side grip rail exclusion margin in normalized X (`[0, edgeExclusionX]` and `[1 - edgeExclusionX, 1]`).
    public var edgeExclusionX: Float = 0.06
    /// Defaults to the left margin for callers that configure symmetric rails.
    public var rightEdgeExclusionX: Float?
    /// Rear palm/heel exclusion margin in normalized Y (`[0, rearPalmExclusionY]`).
    public var rearPalmExclusionY: Float = 0.20
    /// Maximum major-axis ellipse size (mm); contacts larger than this are rejected as palm/flat-hand touches.
    public var maxFingerMajorAxisMM: Float = 25.0
    /// Minimum peak `zTotal` capacitance sanity floor.
    public var minPeakZTotal: Float = 0.05
    /// Minimum duration (seconds) a single existing finger must have been resting quietly before another finger can tap alongside it.
    public var minPreRestingDuration: TimeInterval = 0.220
    /// Maximum drift (mm) allowed on a pre-resting anchor finger while the tapping finger executes its tap.
    public var maxAnchorDriftMM: Float = 1.2
    /// Cooldown (seconds) after any active `scrollWheel` event during which touches will not click.
    public var scrollCooldownSeconds: TimeInterval = 0.110
    /// Cooldown (seconds) after a physical mouse click during which touches will not synthesize clicks.
    public var physicalClickCooldownSeconds: TimeInterval = 0.080
    /// Cooldown (seconds) after a multi-finger gesture (e.g. 2-finger Mission Control double-tap or Space swipe).
    public var multiFingerCooldownSeconds: TimeInterval = 0.240
    /// Normalized X threshold above which a tap triggers Right Click when `SecondaryClickMode == .rightSide`.
    public var rightSecondaryThresholdX: Float = 0.53
    /// Normalized X threshold below which a tap triggers Right Click when `SecondaryClickMode == .leftSide`.
    public var leftSecondaryThresholdX: Float = 0.47
    /// Maximum cursor drift (pixels/points) between consecutive taps to increment double/triple-click `clickCount`.
    public var multiClickRadiusPx: CGFloat = 6.0

    public init() {}

    // Shared by recognition, the settings overlay, and the historical preview.
    package func sideMargins(at y: Float) -> (left: Float, right: Float) {
        let front = min(1, max(0, (y - 0.60) / 0.20))
        let taper = 1 - 0.5 * front
        return (edgeExclusionX * taper, (rightEdgeExclusionX ?? edgeExclusionX) * taper)
    }

    package func excludes(_ point: MTPoint) -> Bool {
        let margins = sideMargins(at: point.y)
        return point.x < margins.left || point.x > 1 - margins.right || point.y < rearPalmExclusionY
    }
}

/// Pure, deterministic state machine that converts Magic Mouse multitouch frames into intentional tap-clicks
/// while preventing accidental clicks during scrolling, swiping, resting, gripping, moving the mouse, or physical clicking.
public final class TapRecognizer {
    private struct TrackedContact {
        let fingerID: Int32
        let startTimestamp: TimeInterval
        let initialConfig: TapRecognizerConfig
        var lastTimestamp: TimeInterval
        let startPosition: MTPoint
        var lastPosition: MTPoint
        var lastVelocity: MTPoint
        let startCursorPosition: CGPoint
        var maxTravelMM: Float
        var maxCursorDeltaPx: CGFloat
        var peakZTotal: Float
        let isGripOrPalm: Bool
        let appName: String
        var rejection: String?
        var anchorFingerID: Int32?
        var anchorStartPosition: MTPoint?
        // Continuous stationary time at the original contact point, even if the
        // finger later moves or a scroll/button event invalidates the contact.
        var steadyStartDuration: TimeInterval = 0
        var pathMM: Float = 0
        var peakSpeed: Float
        var anchorAge: TimeInterval?
        var anchorDriftMM: Float = 0
        var frames = 1
        var maxFrameGap: TimeInterval = 0
        var peakMajorAxis: Float
        var peakContacts: Int
        var sawPhysical: Bool
        var sawMomentum: Bool
        var liftConflict = false
        var appChanged = false
    }

    public struct ContactReport: Sendable {
        public let appName: String
        public let duration: TimeInterval
        public let position: MTPoint
        public let travelMM: Float
        public let cursorTravel: CGFloat
        public let peakZ: Float
        public let anchored: Bool
        public let result: String
        package let anchorPosition: MTPoint?
        package let isClick: Bool
        package let steadyStartDuration: TimeInterval
        package let frames: Int
        package let maxFrameGap: TimeInterval
        package let peakMajorAxis: Float
        package let peakContacts: Int
        package let liftoffSpeed: Float
        package let endPosition: MTPoint
        package let config: TapRecognizerConfig
        package let pathMM: Float
        package let peakSpeed: Float
        package let anchorAge: TimeInterval?
        package let anchorDriftMM: Float
        package let fixedBlocks: [String]
        package let sinceScroll: TimeInterval
        package let sincePhysical: TimeInterval
        package let sinceGesture: TimeInterval
    }

    public var onContactEnded: ((ContactReport) -> Void)?
    public var config: TapRecognizerConfig
    public var dimensions: SensorDimensions

    private var trackedContacts: [Int32: TrackedContact] = [:]
    private var lastMultiFingerTimestamp: TimeInterval = -1000

    // Consecutive multi-click state (`kCGMouseEventClickState`: 1, 2, 3, ...)
    private var lastTapApp: String?
    private var lastTapButton: ClickButton?
    private var lastTapTimestamp: TimeInterval = -1000
    private var lastTapCursorPosition: CGPoint = .zero
    private var lastTapClickCount: Int = 0
    private var lastObservedPhysicalClickTimestamp: TimeInterval = -1000
    private var lastObservedScrollTimestamp: TimeInterval = -1000

    public init(
        config: TapRecognizerConfig = TapRecognizerConfig(),
        dimensions: SensorDimensions = .defaultMagicMouse
    ) {
        self.config = config
        self.dimensions = dimensions
    }

    package func apply(_ newConfig: TapRecognizerConfig) {
        config = newConfig
        // Keep held fingers tracked so a settings change cannot manufacture a new tap.
        for id in trackedContacts.keys {
            trackedContacts[id]?.rejection = "settingsChanged"
        }
        resetMultiClickChain()
    }

    public func reset() {
        trackedContacts.removeAll()
        lastMultiFingerTimestamp = -1000
        resetMultiClickChain()
    }

    private func resetMultiClickChain() {
        lastTapButton = nil
        lastTapTimestamp = -1000
        lastTapClickCount = 0
    }

    /// Processes a single multitouch frame at monotonic `timestamp` and returns a `TapClickAction` if a valid tap completed.
    @discardableResult
    public func processFrame(
        touches: [TouchSample],
        timestamp: TimeInterval,
        secondaryClickMode: SecondaryClickMode,
        snapshot: SystemActivitySnapshot,
        appName: String = ""
    ) -> TapClickAction? {
        // Reset consecutive clickCount chain if an intervening physical click or scroll happened after our last tap
        if snapshot.lastPhysicalClickTimestamp > lastObservedPhysicalClickTimestamp {
            lastObservedPhysicalClickTimestamp = snapshot.lastPhysicalClickTimestamp
            if snapshot.lastPhysicalClickTimestamp > lastTapTimestamp {
                resetMultiClickChain()
            }
        }
        if snapshot.lastActiveScrollTimestamp > lastObservedScrollTimestamp {
            lastObservedScrollTimestamp = snapshot.lastActiveScrollTimestamp
            if snapshot.lastActiveScrollTimestamp > lastTapTimestamp {
                resetMultiClickChain()
            }
        }

        // A quiet hand can survive a long pause in sensor reports. A continuing
        // contact after the pause must not become a fresh tap when it lifts.
        let resumed = trackedContacts.values.first.map { timestamp - $0.lastTimestamp > 0.75 } ?? false
        if resumed {
            for contact in trackedContacts.values {
                report(contact, at: contact.lastTimestamp, snapshot: snapshot, result: "frameGap")
            }
            reset()
        }

        // 1. Collect active physical contacts (`makeTouch` or `touching`)
        var activeByID: [Int32: TouchSample] = [:]
        activeByID.reserveCapacity(touches.count)
        for sample in touches where sample.state.isActiveContact {
            guard sample.position.x.isFinite, sample.position.y.isFinite,
                  sample.velocity.x.isFinite, sample.velocity.y.isFinite,
                  sample.majorAxis.isFinite, sample.zTotal.isFinite else {
                // Dropping only the bad sample would falsely signal a lift.
                for contact in trackedContacts.values {
                    report(contact, at: timestamp, snapshot: snapshot, result: "invalidFrame")
                }
                reset()
                return nil
            }
            activeByID[sample.fingerID] = sample
        }

        // 2. Remove every lifted contact before checking any tap. A resting finger
        // must still be present in this frame, regardless of dictionary iteration order.
        let liftedIDs = trackedContacts.keys.filter { activeByID[$0] == nil }
        let lifted = liftedIDs.compactMap { trackedContacts.removeValue(forKey: $0) }
        let liftedCount = lifted.filter { !$0.isGripOrPalm }.count

        // 3. Update already-tracked active contacts
        for (id, sample) in activeByID {
            guard var tracked = trackedContacts[id] else { continue }
            if tracked.rejection == nil && (timestamp < tracked.lastTimestamp || timestamp - tracked.lastTimestamp > 0.15) {
                tracked.rejection = "frameGap"
            }
            tracked.frames += 1
            tracked.maxFrameGap = max(tracked.maxFrameGap, timestamp - tracked.lastTimestamp)
            tracked.peakMajorAxis = max(tracked.peakMajorAxis, sample.majorAxis)
            tracked.peakContacts = max(tracked.peakContacts, activeByID.count)
            tracked.sawPhysical = tracked.sawPhysical || snapshot.isPhysicalButtonPressed
            tracked.sawMomentum = tracked.sawMomentum || snapshot.isMomentumScrollActive
            tracked.lastTimestamp = timestamp
            tracked.pathMM += dimensions.distanceMM(from: tracked.lastPosition, to: sample.position)
            tracked.peakSpeed = max(tracked.peakSpeed, dimensions.speedMMPerSecond(sample.velocity))
            tracked.lastPosition = sample.position
            tracked.lastVelocity = sample.velocity
            tracked.peakZTotal = max(tracked.peakZTotal, sample.zTotal)

            let travelMM = dimensions.distanceMM(from: tracked.startPosition, to: sample.position)
            tracked.maxTravelMM = max(tracked.maxTravelMM, travelMM)
            if tracked.maxTravelMM <= 2, tracked.maxFrameGap <= 0.15,
               !tracked.sawPhysical, !tracked.sawMomentum,
               snapshot.lastPhysicalClickTimestamp < tracked.startTimestamp,
               snapshot.lastActiveScrollTimestamp < tracked.startTimestamp {
                tracked.steadyStartDuration = timestamp - tracked.startTimestamp
            }

            let cursorDelta = hypot(
                snapshot.cursorPosition.x - tracked.startCursorPosition.x,
                snapshot.cursorPosition.y - tracked.startCursorPosition.y
            )
            tracked.maxCursorDeltaPx = max(tracked.maxCursorDeltaPx, cursorDelta)

            if tracked.rejection == nil {
                if sample.majorAxis > config.maxFingerMajorAxisMM {
                    tracked.rejection = "palm"
                } else if timestamp - tracked.startTimestamp > config.maxTapDuration {
                    tracked.rejection = "rest"
                } else if snapshot.isPhysicalButtonPressed {
                    tracked.rejection = "physicalButton"
                } else if snapshot.isMomentumScrollActive {
                    tracked.rejection = "momentum"
                }
            }

            trackedContacts[id] = tracked
        }

        // 4. Register newly-arrived active contacts
        let newSamples = activeByID.values.filter { trackedContacts[$0.fingerID] == nil }
        let newNonGripSamples = newSamples.filter { !isStartingInGripOrPalmZone($0) }
        if !newSamples.isEmpty {
            let existingNonGripIDs = trackedContacts.values
                .filter { !$0.isGripOrPalm }
                .map(\.fingerID)

            // If 2+ new non-grip fingers touch down in the very same frame -> multi-finger gesture!
            let simultaneousMultiTouch = newNonGripSamples.count >= 2
            if simultaneousMultiTouch {
                lastMultiFingerTimestamp = timestamp
                for id in existingNonGripIDs {
                    trackedContacts[id]?.rejection = "multiFinger"
                }
            }

            for sample in newSamples {
                let gripOrPalm = isStartingInGripOrPalmZone(sample)
                var rejection: String? = gripOrPalm ? "gripOrPalm" : nil
                var anchorID: Int32?
                var anchorPos: MTPoint?

                if !gripOrPalm {
                    if simultaneousMultiTouch {
                        rejection = "multiFinger"
                    } else if resumed && sample.state != .makeTouch {
                        rejection = "frameGap"
                    } else if snapshot.isMomentumScrollActive {
                        rejection = "momentum"
                    } else if snapshot.isPhysicalButtonPressed {
                        rejection = "physicalButton"
                    } else if lifted.contains(where: {
                        !$0.isGripOrPalm && dimensions.distanceMM(from: $0.lastPosition, to: sample.position) <= config.maxTapTravelMM
                    }) {
                        // Same spot, different contact ID, no intervening lift frame.
                        rejection = "contactSwap"
                    }

                    if !simultaneousMultiTouch, existingNonGripIDs.count == 1,
                       let existingID = existingNonGripIDs.first,
                       var existing = trackedContacts[existingID] {
                        let existingAge = timestamp - existing.startTimestamp
                        if existingAge >= config.minPreRestingDuration && existingAge > config.maxTapDuration {
                            // Allow 1 settled stationary resting finger while this new finger taps
                            anchorID = existingID
                            anchorPos = existing.lastPosition
                        } else {
                            // Two fingers touched down close in time -> 2-finger gesture (Mission Control / Space swipe)
                            rejection = "multiFinger"
                            existing.rejection = "multiFinger"
                            trackedContacts[existingID] = existing
                            lastMultiFingerTimestamp = timestamp
                        }
                    } else if existingNonGripIDs.count >= 2 {
                        // 3+ non-grip fingers on the mouse -> hand resting / grabbing
                        rejection = "multiFinger"
                        for id in existingNonGripIDs {
                            trackedContacts[id]?.rejection = "multiFinger"
                        }
                        lastMultiFingerTimestamp = timestamp
                    }
                }

                trackedContacts[sample.fingerID] = TrackedContact(
                    fingerID: sample.fingerID,
                    startTimestamp: timestamp,
                    initialConfig: config,
                    lastTimestamp: timestamp,
                    startPosition: sample.position,
                    lastPosition: sample.position,
                    lastVelocity: sample.velocity,
                    startCursorPosition: snapshot.cursorPosition,
                    maxTravelMM: 0,
                    maxCursorDeltaPx: 0,
                    peakZTotal: sample.zTotal,
                    isGripOrPalm: gripOrPalm,
                    appName: appName,
                    rejection: rejection,
                    anchorFingerID: anchorID,
                    anchorStartPosition: anchorPos,
                    peakSpeed: dimensions.speedMMPerSecond(sample.velocity),
                    anchorAge: anchorID.flatMap { trackedContacts[$0].map { timestamp - $0.startTimestamp } },
                    peakMajorAxis: sample.majorAxis,
                    peakContacts: activeByID.count,
                    sawPhysical: snapshot.isPhysicalButtonPressed,
                    sawMomentum: snapshot.isMomentumScrollActive
                )
            }
        }

        // 5. Use the current anchor position both during a tap and at release.
        for (id, contact) in trackedContacts where contact.anchorFingerID != nil {
            if let drift = anchorDrift(contact), drift > contact.anchorDriftMM {
                trackedContacts[id]?.anchorDriftMM = drift
            }
            if contact.rejection == nil, let reason = anchorRejection(contact) {
                trackedContacts[id]?.rejection = reason
            }
        }

        // 6. A hand lift or finger replacement is not a completed tap.
        var candidate: TrackedContact?
        for var contact in lifted {
            contact.anchorDriftMM = max(contact.anchorDriftMM, anchorDrift(contact) ?? 0)
            contact.liftConflict = liftedCount > 1 || !newNonGripSamples.isEmpty
            contact.appChanged = contact.appName != appName
            contact.maxCursorDeltaPx = max(contact.maxCursorDeltaPx, hypot(
                snapshot.cursorPosition.x - contact.startCursorPosition.x,
                snapshot.cursorPosition.y - contact.startCursorPosition.y
            ))
            if let reason = contact.rejection {
                report(contact, at: timestamp, snapshot: snapshot, result: reason)
            } else if contact.liftConflict {
                report(contact, at: timestamp, snapshot: snapshot, result: liftedCount > 1 ? "jointLift" : "contactSwap")
            } else if let reason = rejectionReason(contact, at: timestamp, snapshot: snapshot, appName: appName) {
                report(contact, at: timestamp, snapshot: snapshot, result: reason)
            } else {
                candidate = contact
            }
        }
        guard let tap = candidate else { return nil }

        let tapX = (tap.startPosition.x + tap.lastPosition.x) * 0.5
        let tapY = (tap.startPosition.y + tap.lastPosition.y) * 0.5
        let button = resolveButton(normalizedX: tapX, mode: secondaryClickMode)
        if lastTapApp != appName { resetMultiClickChain() }
        lastTapApp = appName
        let clickCount = nextClickCount(
            for: button,
            timestamp: timestamp,
            cursorPosition: snapshot.cursorPosition,
            doubleClickInterval: snapshot.doubleClickInterval
        )

        report(tap, at: timestamp, snapshot: snapshot, isClick: true, result: "\(button.rawValue)Click#\(clickCount)")
        return TapClickAction(
            button: button,
            clickCount: clickCount,
            normalizedX: tapX,
            normalizedY: tapY
        )
    }

    // MARK: - Helpers

    private func isStartingInGripOrPalmZone(_ sample: TouchSample) -> Bool {
        config.excludes(sample.position) || sample.majorAxis > config.maxFingerMajorAxisMM
    }

    private func report(_ contact: TrackedContact, at timestamp: TimeInterval, snapshot: SystemActivitySnapshot,
                        isClick: Bool = false, result: String) {
        guard let onContactEnded else { return }
        let gap = max(contact.maxFrameGap, timestamp - contact.lastTimestamp)
        let speed = dimensions.speedMMPerSecond(contact.lastVelocity)
        // A tunable rejection can mask a second, non-adjustable safety check.
        let config = contact.initialConfig
        var blocks: [String] = []
        if contact.liftConflict { blocks.append("liftConflict") }
        if gap > 0.15 || result == "frameGap" { blocks.append("frameGap") }
        if contact.peakMajorAxis > config.maxFingerMajorAxisMM { blocks.append("palm") }
        if contact.sawPhysical || snapshot.isPhysicalButtonPressed ||
            snapshot.lastPhysicalClickTimestamp >= contact.startTimestamp { blocks.append("physicalButton") }
        if contact.sawMomentum || snapshot.isMomentumScrollActive { blocks.append("momentum") }
        if snapshot.lastActiveScrollTimestamp >= contact.startTimestamp { blocks.append("scroll") }
        if lastMultiFingerTimestamp >= contact.startTimestamp { blocks.append("multiFinger") }
        if contact.appChanged { blocks.append("appChanged") }
        if contact.peakZTotal < config.minPeakZTotal { blocks.append("weakContact") }
        if contact.maxTravelMM >= config.flickMinTravelMM && speed > config.maxFlickLiftoffSpeedMMPerSec {
            blocks.append("flick")
        }
        if contact.anchorDriftMM > config.maxAnchorDriftMM { blocks.append("anchorDrift") }
        if contact.anchorFingerID != nil && anchorDrift(contact) == nil { blocks.append("anchorLift") }
        if ["invalidFrame", "settingsChanged", "contactSwap", "jointLift"].contains(result) {
            blocks.append(result)
        }
        onContactEnded(ContactReport(
            appName: contact.appName, duration: timestamp - contact.startTimestamp,
            position: contact.startPosition, travelMM: contact.maxTravelMM,
            cursorTravel: contact.maxCursorDeltaPx, peakZ: contact.peakZTotal,
            anchored: contact.anchorFingerID != nil, result: result,
            anchorPosition: contact.anchorStartPosition, isClick: isClick,
            steadyStartDuration: contact.steadyStartDuration, frames: contact.frames, maxFrameGap: gap,
            peakMajorAxis: contact.peakMajorAxis, peakContacts: contact.peakContacts,
            liftoffSpeed: speed, endPosition: contact.lastPosition,
            config: config, pathMM: contact.pathMM, peakSpeed: contact.peakSpeed,
            anchorAge: contact.anchorAge, anchorDriftMM: contact.anchorDriftMM, fixedBlocks: blocks,
            sinceScroll: contact.startTimestamp - snapshot.lastActiveScrollTimestamp,
            sincePhysical: contact.startTimestamp - snapshot.lastPhysicalClickTimestamp,
            sinceGesture: contact.startTimestamp - lastMultiFingerTimestamp
        ))
    }

    private func anchorDrift(_ contact: TrackedContact) -> Float? {
        guard let id = contact.anchorFingerID, let start = contact.anchorStartPosition,
              let anchor = trackedContacts[id] else { return nil }
        return dimensions.distanceMM(from: start, to: anchor.lastPosition)
    }

    private func anchorRejection(_ contact: TrackedContact) -> String? {
        guard contact.anchorFingerID != nil else { return nil }
        guard let drift = anchorDrift(contact) else { return "anchorLift" }
        return drift > config.maxAnchorDriftMM ? "anchorDrift" : nil
    }

    private func rejectionReason(
        _ contact: TrackedContact, at timestamp: TimeInterval, snapshot: SystemActivitySnapshot, appName: String
    ) -> String? {
        let duration = timestamp - contact.startTimestamp
        if timestamp - contact.lastTimestamp > 0.15 { return "frameGap" }
        if duration < config.minTapDuration { return "tooShort" }
        if duration > config.maxTapDuration { return "rest" }
        if snapshot.isPhysicalButtonPressed ||
            snapshot.lastPhysicalClickTimestamp >= contact.startTimestamp - config.physicalClickCooldownSeconds {
            return "physicalButton"
        }
        if snapshot.isMomentumScrollActive { return "momentum" }
        if snapshot.lastActiveScrollTimestamp >= contact.startTimestamp - config.scrollCooldownSeconds {
            return "scroll"
        }
        if lastMultiFingerTimestamp >= contact.startTimestamp - config.multiFingerCooldownSeconds {
            return "gestureCooldown"
        }
        if contact.appName != appName { return "appChanged" }
        if contact.peakZTotal < config.minPeakZTotal { return "weakContact" }
        if contact.maxTravelMM > config.maxTapTravelMM { return "fingerTravel" }
        if contact.maxTravelMM >= config.flickMinTravelMM &&
            dimensions.speedMMPerSecond(contact.lastVelocity) > config.maxFlickLiftoffSpeedMMPerSec {
            return "flick"
        }
        if contact.maxCursorDeltaPx > config.maxCursorTravelPx { return "cursorTravel" }
        return anchorRejection(contact)
    }

    private func resolveButton(normalizedX: Float, mode: SecondaryClickMode) -> ClickButton {
        switch mode {
        case .off:
            return .left
        case .rightSide:
            return normalizedX > config.rightSecondaryThresholdX ? .right : .left
        case .leftSide:
            return normalizedX < config.leftSecondaryThresholdX ? .right : .left
        }
    }

    private func nextClickCount(
        for button: ClickButton,
        timestamp: TimeInterval,
        cursorPosition: CGPoint,
        doubleClickInterval: TimeInterval
    ) -> Int {
        let cursorDist = hypot(
            cursorPosition.x - lastTapCursorPosition.x,
            cursorPosition.y - lastTapCursorPosition.y
        )
        let count: Int
        if lastTapButton == button,
           (timestamp - lastTapTimestamp) <= doubleClickInterval,
           cursorDist <= config.multiClickRadiusPx {
            count = lastTapClickCount + 1
        } else {
            count = 1
        }

        lastTapButton = button
        lastTapTimestamp = timestamp
        lastTapCursorPosition = cursorPosition
        lastTapClickCount = count
        return count
    }
}
