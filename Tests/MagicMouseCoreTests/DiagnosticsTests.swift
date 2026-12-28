import Foundation
import Testing
@testable import MagicMouseCore

struct DiagnosticsTests {
    private let profile = TapProfile()
    private let tap = "app=[A] result=leftClick#1 surface=(0.25,0.75) clickPosted=1"
    private let rest = "app=[A] result=rest surface=(0.25,0.205) durationMs=650 travelMM=0.6 majorMM=10 fixedBlock=none"

    @Test func logsInitialSettingsAndMovement() throws {
        let custom = TapProfile(["leftRail": 8, "rightRail": 5, "rear": 25, "minimum": 20])
        let recognizer = TapRecognizer(config: custom.config, dimensions: .init(widthMM: 50, heightMM: 90))
        var report: TapRecognizer.ContactReport?
        recognizer.onContactEnded = { report = $0 }
        var sample = TouchSample(fingerID: 1, state: .touching, position: .init(x: 0.1, y: 0.5))
        func send(_ t: Double, _ samples: [TouchSample]) {
            recognizer.processFrame(touches: samples, timestamp: t, secondaryClickMode: .off, snapshot: .init())
        }
        send(1, [sample])
        sample.position.x = 0.12
        sample.velocity.x = 1
        send(1.025, [sample])
        sample.position.x = 0.1
        sample.velocity.x = 0
        send(1.05, [sample])
        send(1.08, [])
        let line = try #require(report).logLine(queueDelay: 0.002, dispatchDrift: 1.75)
        #expect(line.contains("settings=minMs:20,maxMs:220,travelMM:2.2,cursorPt:8,scrollMs:110,physicalMs:80,gestureMs:240,leftPct:8,rightPct:5,rearPct:25"))
        #expect(line.contains("edgeDeltaPct=(2.0000,85.0000,25.0000)"))
        #expect(line.contains("pathMM=2.000 peakMMps=50.00"))
        #expect(line.contains("dispatchDriftPt=1.750"))
        #expect(ContactLogFilter(profile: custom).accepts(line))
        #expect(!ContactLogFilter(profile: profile).accepts(line))
        #expect(ContactLogFilter(profile: custom).accepts(tap))
    }

    @Test func oneStepMustResolveEveryLimit() throws {
        let recognizer = TapRecognizer()
        var line: String?
        recognizer.onContactEnded = { line = $0.logLine() }
        let sample = TouchSample(fingerID: 1, state: .touching, position: .init(x: 0.2, y: 0.5))
        func simulate(cursor: CGFloat) throws -> String {
            recognizer.processFrame(touches: [sample], timestamp: 4, secondaryClickMode: .off, snapshot: .init())
            recognizer.processFrame(touches: [], timestamp: 4.0179999, secondaryClickMode: .off,
                                    snapshot: .init(cursorPosition: CGPoint(x: cursor, y: 0)))
            return try #require(line)
        }
        let both = try simulate(cursor: 8.5)
        #expect(both.contains("failedLimits=minimum,cursor stepCrossings=minimum,cursor"))
        let single = try simulate(cursor: 0)
        #expect(single.contains("durationMs=18.000"))
        #expect(single.contains("failedLimits=minimum stepCrossings=minimum"))
        var evidence = TapEvidence(profile: profile, goal: .missed)
        evidence.record(both)
        #expect(evidence.support(for: .minimum) == 0)
        evidence.record(single)
        #expect(evidence.support(for: .minimum) == 1)
    }

    @Test func steadySegmentSurvivesLaterMovementWithoutDoubleCounting() throws {
        let recognizer = TapRecognizer()
        var reports: [String] = []
        recognizer.onContactEnded = { reports.append($0.logLine()) }
        let sample = TouchSample(fingerID: 1, state: .touching, position: .init(x: 0.25, y: 0.205))
        for i in 0...4 {
            recognizer.processFrame(touches: [sample], timestamp: 10 + Double(i) / 10, secondaryClickMode: .off, snapshot: .init())
        }
        var moved = sample
        moved.position.x += 0.1
        let activity = SystemActivitySnapshot(isPhysicalButtonPressed: true, isMomentumScrollActive: true, lastActiveScrollTimestamp: 10.45)
        recognizer.processFrame(touches: [moved], timestamp: 10.5, secondaryClickMode: .off, snapshot: activity)
        recognizer.processFrame(touches: [], timestamp: 10.55, secondaryClickMode: .off, snapshot: activity)
        #expect(reports.count == 1)
        let line = try #require(reports.first)
        #expect(line.contains("steadyStartMs=400.0"))
        #expect(line.contains("fixedBlocks=physicalButton,momentum,scroll"))
        var grip = GripAnalysis()
        for _ in 0..<30 { grip.record(tap, config: profile.config) }
        for _ in 0..<3 { grip.record(line, config: profile.config) }
        #expect(grip.rests == 3)
        #expect(grip.candidates(for: profile).isEmpty)
    }

    @Test func constrainedBoundarySelection() throws {
        var grip = GripAnalysis()
        for _ in 0..<30 { grip.record(tap, config: profile.config) }
        #expect(grip.needsMoreHistory(for: profile))
        for _ in 0..<3 { grip.record(rest, config: profile.config) }
        #expect(!grip.needsMoreHistory(for: profile))
        let choices = grip.candidates(for: profile).map(TuningProposal.edge)
        #expect(TuningProposal.selection(0, from: choices) == nil)
        #expect(TuningProposal.selection(2, from: choices) == nil)
        let proposal = try #require(TuningProposal.selection(1, from: choices))
        #expect(proposal.applying(to: profile) == TapProfile(["rear": 21]))
        let stale = TapProfile(["rear": 24])
        #expect(proposal.applying(to: stale) == stale)
    }

    @Test func reportedEdgeAndDirectionConstrainAIChoices() throws {
        let now = Date()
        for (phrase, goal, expected) in [
            ("방금 뒤쪽에서 오클릭", TapEvidence.Goal.accidental, 1),
            ("방금 왼쪽에서 오클릭", .accidental, 0),
            ("방금 뒤쪽에서 클릭이 안 됐어요", .missed, 0)
        ] {
            let incident = try TapIncident(phrase, now: now)
            var analysis = TapAnalysis(profile: profile, goal: goal, incident: incident)
            for _ in 0..<30 { analysis.record(tap, at: now) }
            for _ in 0..<3 { analysis.record(rest, at: now) }
            #expect(analysis.proposals.count == expected)
        }
    }
}
