import CoreGraphics
import Foundation
import Testing
@testable import MagicMouseCore

@Suite("MagicMouseCore TapRecognizer & ABI Tests")
struct TapRecognizerTests {

    // MARK: - 1. C ABI & Settings Parsing Verification

    @Test("MTTouch struct matches exact 96-byte 64-bit macOS MultitouchSupport ABI")
    func mtTouchStructMatches64BitMacOSABI() {
        #expect(MemoryLayout<MTTouch>.size == 96)
        #expect(MemoryLayout<MTTouch>.offset(of: \.timestamp) == 8)
        #expect(MemoryLayout<MTTouch>.offset(of: \.pathIndex) == 16)
        #expect(MemoryLayout<MTTouch>.offset(of: \.state) == 20)
        #expect(MemoryLayout<MTTouch>.offset(of: \.fingerID) == 24)
        #expect(MemoryLayout<MTTouch>.offset(of: \.normalizedVector) == 32)
        #expect(MemoryLayout<MTTouch>.offset(of: \.zTotal) == 48)
        #expect(MemoryLayout<MTTouch>.offset(of: \.angle) == 56)
        #expect(MemoryLayout<MTTouch>.offset(of: \.majorAxis) == 60)
        #expect(MemoryLayout<MTTouch>.offset(of: \.minorAxis) == 64)
        #expect(MemoryLayout<MTTouch>.offset(of: \.zDensity) == 92)
    }

    @Test("Secondary click mode parses both CFPreferences strings and IOHIDButtonModes numbers")
    func secondaryClickModeParsing() {
        #expect(SystemMouseSettings.parseButtonModeValue("OneButton") == .off)
        #expect(SystemMouseSettings.parseButtonModeValue("TwoButton") == .rightSide)
        #expect(SystemMouseSettings.parseButtonModeValue("TwoButtonSwapped") == .leftSide)

        #expect(SystemMouseSettings.parseButtonModeValue(0 as NSNumber) == .off)
        #expect(SystemMouseSettings.parseButtonModeValue(1 as NSNumber) == .leftSide)
        #expect(SystemMouseSettings.parseButtonModeValue(2 as NSNumber) == .rightSide)
        #expect(SystemMouseSettings.parseButtonModeValue("Unknown") == nil)
    }

    // MARK: - 2. Secondary Click Left/Right Zone Resolution

    @Test("Left and right taps emit Left/Right click when Secondary Click is Right Side")
    func leftAndRightTapWithRightSideSecondaryClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot(cursorPosition: CGPoint(x: 400, y: 300))

        let leftAction = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 1,
            x: 0.30,
            y: 0.65,
            startTime: 10.0,
            duration: 0.08,
            mode: .rightSide,
            snapshot: snap
        )
        #expect(leftAction?.button == .left)
        #expect(leftAction?.clickCount == 1)

        let rightAction = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 2,
            x: 0.72,
            y: 0.65,
            startTime: 11.0,
            duration: 0.08,
            mode: .rightSide,
            snapshot: snap
        )
        #expect(rightAction?.button == .right)
        #expect(rightAction?.clickCount == 1)
    }

    @Test("Right-side tap still emits Left click when Secondary Click is Off")
    func secondaryClickOffAlwaysEmitsLeftClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        let rightZoneAction = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 1,
            x: 0.80,
            y: 0.65,
            startTime: 5.0,
            duration: 0.07,
            mode: .off,
            snapshot: snap
        )
        #expect(rightZoneAction?.button == .left)
    }

    @Test("Swapped Secondary Click (Left Side) emits Right click on left tap and Left click on right tap")
    func swappedLeftSideSecondaryClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        let leftZoneAction = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 1,
            x: 0.25,
            y: 0.65,
            startTime: 1.0,
            duration: 0.07,
            mode: .leftSide,
            snapshot: snap
        )
        #expect(leftZoneAction?.button == .right)

        let rightZoneAction = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 2,
            x: 0.75,
            y: 0.65,
            startTime: 2.0,
            duration: 0.07,
            mode: .leftSide,
            snapshot: snap
        )
        #expect(rightZoneAction?.button == .left)
    }

    // MARK: - 3. Double & Triple Tap Multi-Click State

    @Test("Consecutive taps within doubleClickInterval increment clickCount to 2 and 3")
    func doubleAndTripleTapIncrementsClickCount() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot(cursorPosition: CGPoint(x: 200, y: 200), doubleClickInterval: 0.5)

        let tap1 = simulateSingleFingerTap(
            recognizer: recognizer, fingerID: 1, x: 0.35, y: 0.65,
            startTime: 20.00, duration: 0.06, mode: .rightSide, snapshot: snap
        )
        let tap2 = simulateSingleFingerTap(
            recognizer: recognizer, fingerID: 2, x: 0.35, y: 0.65,
            startTime: 20.20, duration: 0.06, mode: .rightSide, snapshot: snap
        )
        let tap3 = simulateSingleFingerTap(
            recognizer: recognizer, fingerID: 3, x: 0.35, y: 0.65,
            startTime: 20.40, duration: 0.06, mode: .rightSide, snapshot: snap
        )
        let tapAfterDelay = simulateSingleFingerTap(
            recognizer: recognizer, fingerID: 4, x: 0.35, y: 0.65,
            startTime: 21.20, duration: 0.06, mode: .rightSide, snapshot: snap
        )

        #expect(tap1?.clickCount == 1)
        #expect(tap2?.clickCount == 2)
        #expect(tap3?.clickCount == 3)
        #expect(tapAfterDelay?.clickCount == 1)
    }

    // MARK: - 4. Scroll, Swipe, and Momentum Scroll Stop Protection

    @Test("Middle surface vertical scrolling never triggers a click")
    func middleSurfaceVerticalScrollDoesNotTriggerClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        #expect(recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.50, y: 0.55))],
            timestamp: 30.00, secondaryClickMode: .rightSide, snapshot: snap
        ) == nil)
        #expect(recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.50, y: 0.61))],
            timestamp: 30.05, secondaryClickMode: .rightSide, snapshot: snap
        ) == nil)
        let liftoff = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .breakTouch, position: MTPoint(x: 0.50, y: 0.61))],
            timestamp: 30.09, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(liftoff == nil)
    }

    @Test("Touching Magic Mouse to stop coasting momentum scroll does not click")
    func tapToStopCoastingMomentumScrollDoesNotClick() {
        let recognizer = TapRecognizer()
        let coastingSnap = SystemActivitySnapshot(isMomentumScrollActive: true)

        let stopMomentumTap = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 1,
            x: 0.40,
            y: 0.65,
            startTime: 40.0,
            duration: 0.07,
            mode: .rightSide,
            snapshot: coastingSnap
        )
        #expect(stopMomentumTap == nil)

        let cleanSnap = SystemActivitySnapshot(isMomentumScrollActive: false)
        let nextTap = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 2,
            x: 0.40,
            y: 0.65,
            startTime: 40.35,
            duration: 0.07,
            mode: .rightSide,
            snapshot: cleanSnap
        )
        #expect(nextTap?.button == .left)
    }

    // MARK: - 5. Physical Click, Desk Mouse Motion & Resting Finger Protection

    @Test("Lifting a resting finger does not trigger a click")
    func restingFingerLiftDoesNotTriggerClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        let action = simulateSingleFingerTap(
            recognizer: recognizer,
            fingerID: 1,
            x: 0.35,
            y: 0.65,
            startTime: 50.0,
            duration: 0.45,
            mode: .rightSide,
            snapshot: snap
        )
        #expect(action == nil)
    }

    @Test("Physical mouse button press suppresses duplicate synthetic click")
    func physicalHardwareClickSuppressesDuplicateTapClick() {
        let recognizer = TapRecognizer()
        var snap = SystemActivitySnapshot(isPhysicalButtonPressed: false)

        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 60.00, secondaryClickMode: .rightSide, snapshot: snap
        )
        snap.isPhysicalButtonPressed = true
        snap.lastPhysicalClickTimestamp = 60.04
        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 60.04, secondaryClickMode: .rightSide, snapshot: snap
        )
        snap.isPhysicalButtonPressed = false
        let liftoff = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .breakTouch, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 60.10, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(liftoff == nil)
    }

    @Test("Moving the mouse across the desk during a touch cancels tap")
    func movingMouseAcrossDeskCancelsTap() {
        let recognizer = TapRecognizer()
        let startSnap = SystemActivitySnapshot(cursorPosition: CGPoint(x: 500, y: 500))
        let movedSnap = SystemActivitySnapshot(cursorPosition: CGPoint(x: 525, y: 505))

        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 70.00, secondaryClickMode: .rightSide, snapshot: startSnap
        )
        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 70.05, secondaryClickMode: .rightSide, snapshot: movedSnap
        )
        let liftoff = recognizer.processFrame(
            touches: [TouchSample(fingerID: 1, state: .breakTouch, position: MTPoint(x: 0.35, y: 0.65))],
            timestamp: 70.08, secondaryClickMode: .rightSide, snapshot: movedSnap
        )
        #expect(liftoff == nil)
    }

    // MARK: - 6. Multi-Finger Gestures (Mission Control / Spaces) vs Pre-Resting Finger + Tap

    @Test("Two-finger double-tap for Mission Control never emits stray clicks")
    func twoFingerDoubleTapForMissionControlDoesNotClick() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        _ = recognizer.processFrame(
            touches: [
                TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.32, y: 0.65)),
                TouchSample(fingerID: 2, state: .makeTouch, position: MTPoint(x: 0.68, y: 0.65))
            ],
            timestamp: 80.00, secondaryClickMode: .rightSide, snapshot: snap
        )
        _ = recognizer.processFrame(
            touches: [
                TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.32, y: 0.65)),
                TouchSample(fingerID: 2, state: .touching, position: MTPoint(x: 0.68, y: 0.65))
            ],
            timestamp: 80.04, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(recognizer.processFrame(
            touches: [],
            timestamp: 80.07, secondaryClickMode: .rightSide, snapshot: snap
        ) == nil)

        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: 3, state: .makeTouch, position: MTPoint(x: 0.32, y: 0.65))],
            timestamp: 80.18, secondaryClickMode: .rightSide, snapshot: snap
        )
        _ = recognizer.processFrame(
            touches: [
                TouchSample(fingerID: 3, state: .touching, position: MTPoint(x: 0.32, y: 0.65)),
                TouchSample(fingerID: 4, state: .makeTouch, position: MTPoint(x: 0.68, y: 0.65))
            ],
            timestamp: 80.195, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(recognizer.processFrame(
            touches: [TouchSample(fingerID: 4, state: .touching, position: MTPoint(x: 0.68, y: 0.65))],
            timestamp: 80.25, secondaryClickMode: .rightSide, snapshot: snap
        ) == nil)
        #expect(recognizer.processFrame(
            touches: [],
            timestamp: 80.26, secondaryClickMode: .rightSide, snapshot: snap
        ) == nil)
    }

    @Test("One motionless pre-resting finger allows opposite finger to tap-click")
    func settledRestingFingerAllowsOppositeSideSingleTap() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        let restingIndex = TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.28, y: 0.65))
        _ = recognizer.processFrame(touches: [restingIndex], timestamp: 90.00, secondaryClickMode: .rightSide, snapshot: snap)
        _ = recognizer.processFrame(touches: [restingIndex], timestamp: 90.20, secondaryClickMode: .rightSide, snapshot: snap)
        _ = recognizer.processFrame(touches: [restingIndex], timestamp: 90.40, secondaryClickMode: .rightSide, snapshot: snap)

        let middleDown = TouchSample(fingerID: 2, state: .makeTouch, position: MTPoint(x: 0.74, y: 0.65))
        let middleHold = TouchSample(fingerID: 2, state: .touching, position: MTPoint(x: 0.74, y: 0.65))
        _ = recognizer.processFrame(
            touches: [restingIndex, middleDown],
            timestamp: 90.42, secondaryClickMode: .rightSide, snapshot: snap
        )
        _ = recognizer.processFrame(
            touches: [restingIndex, middleHold],
            timestamp: 90.47, secondaryClickMode: .rightSide, snapshot: snap
        )
        let action = recognizer.processFrame(
            touches: [restingIndex],
            timestamp: 90.50, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(action?.button == .right)
    }

    // MARK: - 7. Grip Rail, Rear Palm & Hover Rejection

    @Test("Side grip rails, rear palm rest, and hovering fingers neither block nor trigger clicks")
    func edgeGripAndHoveringFingersDoNotBlockOrTriggerTap() {
        let recognizer = TapRecognizer()
        let snap = SystemActivitySnapshot()

        let thumbGrip = TouchSample(fingerID: 10, state: .touching, position: MTPoint(x: 0.02, y: 0.45))
        let pinkyGrip = TouchSample(fingerID: 11, state: .touching, position: MTPoint(x: 0.98, y: 0.45))
        let rearPalm = TouchSample(fingerID: 12, state: .touching, position: MTPoint(x: 0.50, y: 0.10))
        let hoveringMiddle = TouchSample(fingerID: 13, state: .hoverInRange, position: MTPoint(x: 0.72, y: 0.65))

        _ = recognizer.processFrame(
            touches: [
                thumbGrip, pinkyGrip, rearPalm, hoveringMiddle,
                TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.34, y: 0.68))
            ],
            timestamp: 100.00, secondaryClickMode: .rightSide, snapshot: snap
        )
        _ = recognizer.processFrame(
            touches: [
                thumbGrip, pinkyGrip, rearPalm, hoveringMiddle,
                TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.34, y: 0.68))
            ],
            timestamp: 100.05, secondaryClickMode: .rightSide, snapshot: snap
        )
        let tapResult = recognizer.processFrame(
            touches: [thumbGrip, pinkyGrip, rearPalm, hoveringMiddle],
            timestamp: 100.08, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(tapResult?.button == .left)

        let gripRelease = recognizer.processFrame(
            touches: [],
            timestamp: 100.12, secondaryClickMode: .rightSide, snapshot: snap
        )
        #expect(gripRelease == nil)
    }

    // MARK: - Helper

    private func simulateSingleFingerTap(
        recognizer: TapRecognizer,
        fingerID: Int32,
        x: Float,
        y: Float,
        startTime: TimeInterval,
        duration: TimeInterval,
        mode: SecondaryClickMode,
        snapshot: SystemActivitySnapshot
    ) -> TapClickAction? {
        let pos = MTPoint(x: x, y: y)
        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: fingerID, state: .makeTouch, position: pos)],
            timestamp: startTime,
            secondaryClickMode: mode,
            snapshot: snapshot
        )
        _ = recognizer.processFrame(
            touches: [TouchSample(fingerID: fingerID, state: .touching, position: pos)],
            timestamp: startTime + duration * 0.5,
            secondaryClickMode: mode,
            snapshot: snapshot
        )
        return recognizer.processFrame(
            touches: [TouchSample(fingerID: fingerID, state: .breakTouch, position: pos)],
            timestamp: startTime + duration,
            secondaryClickMode: mode,
            snapshot: snapshot
        )
    }
}
