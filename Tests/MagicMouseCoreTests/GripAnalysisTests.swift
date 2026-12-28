import Foundation
import Testing
@testable import MagicMouseCore

struct GripAnalysisTests {
    private let config = TapRecognizerConfig()
    private let tap = "app=[A] result=leftClick#1 surface=(0.22,0.78) clickPosted=1"
    private let rest = "app=[A] result=rest surface=(0.065,0.50) durationMs=900 travelMM=0.7 majorMM=9 fixedBlock=none"
    private let short = """
        app=[A] result=gripOrPalm surface=(0.945,0.5) durationMs=80 travelMM=0.1 majorMM=12 fixedBlock=none \
        peakContacts=1 cursorDelta=2 peakZ=0.3 liftMMps=2 sinceScrollMs=-1 sinceGestureMs=-1 sincePhysicalMs=-1
        """

    @Test func boundariesPersistAndMatchRecognizer() {
        var profile = TapProfile(["leftRail": -1, "rightRail": 12, "rear": 50])
        #expect(profile == TapProfile())
        profile[.leftRail] = 10
        profile[.rightRail] = 4
        profile[.rear] = 22
        #expect(TapProfile(profile.values) == profile)
        func click(_ x: Float, _ y: Float) -> Bool {
            let recognizer = TapRecognizer(config: profile.config)
            let sample = TouchSample(fingerID: 1, state: .makeTouch, position: MTPoint(x: x, y: y))
            recognizer.processFrame(touches: [sample], timestamp: 1, secondaryClickMode: .off, snapshot: .init())
            return recognizer.processFrame(touches: [], timestamp: 1.08, secondaryClickMode: .off, snapshot: .init()) != nil
        }
        #expect(!click(0.08, 0.55))
        #expect(click(0.08, 0.85))
        #expect(click(0.95, 0.55))
        #expect(!click(0.97, 0.55))
        #expect(!click(0.5, 0.21))
        #expect(click(0.5, 0.23))
    }

    @Test func expansionDoesNotHideObservedTaps() {
        var analysis = GripAnalysis()
        for _ in 0..<26 { analysis.record(tap, config: config) }
        for _ in 0..<3 { analysis.record(rest, config: config) }
        #expect(analysis.candidates(for: TapProfile()).first == nil)
        analysis.record(tap, config: config)
        let change = analysis.candidates(for: TapProfile()).first
        #expect(change?.edge == .leftRail)
        #expect(change?.next == 7)
        #expect(analysis.spots.count == 2)
        #expect(analysis.summary.contains("왼쪽 앞"))
        analysis.record(tap.replacingOccurrences(of: "0.22,0.78", with: "0.065,0.50"), config: config)
        #expect(analysis.overlap(TapProfile(["leftRail": 7])) == 1)
        #expect(analysis.candidates(for: TapProfile()).first == nil)
    }

    @Test func narrowingRequiresCleanShortContactsAndAvoidsRest() {
        var analysis = GripAnalysis()
        for _ in 0..<30 { analysis.record(tap, config: config) }
        for _ in 0..<3 {
            analysis.record(short.replacingOccurrences(of: "sinceScrollMs=-1", with: "sinceScrollMs=30"), config: config)
            analysis.record(short.replacingOccurrences(of: "peakContacts=1", with: "peakContacts=2"), config: config)
            analysis.record(short.replacingOccurrences(of: "fixedBlock=none", with: "fixedBlock=palm"), config: config)
        }
        #expect(analysis.excluded == 0)
        for _ in 0..<3 { analysis.record(short, config: config) }
        #expect(analysis.candidates(for: TapProfile()).first?.edge == .rightRail)
        #expect(analysis.candidates(for: TapProfile()).first?.next == 5)
        analysis.record(rest.replacingOccurrences(of: "0.065", with: "0.945"), config: config)
        #expect(analysis.candidates(for: TapProfile()).first == nil)
    }

    @Test func naturalLanguageReportRequiresEvidenceAtTheSameEdge() throws {
        let now = Date()
        let incident = try TapIncident("방금 가장자리에서 탭이 안 됐어요", now: now)
        var analysis = TapAnalysis(profile: TapProfile(), goal: .missed, incident: incident)
        let old = now.addingTimeInterval(-600)
        for _ in 0..<30 { analysis.record(tap, at: old) }
        for _ in 0..<3 { analysis.record(short, at: old) }
        #expect(analysis.edgeCandidates.first == nil)
        analysis.record(short.replacingOccurrences(of: "0.945", with: "0.055"), at: now)
        #expect(analysis.edgeCandidates.first == nil)
        analysis.record(short, at: now)
        #expect(analysis.edgeCandidates.first?.edge == .rightRail)
        #expect(analysis.edgeCandidates.first?.next == 5)
    }

    @Test func rejectUnreliableReports() {
        var analysis = GripAnalysis()
        for bad in ["nan", "-0.1", "1.01", "inf", "0.5,0"] {
            analysis.record(tap.replacingOccurrences(of: "0.22", with: bad), config: config)
        }
        analysis.record(tap + " clickFailed=eventCreation", config: config)
        analysis.record(rest.replacingOccurrences(of: "travelMM=0.7", with: "travelMM=8"), config: config)
        #expect(analysis.total == 0)
        #expect(analysis.spots.isEmpty)
    }

    @Test func showOnlyRepeatedObservedPairs() throws {
        let recognizer = TapRecognizer()
        let support = TouchSample(fingerID: 1, state: .touching, position: MTPoint(x: 0.25, y: 0.58))
        let other = TouchSample(fingerID: 2, state: .makeTouch, position: MTPoint(x: 0.77, y: 0.79))
        var line: String?
        recognizer.onContactEnded = { line = $0.logLine(queueDelay: 0.001) }
        for i in 0...4 {
            recognizer.processFrame(touches: i == 3 ? [support, other] : [support], timestamp: 1 + Double(i) / 10,
                                    secondaryClickMode: .rightSide, snapshot: .init())
        }
        let entry = try #require(line)
        #expect(entry.contains("anchorSurface=(0.250,0.580)"))
        var analysis = GripAnalysis()
        analysis.record(entry, config: config)
        analysis.record(entry, config: config)
        #expect(analysis.commonPair == nil)
        analysis.record(entry, config: config)
        #expect(analysis.commonPair?.support == support.position)
        #expect(analysis.commonPair?.tap == other.position)
        #expect(analysis.taps == 3)
        #expect(analysis.rests == 0)
    }
}
