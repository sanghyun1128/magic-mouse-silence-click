import Foundation

extension TapRecognizer.ContactReport {
    /// Keep formatting off the recognizer and synthetic click queues.
    package func logLine(queueDelay: TimeInterval? = nil, failure: String? = nil) -> String {
        let metrics = String(
            format: "durationMs=%.3f surface=(%.3f,%.3f) travelMM=%.4f cursorDelta=%.3f peakZ=%.3f",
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
        var outcome = "fixedBlock=\(fixedBlock ?? "none")"
        if let queueDelay {
            outcome += String(format: " queueDelayMs=%.2f", queueDelay * 1000)
            outcome += failure.map { " clickFailed=\($0)" } ?? " clickPosted=1"
        }
        let name = appName.components(separatedBy: .controlCharacters).joined(separator: " ")
        return "app=[\(name)] result=\(result) anchored=\(anchored) \(metrics) \(gaps) \(details) \(outcome)"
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
