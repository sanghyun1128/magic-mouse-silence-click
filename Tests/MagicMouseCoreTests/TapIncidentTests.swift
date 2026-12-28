import Foundation
import Testing
@testable import MagicMouseCore

struct TapIncidentTests {
    let now = Date(timeIntervalSince1970: 14 * 3600 + 20 * 60)
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    let short = "app=[Safari] result=tooShort durationMs=17 travelMM=0 cursorDelta=0"
    let normal = "app=[Safari] result=leftClick#1 durationMs=75 travelMM=0 cursorDelta=0"

    @Test func relativeTimeAndApp() throws {
        let incident = try TapIncident("3분 전 사파리에서 링크 클릭했는데 안됬음", now: now, calendar: calendar)
        #expect(incident.suggestedGoal == .missed)
        #expect(incident.matches(short, at: now.addingTimeInterval(-180)))
        #expect(!incident.matches(short, at: now))
        #expect(!incident.matches(short.replacingOccurrences(of: "Safari", with: "Finder"), at: now.addingTimeInterval(-180)))
    }

    @Test func localTimeAndYesterday() throws {
        let incident = try TapIncident("어제 오후 2시 15분에 잘못 클릭된 거 같음", now: now, calendar: calendar)
        #expect(incident.suggestedGoal == .accidental)
        #expect(incident.interval.contains(now.addingTimeInterval(-86400 - 300)))
        #expect(!incident.interval.contains(now.addingTimeInterval(-300)))
        let exact = try TapIncident("14:19:30에 링크가 저절로 열렸어", now: now, calendar: calendar)
        #expect(exact.interval.duration == 20)
        #expect(exact.interval.contains(now.addingTimeInterval(-30)))
        let noon = try TapIncident("오후 12시 반쯤 오클릭", now: now, calendar: calendar)
        #expect(noon.interval.contains(Date(timeIntervalSince1970: 45000)))
    }

    @Test func rejectAmbiguousAndInvalidTimes() {
        for input in ["25:66 오클릭", "방금 3분 전 2분 전 오클릭", "오후 4시 클릭 안됨", "어제 클릭 안됨",
                      "14:10에 누락 14:11에 오클릭", "어제 3분 전 오클릭", "12월 10일 클릭 안됨"] {
            #expect(throws: TapIncident.Problem.self) { try TapIncident(input, now: now, calendar: calendar) }
        }
    }

    @Test func filtersCandidatesWithLocalAndHistoricalEvidence() throws {
        let incident = try TapIncident("방금 사파리에서 클릭이 씹혔어", now: now, calendar: calendar)
        var analysis = TapAnalysis(profile: TapProfile(), goal: .missed, incident: incident)
        for _ in 0..<28 { analysis.record(normal, at: now.addingTimeInterval(-500)) }
        for _ in 0..<3 { analysis.record(short, at: now.addingTimeInterval(-500)) }
        #expect(analysis.history.candidates.count == 1)
        #expect(analysis.candidates.isEmpty)
        analysis.record(short, at: now.addingTimeInterval(-30))
        #expect(analysis.nearby.support(for: .minimum) == 1)
        #expect(analysis.candidates.first?.option == .minimum)
        #expect(analysis.contacts == 1)
    }

    @Test func scrollReportAndDefaultWindow() throws {
        let incident = try TapIncident("스크롤만 했는데 잘못 클릭됨", now: now)
        #expect(incident.interval.duration == 300)
        var analysis = TapAnalysis(profile: TapProfile(), goal: .accidental, incident: incident)
        for _ in 0..<30 { analysis.record(normal, at: now) }
        for _ in 0..<3 {
            analysis.record("app=[Finder] result=leftClick#1 durationMs=19 travelMM=0 cursorDelta=0 sinceScrollMs=116", at: now)
        }
        #expect(analysis.history.candidates.count == 2)
        #expect(analysis.candidates.map(\.option) == [.scroll])
    }
}
