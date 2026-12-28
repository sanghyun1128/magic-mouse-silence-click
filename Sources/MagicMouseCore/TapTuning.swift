import Foundation

package enum TapOption: String, CaseIterable, Sendable {
    case minimum, maximum, travel, cursor, scroll, physical, gesture

    // Integer ticks keep manual edits, persisted data and model proposals on the same grid.
    package var spec: (title: String, unit: String, initial: Int, range: ClosedRange<Int>, step: Int) {
        switch self {
        case .minimum:  ("최소 탭 시간", "ms", 18, 14...30, 2)
        case .maximum:  ("최대 탭 시간", "ms", 220, 170...270, 10)
        case .travel:   ("손가락 이동 한도", "mm", 22, 16...28, 2)
        case .cursor:   ("커서 이동 한도", "pt", 8, 4...12, 1)
        case .scroll:   ("스크롤 후 대기", "ms", 110, 80...180, 10)
        case .physical: ("물리 클릭 후 대기", "ms", 80, 60...140, 10)
        case .gesture:  ("여러 손가락 제스처 후 대기", "ms", 240, 180...340, 20)
        }
    }

    package func display(_ value: Int) -> String {
        let number = self == .travel ? String(format: "%.1f", Double(value) / 10) : String(value)
        return "\(number) \(spec.unit)"
    }

    var lowerBound: Bool {
        switch self {
        case .minimum, .scroll, .physical, .gesture: true
        default: false
        }
    }

    var rejection: String {
        switch self {
        case .minimum: "tooShort"
        case .maximum: "rest"
        case .travel: "fingerTravel"
        case .cursor: "cursorTravel"
        case .scroll: "scroll"
        case .physical: "physicalButton"
        case .gesture: "gestureCooldown"
        }
    }
}

package struct TapProfile: Equatable, Sendable {
    package private(set) var values: [String: Int] = [:]

    package init(_ stored: [String: Int] = [:]) {
        for edge in GripEdge.allCases {
            if let value = stored[edge.rawValue] { self[edge] = value }
        }
        for option in TapOption.allCases {
            if let value = stored[option.rawValue] { self[option] = value }
        }
    }

    package subscript(option: TapOption) -> Int {
        get { values[option.rawValue] ?? option.spec.initial }
        set {
            let spec = option.spec
            guard spec.range.contains(newValue), (newValue - spec.initial) % spec.step == 0 else { return }
            values[option.rawValue] = newValue == spec.initial ? nil : newValue
        }
    }

    package subscript(edge: GripEdge) -> Int {
        get { values[edge.rawValue] ?? edge.initial }
        set {
            guard edge.range.contains(newValue) else { return }
            values[edge.rawValue] = newValue == edge.initial ? nil : newValue
        }
    }

    package var config: TapRecognizerConfig {
        var config = TapRecognizerConfig()
        config.edgeExclusionX = Float(self[.leftRail]) / 100
        if self[.rightRail] != self[.leftRail] {
            config.rightEdgeExclusionX = Float(self[.rightRail]) / 100
        }
        config.rearPalmExclusionY = Float(self[.rear]) / 100
        config.minTapDuration = Double(self[.minimum]) / 1000
        config.maxTapDuration = Double(self[.maximum]) / 1000
        config.maxTapTravelMM = Float(self[.travel]) / 10
        config.maxCursorTravelPx = CGFloat(self[.cursor])
        config.scrollCooldownSeconds = Double(self[.scroll]) / 1000
        config.physicalClickCooldownSeconds = Double(self[.physical]) / 1000
        config.multiFingerCooldownSeconds = Double(self[.gesture]) / 1000
        return config
    }
}

package struct TapEvidence: Sendable {
    package enum Goal: String, CaseIterable, Sendable {
        case accidental = "원치 않는 클릭 줄이기"
        case missed = "탭 누락 줄이기"
    }

    package struct Candidate: Sendable {
        package let option: TapOption
        package let next: Int
        package let count: Int
        package let summary: String
    }

    package private(set) var total = 0
    package private(set) var clicks = 0
    package private(set) var failedClicks = 0
    package private(set) var blocked = 0
    private var counts: [TapOption: Int] = [:]
    private let profile: TapProfile
    private let goal: Goal

    package init(profile: TapProfile, goal: Goal) {
        self.profile = profile
        self.goal = goal
    }

    private func next(_ option: TapOption) -> Int {
        let increase = option.lowerBound == (goal == .accidental)
        return profile[option] + (increase ? 1 : -1) * option.spec.step
    }

    // Parse only the fixed suffix after the last app-name delimiter.
    package mutating func record(_ line: String) {
        guard let delimiter = line.range(of: "] result=", options: .backwards) else { return }
        let fields = line[delimiter.upperBound...].split(separator: " ")
        guard let result = fields.first else { return }
        let click = result.hasPrefix("leftClick#") || result.hasPrefix("rightClick#")
        guard click || TapOption.allCases.contains(where: { $0.rejection == result }) else { return }
        if click && fields.contains(where: { $0.hasPrefix("clickFailed=") }) {
            failedClicks += 1
            return
        }
        if !click && fields.contains(where: { $0.hasPrefix("fixedBlock=") && $0 != "fixedBlock=none" }) {
            blocked += 1
            return
        }
        var failedLimits: Substring?
        var stepCrossings: Substring?
        var metrics: [Substring: Double] = [:]
        for field in fields.dropFirst() {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            if pair[0] == "failedLimits" { failedLimits = pair[1]; continue }
            if pair[0] == "stepCrossings" { stepCrossings = pair[1]; continue }
            if let value = Double(pair[1]), value.isFinite, value >= 0 {
                metrics[pair[0]] = value
            }
        }
        guard let duration = metrics["durationMs"], let travel = metrics["travelMM"],
              let cursor = metrics["cursorDelta"] else { return }
        // Legacy logs already contain peakZ, even when fixedBlock isn't available.
        if !click, let peak = metrics["peakZ"], Float(peak) < TapRecognizerConfig().minPeakZTotal {
            blocked += 1
            return
        }
        total += 1
        if click { clicks += 1 }
        guard click == (goal == .accidental) else { return }
        // New entries carry the comparisons made before rounding to log units.
        // Only one failed limit can be resolved by a one-step relaxation.
        if let failedLimits, let stepCrossings {
            let crossings = stepCrossings.split(separator: ",")
            for option in TapOption.allCases where crossings.contains(Substring(option.rawValue)) {
                if click ? failedLimits == "none" : (failedLimits == option.rawValue && result == option.rejection) {
                    counts[option, default: 0] += 1
                }
            }
            return
        }
        func passes(_ option: TapOption, _ limit: Int) -> Bool? {
            let value: Double?
            switch option {
            case .minimum, .maximum: value = duration
            case .travel: value = travel * 10
            case .cursor: value = cursor
            case .scroll: value = metrics["sinceScrollMs"]
            case .physical: value = metrics["sincePhysicalMs"]
            case .gesture: value = metrics["sinceGestureMs"]
            }
            guard let value else { return nil }
            if option == .minimum { return value >= Double(limit) }
            return option.lowerBound ? value > Double(limit) : value <= Double(limit)
        }

        // A rejection records only the first failing guard. Don't relax it if
        // another measured limit would still reject the same contact.
        if !click {
            guard duration > 0 else { return }
            for other in TapOption.allCases where other.rejection != result {
                if passes(other, profile[other]) == false { return }
            }
        }
        for option in TapOption.allCases where click || result == option.rejection {
            if passes(option, profile[option]) == click && passes(option, next(option)) == !click {
                counts[option, default: 0] += 1
            }
        }
    }

    package func support(for option: TapOption) -> Int { counts[option, default: 0] }

    package var candidates: [Candidate] {
        guard total >= 30 else { return [] }
        return TapOption.allCases.compactMap { option in
            let value = next(option)
            guard let count = counts[option], count >= 3, option.spec.range.contains(value) else { return nil }
            if goal == .accidental && count * 5 > clicks { return nil }
            let summary = "\(option.spec.title)  \(option.display(profile[option])) → \(option.display(value)) · 경계 근처 \(count)건"
            return Candidate(option: option, next: value, count: count, summary: summary)
        }
    }
}
