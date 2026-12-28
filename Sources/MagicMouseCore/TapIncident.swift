import Foundation

/// A user report is transient. Only the local log reader sees logged app names.
package struct TapIncident: Sendable {
    package let interval: DateInterval
    package let app: String?
    package let description: String
    package let suggestedGoal: TapEvidence.Goal?
    package let mentionsScroll: Bool
    package let edge: GripEdge?

    package enum Problem: LocalizedError {
        case unclearTime, mixed, unclear
        package var errorDescription: String? {
            switch self {
            case .unclearTime: "시간을 확인해 주세요. ‘방금’, ‘3분 전’, ‘오후 2시 15분’, ‘어제 17:20’처럼 한 시점을 적어 주세요."
            case .mixed: "누락과 오클릭 중 한 번에 한 가지 상황만 적어 주세요."
            case .unclear: "클릭하려 했는데 반응이 없었는지, 원치 않는 클릭이 발생했는지 알려 주세요."
            }
        }
    }

    package init(_ text: String, now: Date, calendar: Calendar = .current) throws {
        let compact = text.lowercased().filter { !$0.isWhitespace }
        func contains(_ words: [String]) -> Bool { words.contains { compact.contains($0) } }
        let missed = contains(["안됐", "안됬", "안됨", "안되", "안돼", "안먹", "안눌려", "안눌렸", "안열", "안클릭",
                               "안잡", "안들어", "안떠", "안떠요", "누락", "무반응", "반응없", "반응이없",
                               "인식못", "씹", "먹통", "안인식", "아무일도일어나지", "missed", "didn'tclick"])
        let accidental = contains(["오클릭", "잘못클릭", "잘못눌", "잘못된클릭", "저절로", "혼자클릭", "잘못해서클릭",
                                   "안눌렀는데", "안했는데", "누르지않았는데", "눌려버", "의도치", "accidental"])
        if missed && accidental { throw Problem.mixed }
        suggestedGoal = accidental ? .accidental : missed ? .missed : nil
        mentionsScroll = contains(["스크롤", "scroll"])
        if contains(["왼쪽", "왼편", "좌측", "leftedge"]) { edge = .leftRail }
        else if contains(["오른쪽", "오른편", "우측", "rightedge"]) { edge = .rightRail }
        else if contains(["뒤쪽", "뒷부분", "뒤편", "손바닥", "후면", "rear"]) { edge = .rear }
        else { edge = nil }

        func matches(_ pattern: String, in input: String) throws -> [[String]] {
            let regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).map { match in
                (0..<match.numberOfRanges).map { index in
                    Range(match.range(at: index), in: input).map { String(input[$0]) } ?? ""
                }
            }
        }
        let aliases = ["사파리", "safari", "크롬", "chrome", "파인더", "finder", "슬랙", "slack"]
        let explicitApp = try matches(#"(?:^|\s)([\p{L}\d.+_-]+)에서"#, in: text).first?[1]
        let ignored = ["마우스", "화면", "웹", "앱", "여기", "거기", "브라우저", "페이지", "버튼", "링크", "바탕화면",
                       "가장자리", "모서리", "끝", "왼쪽", "오른쪽", "앞쪽", "뒤쪽", "뒷부분", "왼편", "오른편", "우측", "좌측", "뒤편", "후면", "경계", "중앙", "가운데", "근처", "부분", "위", "아래"]
        app = aliases.first(where: { compact.contains($0) }) ?? explicitApp.flatMap { word in
            ignored.contains(where: { word.hasSuffix($0) }) ? nil : word
        }

        // Resolve time against the instant the user submitted, before inference.
        let relative = try matches(#"(\d+)\s*(초|분|시간)\s*전"#, in: text)
        let clock = try matches(#"(?<!\d)(오전|오후)?\s*(\d{1,2})(?::(\d{2})(?::(\d{2}))?|시(?!간)\s*(?:(\d{1,2})분|(반))?)"#, in: text)
        let yesterday = compact.contains("어제")
        let vague = contains(["그제", "그저께", "지난주", "일전", "며칠", "어젠", "지난밤", "어젯"])
        guard relative.count + clock.count <= 1,
              !vague, !(yesterday && compact.contains("오늘")),
              try matches(#"\d+\s*(일|월)|\d{4}[-/]\d+"#, in: text).isEmpty else { throw Problem.unclearTime }
        let start: Date
        let end: Date
        if let parts = relative.first {
            guard !yesterday, let amount = Int(parts[1]), amount <= 604800 else { throw Problem.unclearTime }
            let unit = parts[2] == "시간" ? 3600 : parts[2] == "분" ? 60 : 1
            let center = now.addingTimeInterval(-Double(amount * unit))
            let radius: Double = unit == 1 ? 10 : unit == 60 ? 60 : 300
            start = center.addingTimeInterval(-radius)
            end = min(now, center.addingTimeInterval(radius))
        } else if let parts = clock.first {
            let minute = Int(parts[3]) ?? Int(parts[5]) ?? (parts[6].isEmpty ? 0 : 30)
            let second = Int(parts[4]) ?? 0
            guard var hour = Int(parts[2]), hour < 24, minute < 60, second < 60,
                  parts[1].isEmpty || (1...12).contains(hour) else { throw Problem.unclearTime }
            if !parts[1].isEmpty { hour = hour % 12 + (parts[1] == "오후" ? 12 : 0) }
            let day = calendar.date(byAdding: .day, value: yesterday ? -1 : 0, to: now) ?? now
            guard let center = calendar.date(bySettingHour: hour, minute: minute, second: second, of: day),
                  calendar.isDate(center, inSameDayAs: day), center <= now else { throw Problem.unclearTime }
            let radius: Double = parts[4].isEmpty ? 60 : 10
            start = center.addingTimeInterval(-radius)
            end = min(now, center.addingTimeInterval(radius))
        } else {
            guard !yesterday, !contains(["아까", "오늘", "오전", "오후", "시간전", "점심", "저녁", "아침", "새벽", "어젯", "분전", "시쯤", "한시간", "잠시전", ":"]) else {
                throw Problem.unclearTime
            }
            start = now.addingTimeInterval(compact.contains("방금") ? -120 : -300)
            end = now
        }
        interval = DateInterval(start: start, end: end)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MM/dd HH:mm:ss"
        description = "\(formatter.string(from: start)) ~ \(formatter.string(from: end))" + (app.map { " · \($0)" } ?? "")
    }

    package func matches(_ line: String, at date: Date) -> Bool {
        guard interval.contains(date) else { return false }
        guard let app else { return true }
        guard let begin = line.range(of: "app=["), let end = line.range(of: "] result=", options: .backwards),
              begin.upperBound <= end.lowerBound else { return false }
        let name = line[begin.upperBound..<end.lowerBound].lowercased()
        let names = [["사파리", "safari"], ["크롬", "chrome", "google chrome"], ["파인더", "finder"], ["슬랙", "slack"]]
        let aliases = names.first { $0.contains(app.lowercased()) } ?? [app.lowercased()]
        return aliases.contains(String(name))
    }
}

package struct TapAnalysis: Sendable {
    package private(set) var history: TapEvidence
    package private(set) var nearby: TapEvidence
    private let incident: TapIncident
    private let profile: TapProfile
    private let gripConfig: TapRecognizerConfig?
    private var grip = GripAnalysis()
    private var nearbyGrip = GripAnalysis()

    private let goal: TapEvidence.Goal
    package var edgeCandidates: [GripAnalysis.Change] {
        guard gripConfig != nil, nearbyGrip.total > 0 else { return [] }
        return grip.candidates(for: profile, near: nearbyGrip, goal: goal, edgeFilter: incident.edge)
    }

    package var gripStats: String { grip.statistics }
    package var proposals: [TuningProposal] {
        let edges = edgeCandidates.map(TuningProposal.edge)
        if incident.edge != nil && !incident.mentionsScroll { return edges }
        return edges + candidates.map { .tap($0, nearby: nearby.support(for: $0.option)) }
    }
    package private(set) var contacts = 0
    private var reasons: [String: Int] = [:]

    package var commonReason: String? {
        reasons.max { $0.value < $1.value }.map { "\($0.key) \($0.value)건" }
    }

    private static let labels = [
        "tooShort": "짧은 접촉", "rest": "긴 접촉", "fingerTravel": "손가락 이동",
        "cursorTravel": "커서 이동", "scroll": "스크롤", "physicalButton": "물리 버튼",
        "gestureCooldown": "제스처 직후", "multiFinger": "여러 손가락 접촉",
        "flick": "빠른 쓸기", "momentum": "관성 스크롤", "weakContact": "약한 접촉",
        "gripOrPalm": "그립·손바닥", "appChanged": "앱 전환", "frameGap": "센서 신호 간격"
    ]

    package init(profile: TapProfile, goal: TapEvidence.Goal, incident: TapIncident) {
        self.incident = incident
        self.profile = profile
        self.goal = goal
        gripConfig = incident.mentionsScroll ? nil : profile.config
        history = TapEvidence(profile: profile, goal: goal)
        nearby = history
    }

    package mutating func record(_ line: String, at date: Date) {
        history.record(line)
        if let gripConfig { grip.record(line, config: gripConfig) }
        if incident.matches(line, at: date), let marker = line.range(of: "] result=", options: .backwards) {
            if let result = line[marker.upperBound...].split(separator: " ", maxSplits: 1).first,
               let label = Self.labels[String(result)] {
                reasons[label, default: 0] += 1
            }
            contacts += 1
            nearby.record(line)
            if let gripConfig { nearbyGrip.record(line, config: gripConfig) }
        }
    }

    package var candidates: [TapEvidence.Candidate] {
        history.candidates.filter {
            nearby.support(for: $0.option) > 0 && (!incident.mentionsScroll || $0.option == .scroll)
        }
    }
}
