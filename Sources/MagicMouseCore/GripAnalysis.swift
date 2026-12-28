import Foundation

package enum GripEdge: String, CaseIterable, Sendable {
    case leftRail, rightRail, rear

    package var title: String {
        switch self {
        case .leftRail: "왼쪽"
        case .rightRail: "오른쪽"
        case .rear: "뒤쪽"
        }
    }

    package var initial: Int { self == .rear ? 20 : 6 }
    package var range: ClosedRange<Int> { self == .rear ? 15...26 : 4...11 }
}

package struct GripAnalysis: Sendable {
    package init() {}

    package enum Kind: CaseIterable, Sendable {
        case tap, resting, excluded
    }

    package struct Spot: Sendable {
        package let point: MTPoint
        package let kind: Kind
        package let count: Int
    }

    package struct Change: Sendable {
        package let edge: GripEdge
        package let next: Int
        package let count: Int
        package let nearbyCount: Int
        package let reason: String
    }

    private struct Sample: Sendable {
        let point: MTPoint
        let kind: Kind
        let reliable: Bool
    }

    private var samples: [Sample] = []
    private var anchors = 0
    private var pairs: [Int: (pair: Pair, count: Int)] = [:]

    package struct Pair: Sendable {
        package let support: MTPoint
        package let tap: MTPoint
    }

    // Draw a representative observed pair only when a majority agrees on both regions.
    package var commonPair: Pair? {
        guard let group = pairs.values.max(by: { $0.count < $1.count }),
              group.count >= 3, group.count * 2 > anchors else { return nil }
        return group.pair
    }

    private func regionID(_ point: MTPoint) -> Int {
        let column = point.x < 0.4 ? 0 : point.x > 0.6 ? 2 : 1
        let row = point.y > 0.6 ? 0 : point.y < 0.4 ? 2 : 1
        return row * 3 + column
    }

    private var regions = [Kind: [Int: Int]]()
    package private(set) var taps = 0
    package private(set) var rests = 0
    package var excluded: Int { samples.count - taps - rests }
    package var total: Int { samples.count }
    package var statistics: String { "전송된 탭 \(taps)건, 얹음 \(rests)건, 제외된 짧은 접촉 \(excluded)건" }
    package var hasEnoughData: Bool { total >= 30 && taps >= 10 }
    package func needsMoreHistory(for profile: TapProfile) -> Bool {
        !hasEnoughData || candidates(for: profile).isEmpty
    }

    package var missingData: String {
        let remaining = max(0, 30 - total)
        let remainingTaps = max(0, 10 - taps)
        if remainingTaps == 0 { return "접촉이 \(remaining)건 더 필요합니다." }
        if remaining <= remainingTaps { return "전송된 탭이 \(remainingTaps)건 더 필요합니다." }
        return "탭 \(remainingTaps)건을 포함해 접촉이 \(remaining)건 더 필요합니다."
    }

    // Use the same start point as the grip guard, never the window or screen position.
    package mutating func record(_ line: String, config: TapRecognizerConfig) {
        guard let marker = line.range(of: "] result=", options: .backwards) else { return }
        let parts = line[marker.upperBound...].split(separator: " ")
        guard let result = parts.first else { return }
        let tap = result.hasPrefix("leftClick#") || result.hasPrefix("rightClick#")
        guard tap || result == "rest" || result == "gripOrPalm" || result == "frameGap" else { return }
        var fields: [Substring: Substring] = [:]
        for part in parts.dropFirst() {
            guard let index = part.firstIndex(of: "=") else { continue }
            fields[part[..<index]] = part[part.index(after: index)...]
        }
        func position(_ field: Substring) -> MTPoint? {
            guard let raw = fields[field], raw.first == "(", raw.last == ")" else { return nil }
            let xy = raw.dropFirst().dropLast().split(separator: ",", omittingEmptySubsequences: false)
            guard xy.count == 2, let x = Float(xy[0]), let y = Float(xy[1]),
                  (0...1).contains(x), (0...1).contains(y) else { return nil }
            return MTPoint(x: x, y: y)
        }
        guard let point = position("surface") else { return }
        let kind: Kind
        var reliable = true
        if tap {
            guard fields["clickPosted"] == "1", fields["clickFailed"] == nil else { return }
            kind = .tap
            taps += 1
            if fields["anchored"] == "true" {
                anchors += 1
                if let support = position("anchorSurface") {
                    let key = regionID(support) * 9 + regionID(point)
                    pairs[key, default: (Pair(support: support, tap: point), 0)].count += 1
                }
            }
        } else {
            func number(_ key: Substring) -> Double? {
                guard let raw = fields[key], let v = Double(raw), v.isFinite, v >= 0 else { return nil }
                return v
            }
            guard let duration = number("durationMs"), let travel = number("travelMM"),
                  let major = number("majorMM"), major <= Double(config.maxFingerMajorAxisMM) else { return }
            let steady = number("steadyStartMs") ?? 0
            let heldBeforeMovement = steady >= 350 && steady <= duration + 0.1 &&
                (number("frames") ?? 0) >= 4 && Float(number("peakZ") ?? 0) >= config.minPeakZTotal
            let stationary = duration >= 350 && travel <= 2 && fields["fixedBlock"] == "none" && result != "frameGap"
            if stationary || heldBeforeMovement {
                kind = .resting
                // A hold followed by another action informs the map but must
                // never justify relaxing or expanding a boundary on its own.
                reliable = stationary
                rests += 1
            } else {
                // Only show short, isolated edge contacts that resemble taps.
                guard result == "gripOrPalm", fields["fixedBlock"] == "none",
                      fields["failedLimits"] == nil || fields["failedLimits"] == "none",
                      fields["peakContacts"] == "1", config.excludes(point),
                      duration >= config.minTapDuration * 1000, duration <= config.maxTapDuration * 1000,
                      travel <= Double(config.maxTapTravelMM), let drift = number("cursorDelta"),
                      drift <= Double(config.maxCursorTravelPx), let peak = number("peakZ"),
                      Float(peak) >= config.minPeakZTotal,
                      let speed = number("liftMMps"),
                      travel < Double(config.flickMinTravelMM) || speed <= Double(config.maxFlickLiftoffSpeedMMPerSec)
                else { return }
                let cooldowns: [(Substring, TimeInterval)] = [("sinceScrollMs", config.scrollCooldownSeconds),
                                     ("sinceGestureMs", config.multiFingerCooldownSeconds),
                                     ("sincePhysicalMs", config.physicalClickCooldownSeconds)]
                for (key, limit) in cooldowns {
                    guard fields[key] == "-1" || (number(key) ?? 0) > limit * 1000 else { return }
                }
                kind = .excluded
            }
        }
        samples.append(Sample(point: point, kind: kind, reliable: reliable))
        let region = regionID(point)
        regions[kind, default: [:]][region, default: 0] += 1
    }

    // Limit drawing cost without quantizing positions for setting previews.
    package var spots: [Spot] {
        var spots: [Spot] = []
        for kind in Kind.allCases {
            var cells: [Int: (Float, Float, Int)] = [:]
            for sample in samples where sample.kind == kind {
                let key = Int(sample.point.y * 48) * 32 + Int(sample.point.x * 28)
                var cell = cells[key] ?? (0, 0, 0)
                cell.0 += sample.point.x
                cell.1 += sample.point.y
                cell.2 += 1
                cells[key] = cell
            }
            for key in cells.keys.sorted() {
                guard let (x, y, n) = cells[key] else { continue }
                spots.append(Spot(point: MTPoint(x: x / Float(n), y: y / Float(n)), kind: kind, count: n))
            }
        }
        return spots
    }

    package var summary: String {
        func region(_ kind: Kind, count: Int) -> String? {
            guard count >= 5, let best = regions[kind]?.max(by: { $0.value < $1.value }),
                  best.value * 2 > count else { return nil }
            return ["왼쪽 앞", "앞쪽 중앙", "오른쪽 앞", "왼쪽 중간", "중앙", "오른쪽 중간",
                    "왼쪽 뒤", "뒤쪽 중앙", "오른쪽 뒤"][best.key]
        }
        var lines: [String] = []
        if let area = region(.tap, count: taps) { lines.append("주로 \(area)에서 탭합니다.") }
        if let area = region(.resting, count: rests) { lines.append("\(area)에 손가락을 자주 얹습니다.") }
        if let pair = commonPair {
            if abs(pair.support.x - pair.tap.x) > 0.10 {
                let side = pair.support.x < pair.tap.x ? "왼쪽" : "오른쪽"
                lines.append("두 손가락 사용 시 탭 위치의 " + side + "에 다른 손가락을 얹는 편입니다.")
            } else {
                lines.append("한 손가락을 얹은 채 탭하는 패턴이 반복됩니다.")
            }
        } else if taps >= 10 && anchors >= 3 {
            lines.append("탭의 \(anchors * 100 / taps)%는 다른 손가락을 얹은 채 했습니다.")
        }
        if lines.isEmpty {
            return total < 10 ? "접촉 기록이 더 쌓이면 사용 패턴을 추정합니다." : "한 곳에 집중된 접촉 패턴이 뚜렷하지 않습니다."
        }
        return lines.joined(separator: " ")
    }

    package func overlap(_ profile: TapProfile) -> Int {
        let config = profile.config
        return samples.lazy.filter { $0.kind == .tap && config.excludes($0.point) }.count
    }

    package func candidates(for profile: TapProfile, near incident: GripAnalysis? = nil,
                            goal: TapEvidence.Goal? = nil, edgeFilter: GripEdge? = nil) -> [Change] {
        guard hasEnoughData else { return [] }
        let current = profile.config
        var changes: [Change] = []
        for edge in GripEdge.allCases where edgeFilter == nil || edge == edgeFilter {
            for delta in [1, -1] {
                if let goal, (delta > 0) != (goal == .accidental) { continue }
                let next = profile[edge] + delta
                guard edge.range.contains(next) else { continue }
                var proposed = profile
                proposed[edge] = next
                let config = proposed.config
                let required: Kind = delta > 0 ? .resting : .excluded
                let nearby = incident?.samples.lazy.filter {
                    $0.reliable && $0.kind == required && current.excludes($0.point) != config.excludes($0.point)
                }.count ?? 0
                guard incident == nil || nearby > 0 else { continue }
                var count = 0
                for sample in samples where current.excludes(sample.point) != config.excludes(sample.point) {
                    // Never hide a posted tap or expose a resting point in a suggestion.
                    if sample.kind != required {
                        count = 0
                        break
                    }
                    if sample.reliable { count += 1 }
                }
                guard count >= 3 else { continue }
                let evidence = delta > 0 ? "오래 얹은 접촉" : "제외된 짧은 접촉"
                changes.append(Change(edge: edge, next: next, count: count, nearbyCount: nearby,
                                      reason: "\(edge.title) \(profile[edge]) → \(next)% · \(evidence) \(count)건"))
            }
        }
        return changes.sorted { $0.nearbyCount == $1.nearbyCount ? $0.count > $1.count : $0.nearbyCount > $1.nearbyCount }
    }
}
