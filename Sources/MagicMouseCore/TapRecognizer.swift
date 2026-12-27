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
    /// Rear palm/heel exclusion margin in normalized Y (`[0, rearPalmExclusionY]`).
    public var rearPalmExclusionY: Float = 0.20
    /// Maximum major-axis ellipse size (mm); contacts larger than this are rejected as palm/flat-hand touches.
    public var maxFingerMajorAxisMM: Float = 25.0
    /// Minimum peak `zTotal` capacitance sanity floor.
    public var minPeakZTotal: Float = 0.05
    /// Minimum duration (seconds) a single existing finger must have been resting quietly before another finger can tap alongside it.
    public var minPreRestingDuration: TimeInterval = 0.280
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
}

/// Pure, deterministic state machine that converts Magic Mouse multitouch frames into intentional tap-clicks
/// while preventing accidental clicks during scrolling, swiping, resting, gripping, moving the mouse, or physical clicking.
public final class TapRecognizer {
    private struct TrackedContact {
        let fingerID: Int32
        let startTimestamp: TimeInterval
        var lastTimestamp: TimeInterval
        let startPosition: MTPoint
        var lastPosition: MTPoint
        var lastVelocity: MTPoint
        let startCursorPosition: CGPoint
        var maxTravelMM: Float
        var maxCursorDeltaPx: CGFloat
        var peakZTotal: Float
        let isGripOrPalm: Bool
        var disqualified: Bool
        var anchorFingerID: Int32?
        var anchorStartPosition: MTPoint?
    }

    public var config: TapRecognizerConfig
    public var dimensions: SensorDimensions

    private var trackedContacts: [Int32: TrackedContact] = [:]
    private var lastMultiFingerTimestamp: TimeInterval = -1000

    // Consecutive multi-click state (`kCGMouseEventClickState`: 1, 2, 3, ...)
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
        snapshot: SystemActivitySnapshot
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

        // If time jumped drastically (e.g. device sleep/idle gap > 1s without empty frame), discard stale contacts safely
        if let newestExisting = trackedContacts.values.map(\.lastTimestamp).max(),
           (timestamp - newestExisting) > 0.75 {
            trackedContacts.removeAll()
        }

        // 1. Collect active physical contacts (`makeTouch` or `touching`)
        var activeByID: [Int32: TouchSample] = [:]
        activeByID.reserveCapacity(touches.count)
        for sample in touches where sample.state.isActiveContact {
            activeByID[sample.fingerID] = sample
        }

        // 2. Identify contacts that lifted off in this frame (present in `trackedContacts`, absent from `activeByID`)
        let liftedIDs = trackedContacts.keys.filter { activeByID[$0] == nil }
        var completedTapCandidate: TrackedContact?

        for id in liftedIDs {
            guard let ended = trackedContacts.removeValue(forKey: id) else { continue }
            if isEligibleCompletedTap(ended, liftoffTimestamp: timestamp, snapshot: snapshot) {
                // If multiple contacts somehow lifted in the exact same frame, reject ambiguity
                if completedTapCandidate == nil {
                    completedTapCandidate = ended
                } else {
                    completedTapCandidate = nil
                    lastMultiFingerTimestamp = timestamp
                    break
                }
            }
        }

        // 3. Update already-tracked active contacts
        for (id, sample) in activeByID {
            guard var tracked = trackedContacts[id] else { continue }
            tracked.lastTimestamp = timestamp
            tracked.lastPosition = sample.position
            tracked.lastVelocity = sample.velocity
            tracked.peakZTotal = max(tracked.peakZTotal, sample.zTotal)

            let travelMM = dimensions.distanceMM(from: tracked.startPosition, to: sample.position)
            tracked.maxTravelMM = max(tracked.maxTravelMM, travelMM)

            let cursorDelta = hypot(
                snapshot.cursorPosition.x - tracked.startCursorPosition.x,
                snapshot.cursorPosition.y - tracked.startCursorPosition.y
            )
            tracked.maxCursorDeltaPx = max(tracked.maxCursorDeltaPx, cursorDelta)

            if !tracked.isGripOrPalm {
                if (timestamp - tracked.startTimestamp) > config.maxTapDuration
                    || tracked.maxTravelMM > config.maxTapTravelMM
                    || tracked.maxCursorDeltaPx > config.maxCursorTravelPx
                    || sample.majorAxis > config.maxFingerMajorAxisMM
                    || snapshot.isPhysicalButtonPressed
                    || snapshot.lastPhysicalClickTimestamp >= (tracked.startTimestamp - config.physicalClickCooldownSeconds)
                    || snapshot.lastActiveScrollTimestamp >= (tracked.startTimestamp - config.scrollCooldownSeconds) {
                    tracked.disqualified = true
                }
            }

            trackedContacts[id] = tracked
        }

        // 4. Register newly-arrived active contacts
        let newSamples = activeByID.values.filter { trackedContacts[$0.fingerID] == nil }
        if !newSamples.isEmpty {
            let newNonGripSamples = newSamples.filter { !isStartingInGripOrPalmZone($0) }
            let existingNonGripIDs = trackedContacts.values
                .filter { !$0.isGripOrPalm }
                .map(\.fingerID)

            // If 2+ new non-grip fingers touch down in the very same frame -> multi-finger gesture!
            let simultaneousMultiTouch = newNonGripSamples.count >= 2

            for sample in newSamples {
                let gripOrPalm = isStartingInGripOrPalmZone(sample)
                var disqualified = gripOrPalm || simultaneousMultiTouch
                var anchorID: Int32?
                var anchorPos: MTPoint?

                if !gripOrPalm {
                    // Environmental disqualifiers at touch-down:
                    // - Stopping an actively coasting momentum scroll
                    // - Recent active scroll wheel gesture
                    // - Physical button press / recent physical click
                    // - Multi-finger gesture cooldown (e.g. 2nd tap of Mission Control double-tap)
                    if snapshot.isMomentumScrollActive
                        || (timestamp - snapshot.lastActiveScrollTimestamp) < config.scrollCooldownSeconds
                        || snapshot.isPhysicalButtonPressed
                        || (timestamp - snapshot.lastPhysicalClickTimestamp) < config.physicalClickCooldownSeconds
                        || (timestamp - lastMultiFingerTimestamp) < config.multiFingerCooldownSeconds {
                        disqualified = true
                    }

                    if simultaneousMultiTouch {
                        lastMultiFingerTimestamp = timestamp
                    } else if existingNonGripIDs.count == 1,
                              let existingID = existingNonGripIDs.first,
                              var existing = trackedContacts[existingID] {
                        let existingAge = timestamp - existing.startTimestamp
                        if existingAge >= config.minPreRestingDuration {
                            // Allow 1 settled stationary resting finger while this new finger taps
                            anchorID = existingID
                            anchorPos = existing.lastPosition
                        } else {
                            // Two fingers touched down close in time -> 2-finger gesture (Mission Control / Space swipe)
                            disqualified = true
                            existing.disqualified = true
                            trackedContacts[existingID] = existing
                            lastMultiFingerTimestamp = timestamp
                            completedTapCandidate = nil
                        }
                    } else if existingNonGripIDs.count >= 2 {
                        // 3+ non-grip fingers on the mouse -> hand resting / grabbing
                        disqualified = true
                        for id in existingNonGripIDs {
                            trackedContacts[id]?.disqualified = true
                        }
                        lastMultiFingerTimestamp = timestamp
                        completedTapCandidate = nil
                    }
                }

                trackedContacts[sample.fingerID] = TrackedContact(
                    fingerID: sample.fingerID,
                    startTimestamp: timestamp,
                    lastTimestamp: timestamp,
                    startPosition: sample.position,
                    lastPosition: sample.position,
                    lastVelocity: sample.velocity,
                    startCursorPosition: snapshot.cursorPosition,
                    maxTravelMM: 0,
                    maxCursorDeltaPx: 0,
                    peakZTotal: sample.zTotal,
                    isGripOrPalm: gripOrPalm,
                    disqualified: disqualified,
                    anchorFingerID: anchorID,
                    anchorStartPosition: anchorPos
                )
            }
        }

        // 5. Cross-check anchor finger stillness for any active anchored tap candidate
        for (id, var tracked) in trackedContacts where !tracked.disqualified {
            if let anchorID = tracked.anchorFingerID,
               let anchorStart = tracked.anchorStartPosition {
                if let anchorNow = trackedContacts[anchorID] {
                    let drift = dimensions.distanceMM(from: anchorStart, to: anchorNow.lastPosition)
                    if drift > config.maxAnchorDriftMM {
                        tracked.disqualified = true
                        trackedContacts[id] = tracked
                    }
                } else {
                    // If the resting anchor finger ALSO lifted while the new finger was down, both fingers lifted -> multi-finger release!
                    tracked.disqualified = true
                    trackedContacts[id] = tracked
                    completedTapCandidate = nil
                }
            }
        }

        // 6. Emit click if a valid tap lifted cleanly in this frame
        guard let tap = completedTapCandidate else {
            return nil
        }

        let tapX = (tap.startPosition.x + tap.lastPosition.x) * 0.5
        let tapY = (tap.startPosition.y + tap.lastPosition.y) * 0.5
        let button = resolveButton(normalizedX: tapX, mode: secondaryClickMode)
        let clickCount = nextClickCount(
            for: button,
            timestamp: timestamp,
            cursorPosition: snapshot.cursorPosition,
            doubleClickInterval: snapshot.doubleClickInterval
        )

        return TapClickAction(
            button: button,
            clickCount: clickCount,
            normalizedX: tapX,
            normalizedY: tapY
        )
    }

    // MARK: - Helpers

    private func isStartingInGripOrPalmZone(_ sample: TouchSample) -> Bool {
        let x = sample.position.x
        let y = sample.position.y
        if x < config.edgeExclusionX || x > (1.0 - config.edgeExclusionX) {
            return true
        }
        if y < config.rearPalmExclusionY {
            return true
        }
        if sample.majorAxis > config.maxFingerMajorAxisMM {
            return true
        }
        return false
    }

    private func isEligibleCompletedTap(
        _ contact: TrackedContact,
        liftoffTimestamp: TimeInterval,
        snapshot: SystemActivitySnapshot
    ) -> Bool {
        guard !contact.isGripOrPalm, !contact.disqualified else {
            return false
        }

        // Reject if frames stalled abnormally before liftoff
        guard (liftoffTimestamp - contact.lastTimestamp) <= 0.15 else {
            return false
        }

        let duration = liftoffTimestamp - contact.startTimestamp
        guard duration >= config.minTapDuration, duration <= config.maxTapDuration else {
            return false
        }

        guard contact.peakZTotal >= config.minPeakZTotal else {
            return false
        }

        guard contact.maxTravelMM <= config.maxTapTravelMM else {
            return false
        }

        let liftoffSpeed = dimensions.speedMMPerSecond(contact.lastVelocity)
        if contact.maxTravelMM >= config.flickMinTravelMM && liftoffSpeed > config.maxFlickLiftoffSpeedMMPerSec {
            return false
        }

        let finalCursorDelta = max(
            contact.maxCursorDeltaPx,
            hypot(
                snapshot.cursorPosition.x - contact.startCursorPosition.x,
                snapshot.cursorPosition.y - contact.startCursorPosition.y
            )
        )
        guard finalCursorDelta <= config.maxCursorTravelPx else {
            return false
        }

        if snapshot.isPhysicalButtonPressed
            || snapshot.lastPhysicalClickTimestamp >= (contact.startTimestamp - config.physicalClickCooldownSeconds) {
            return false
        }

        if snapshot.lastActiveScrollTimestamp >= (contact.startTimestamp - config.scrollCooldownSeconds) {
            return false
        }

        if lastMultiFingerTimestamp >= (contact.startTimestamp - config.multiFingerCooldownSeconds) {
            return false
        }

        // If anchored to a pre-resting finger, verify that anchor finger is STILL resting and hasn't drifted
        if let anchorID = contact.anchorFingerID,
           let anchorStart = contact.anchorStartPosition {
            guard let anchorNow = trackedContacts[anchorID] else {
                return false
            }
            let drift = dimensions.distanceMM(from: anchorStart, to: anchorNow.lastPosition)
            guard drift <= config.maxAnchorDriftMM else {
                return false
            }
        }

        return true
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
