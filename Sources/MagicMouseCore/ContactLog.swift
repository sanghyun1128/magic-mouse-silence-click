import Foundation

extension TapRecognizerConfig {
    // Stable field order and units. Old v2 entries predate this field.
    var logSettings: String {
        String(format: "minMs:%.0f,maxMs:%.0f,travelMM:%.1f,cursorPt:%.0f,scrollMs:%.0f,physicalMs:%.0f,gestureMs:%.0f,leftPct:%.0f,rightPct:%.0f,rearPct:%.0f",
               minTapDuration * 1000, maxTapDuration * 1000, maxTapTravelMM, Double(maxCursorTravelPx),
               scrollCooldownSeconds * 1000, physicalClickCooldownSeconds * 1000, multiFingerCooldownSeconds * 1000,
               edgeExclusionX * 100, (rightEdgeExclusionX ?? edgeExclusionX) * 100, rearPalmExclusionY * 100)
    }
}

/// Match on the recorded limits as well as the time of the last change.
/// Earlier v2 files have no settings field and are filtered by time alone.
package struct ContactLogFilter: Sendable {
    private let settings: String

    package init(profile: TapProfile) {
        settings = profile.config.logSettings
    }

    package func accepts(_ line: String) -> Bool {
        guard let delimiter = line.range(of: "] result=", options: .backwards) else { return false }
        let fields = line[delimiter.upperBound...]
        guard let key = fields.range(of: " settings=") else { return true }
        return fields[key.upperBound...].prefix(while: { $0 != " " }) == settings
    }
}

extension TapRecognizer.ContactReport {
    // Evaluate without rounding measurements to the precision used for display.
    // A local threshold crossing is not a replay of the entire gesture.
    private func fails(_ option: TapOption, shift: Int = 0) -> Bool {
        let delta = Double(shift * option.spec.step)
        switch option {
        case .minimum: return duration < config.minTapDuration + delta / 1000
        case .maximum: return duration > config.maxTapDuration + delta / 1000
        case .travel: return travelMM > (shift == 0 ? config.maxTapTravelMM : Float((Double(config.maxTapTravelMM * 10).rounded() + delta) / 10))
        case .cursor: return cursorTravel > config.maxCursorTravelPx + delta
        case .scroll: return sinceScroll <= config.scrollCooldownSeconds + delta / 1000
        case .physical: return sincePhysical <= config.physicalClickCooldownSeconds + delta / 1000
        case .gesture: return sinceGesture <= config.multiFingerCooldownSeconds + delta / 1000
        }
    }

    private var diagnostics: String {
        let margins = config.sideMargins(at: position.y)
        let geometry = String(format: "edgeDeltaPct=(%.4f,%.4f,%.4f) pathMM=%.3f peakMMps=%.2f",
                              (position.x - margins.left) * 100, (1 - margins.right - position.x) * 100,
                              (position.y - config.rearPalmExclusionY) * 100, pathMM, peakSpeed)
        let failed = TapOption.allCases.filter { fails($0) }
        let limits = failed.map(\.rawValue).joined(separator: ",")
        let crossings = TapOption.allCases.filter { option in
            let failedNow = failed.contains(option)
            let shift = option.lowerBound == failedNow ? -1 : 1
            return fails(option, shift: shift) != failedNow
        }.map(\.rawValue).joined(separator: ",")
        let guards = fixedBlocks.joined(separator: ",")
        return "settings=\(config.logSettings) \(geometry) failedLimits=\(limits.isEmpty ? "none" : limits) " +
               "stepCrossings=\(crossings.isEmpty ? "none" : crossings) fixedBlocks=\(guards.isEmpty ? "none" : guards)"
    }

    /// Keep formatting off the recognizer and synthetic click queues.
    package func logLine(queueDelay: TimeInterval? = nil, failure: String? = nil, dispatchDrift: CGFloat? = nil) -> String {
        let metrics = String(
            format: "durationMs=%.3f surface=(%.6f,%.6f) travelMM=%.4f cursorDelta=%.3f peakZ=%.3f",
            duration * 1000, position.x, position.y,
            travelMM, Double(cursorTravel), peakZ
        )
        func interval(_ seconds: TimeInterval) -> String {
            (0...1).contains(seconds) ? String(format: "%.3f", seconds * 1000) : "-1"
        }
        let gaps = "sinceScrollMs=\(interval(sinceScroll)) sincePhysicalMs=\(interval(sincePhysical)) sinceGestureMs=\(interval(sinceGesture))"
        let details = String(
            format: "endSurface=(%.3f,%.3f) frames=%d maxGapMs=%.2f peakContacts=%d majorMM=%.2f liftMMps=%.2f",
            endPosition.x, endPosition.y, frames, maxFrameGap * 1000,
            peakContacts, peakMajorAxis, liftoffSpeed
        )
        let steady = String(format: "steadyStartMs=%.1f", steadyStartDuration * 1000)
        var outcome = "fixedBlock=\(fixedBlocks.first ?? "none")"
        if let anchorPosition, let anchorAge {
            outcome += String(format: " anchorAgeMs=%.1f anchorDriftMM=%.3f", anchorAge * 1000, anchorDriftMM)
            outcome += String(format: " anchorSurface=(%.3f,%.3f)", anchorPosition.x, anchorPosition.y)
        }
        if let dispatchDrift {
            outcome += String(format: " dispatchDriftPt=%.3f", Double(dispatchDrift))
        }
        if let queueDelay {
            outcome += String(format: " queueDelayMs=%.2f", queueDelay * 1000)
            outcome += failure.map { " clickFailed=\($0)" } ?? " clickPosted=1"
        }
        let name = appName.components(separatedBy: .controlCharacters).joined(separator: " ")
        return "app=[\(name)] result=\(result) anchored=\(anchored) \(metrics) \(gaps) \(details) \(steady) \(diagnostics) \(outcome)"
    }
}

package enum TouchLogFiles {
    package static func name(hour: Int) -> String { "touch-v2-\(hour).log" }

    package static func hour(of url: URL, legacy: Bool = false) -> Int? {
        let prefix = legacy ? "touch-" : "touch-v2-"
        let file = url.lastPathComponent
        guard file.hasPrefix(prefix), file.hasSuffix(".log"),
              let hour = Int(file.dropFirst(prefix.count).dropLast(4)), hour >= 0,
              file == "\(prefix)\(hour).log",
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return hour
    }

    // The new writer never creates a v1 file. Retrying after an interrupted
    // migration therefore cannot delete a new log or an unrelated file.
    package static func removeLegacy(in directory: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path),
              try manager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else { return }
        for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where hour(of: url, legacy: true) != nil {
            try manager.removeItem(at: url)
        }
    }
}
