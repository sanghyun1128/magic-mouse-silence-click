import Foundation
import Testing
@testable import MagicMouseCore

struct TapTuningTests {
    @Test func savedValuesAreBounded() {
        #expect(TapProfile().config == TapRecognizerConfig())
        let invalid = TapProfile(["unknown": 1, "minimum": .min, "maximum": 221, "cursor": .max, "scroll": 0])
        #expect(invalid == TapProfile())
        for option in TapOption.allCases {
            var profile = TapProfile()
            profile[option] = option.spec.range.lowerBound
            #expect(profile.config != TapRecognizerConfig())
            #expect(TapProfile(profile.values) == profile)
            profile[option] = option.spec.range.upperBound
            #expect(profile[option] == option.spec.range.upperBound)
            profile[option] = option.spec.initial
            #expect(profile == TapProfile())
        }
    }

    private let normal = "app=[Finder] result=leftClick#1 anchored=false durationMs=75 travelMM=0.15 cursorDelta=0"
    private let short = "app=[Mail] result=rightClick#2 durationMs=19 travelMM=0.15 cursorDelta=0"

    @Test func preventOvercorrection() {
        var evidence = TapEvidence(profile: TapProfile(), goal: .accidental)
        for _ in 0..<26 { evidence.record(normal) }
        for _ in 0..<3 { evidence.record(short) }
        #expect(evidence.candidates.isEmpty)
        evidence.record(normal)
        #expect(evidence.candidates.count == 1)
        #expect(evidence.candidates.first?.next == 20)
        #expect(evidence.candidates.first?.option == .minimum)
        for _ in 0..<5 { evidence.record(short) }
        #expect(evidence.candidates.isEmpty)
    }

    @Test func onlyMatchingRejectionsCanRelaxLimits() {
        var evidence = TapEvidence(profile: TapProfile(), goal: .missed)
        for _ in 0..<30 { evidence.record(normal) }
        for _ in 0..<4 {
            evidence.record("app=[X] result=scroll durationMs=55 travelMM=0.3 cursorDelta=1 sinceScrollMs=106")
            evidence.record("app=[X] result=scroll durationMs=55 travelMM=2.3 cursorDelta=9 sinceScrollMs=106")
            evidence.record("app=[X] result=physicalButton durationMs=55 travelMM=0 cursorDelta=0 sincePhysicalMs=-1")
            evidence.record("app=[X] result=rest durationMs=500 travelMM=0 cursorDelta=0")
        }
        #expect(evidence.candidates.count == 1)
        #expect(evidence.candidates.first?.option == .scroll)
        #expect(evidence.candidates.first?.next == 100)
        #expect(evidence.candidates.first?.count == 4)
    }

    @Test func ignoreMalformedAndOutOfRangeCandidates() {
        var evidence = TapEvidence(profile: TapProfile(["travel": 28]), goal: .missed)
        for _ in 0..<30 {
            evidence.record("app=[X] result=cursorTravel durationMs=NaN travelMM=0 cursorDelta=9")
            evidence.record("app=[X] result=cursorTravel durationMs=60 travelMM=0 cursorDelta=9] result=palm")
            evidence.record("app=[X] result=fingerTravel durationMs=60 travelMM=2.9 cursorDelta=0")
        }
        #expect(evidence.total == 30)
        #expect(evidence.candidates.isEmpty)
    }

    @Test func applyingWhileTouchingDoesNotCreateClicks() {
        let recognizer = TapRecognizer()
        let touch = TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.35, y: 0.65))
        func frame(_ time: Double, _ touches: [TouchSample]) -> TapClickAction? {
            recognizer.processFrame(touches: touches, timestamp: time, secondaryClickMode: .off, snapshot: .init())
        }
        _ = frame(1, [touch])
        recognizer.apply(TapProfile(["minimum": 30]).config)
        #expect(frame(1.08, []) == nil)
        _ = frame(2, [touch])
        #expect(frame(2.025, []) == nil)
        _ = frame(3, [touch])
        #expect(frame(3.08, [])?.clickCount == 1)
    }
}

extension TapTuningTests {
    private func report(distance: Float, speed: Float, duration: Double = 0.08) throws -> TapRecognizer.ContactReport {
        let recognizer = TapRecognizer(dimensions: SensorDimensions(widthMM: 50, heightMM: 90))
        var report: TapRecognizer.ContactReport?
        recognizer.onContactEnded = { report = $0 }
        var sample = TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: 0.4, y: 0.6))
        func frame(_ time: Double, _ touches: [TouchSample]) {
            recognizer.processFrame(touches: touches, timestamp: time, secondaryClickMode: .off,
                                    snapshot: .init(lastActiveScrollTimestamp: 9.8865), appName: "App\nName")
        }
        frame(10, [sample])
        sample.state = .touching
        sample.position.x += distance / 50
        sample.velocity.x = speed / 50
        sample.majorAxis = 12
        frame(10 + duration / 2, [sample])
        frame(10 + duration, [])
        return try #require(report)
    }

    @Test func extendedLogRoundTrip() throws {
        let contact = try report(distance: 2.3, speed: 55)
        let line = contact.logLine()
        #expect(line.contains("app=[App Name] result=fingerTravel"))
        #expect(line.contains("sinceScrollMs=113.500"))
        #expect(line.contains("endSurface=(0.446,0.600) frames=2 maxGapMs=40.00 peakContacts=1 majorMM=12.00 liftMMps=55.00"))
        #expect(line.contains("fixedBlock=flick"))
        var evidence = TapEvidence(profile: TapProfile(), goal: .missed)
        for _ in 0..<30 { evidence.record(normal) }
        for _ in 0..<3 { evidence.record(line) }
        #expect(evidence.blocked == 3)
        #expect(evidence.candidates.isEmpty)
        let slow = try report(distance: 2.3, speed: 10).logLine()
        for _ in 0..<3 { evidence.record(slow) }
        #expect(evidence.candidates.first?.option == .travel)
        #expect(evidence.candidates.first?.count == 3)
    }

    @Test func transmissionFailuresAreNotClicks() throws {
        let contact = try report(distance: 0, speed: 0, duration: 0.019)
        #expect(contact.isClick)
        var evidence = TapEvidence(profile: TapProfile(), goal: .accidental)
        for _ in 0..<30 { evidence.record(normal) }
        let failed = contact.logLine(queueDelay: 0.160, failure: "staleTap")
        #expect(failed.hasSuffix("queueDelayMs=160.00 clickFailed=staleTap"))
        for _ in 0..<3 { evidence.record(failed) }
        #expect(evidence.failedClicks == 3)
        #expect(evidence.clicks == 30)
        #expect(evidence.candidates.isEmpty)
        let success = contact.logLine(queueDelay: 0.001)
        #expect(success.hasSuffix("clickPosted=1"))
        for _ in 0..<3 { evidence.record(success) }
        #expect(evidence.clicks == 33)
        #expect(evidence.candidates.contains { $0.option == .minimum })
    }

    @Test func legacyWeakContactsDoNotJustifyLongerTaps() {
        var evidence = TapEvidence(profile: TapProfile(), goal: .missed)
        for _ in 0..<30 { evidence.record(normal) }
        for _ in 0..<4 {
            evidence.record("app=[A] result=rest durationMs=225 travelMM=0 cursorDelta=0 peakZ=0.010")
        }
        #expect(evidence.blocked == 4)
        #expect(evidence.candidates.isEmpty)
    }
}

extension TapTuningTests {
    @Test func migrationOnlyRemovesLegacyHourlyFiles() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let keep = [TouchLogFiles.name(hour: 499564), "notes.log", "touch-1.log.bak", "touch-test.log"]
        for name in keep + ["touch-499564.log"] {
            try Data("test".utf8).write(to: root.appendingPathComponent(name))
        }
        try manager.createDirectory(at: root.appendingPathComponent("touch-123.log"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: root.appendingPathComponent("touch-456.log"),
                                       withDestinationURL: root.appendingPathComponent("notes.log"))
        try TouchLogFiles.removeLegacy(in: root)
        try TouchLogFiles.removeLegacy(in: root)
        let remaining = try manager.contentsOfDirectory(atPath: root.path)
        #expect(Set(remaining) == Set(keep + ["touch-123.log", "touch-456.log"]))
        #expect(TouchLogFiles.hour(of: root.appendingPathComponent(keep[0])) == 499564)
    }
}
