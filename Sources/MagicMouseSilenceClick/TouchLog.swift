import Foundation
import MagicMouseCore

/// One local summary per contact. No disk I/O on the touch or click queues.
final class TouchLog: @unchecked Sendable {
    static let shared = TouchLog()
    let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MagicMouseSilenceClick", isDirectory: true)
    var isEnabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "disableTouchLog") }
        set { UserDefaults.standard.set(!newValue, forKey: "disableTouchLog") }
    }
    private let queue = DispatchQueue(label: "MagicMouseSilenceClick.logging", qos: .utility)
    private let cleanup: DispatchSourceTimer
    private let formatter = ISO8601DateFormatter()
    private let fileManager = FileManager.default
    private var lastHour: Int?
    private var handle: FileHandle?

    private init() {
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        cleanup = DispatchSource.makeTimerSource(queue: queue)
        cleanup.schedule(deadline: .now(), repeating: 300, leeway: .seconds(10))
        cleanup.setEventHandler { [weak self] in self?.prune() }
        cleanup.resume()
    }

    func record(_ contact: TapRecognizer.ContactReport) {
        guard isEnabled else { return }
        let now = Date()
        queue.async {
            let metrics = String(
                format: "durationMs=%.0f surface=(%.3f,%.3f) travelMM=%.2f cursorDelta=%.1f peakZ=%.3f",
                contact.duration * 1000, contact.position.x, contact.position.y,
                contact.travelMM, Double(contact.cursorTravel), contact.peakZ
            )
            let name = contact.appName.components(separatedBy: .controlCharacters).joined(separator: " ")
            self.append("app=[\(name)] result=\(contact.result) anchored=\(contact.anchored) \(metrics)", at: now)
        }
    }

    func clickFailed(_ reason: String) {
        guard isEnabled else { return }
        let now = Date()
        queue.async { self.append("clickFailed=\(reason)", at: now) }
    }

    private func append(_ message: String, at date: Date) {
        let hour = Int(date.timeIntervalSince1970 / 3600)
        do {
            let url = directory.appendingPathComponent("touch-\(hour).log")
            if lastHour != hour || handle == nil || !fileManager.fileExists(atPath: url.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
                if !fileManager.fileExists(atPath: url.path) {
                    try Data().write(to: url, options: .withoutOverwriting)
                    try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
                handle = try FileHandle(forWritingTo: url)
                try handle?.seekToEnd()
                lastHour = hour
                prune()
            }
            formatter.timeZone = .current
            let line = "\(formatter.string(from: date)) \(message)\n"
            try handle?.write(contentsOf: Data(line.utf8))
        } catch {
            handle = nil
            NSLog("Touch log write failed (error %ld)", (error as NSError).code)
        }
    }

    // Only the hour straddling the cutoff needs a partial rewrite.
    private func prune() {
        let cutoff = Date().addingTimeInterval(-86400)
        let boundary = Int(cutoff.timeIntervalSince1970 / 3600)
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "log" {
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("touch-"), let hour = Int(name.dropFirst(6)), hour <= boundary else { continue }
            do {
                if hour < boundary {
                    try fileManager.removeItem(at: url)
                    continue
                }
                let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                let recent = lines.drop { line in
                    guard let stamp = line.split(separator: " ", maxSplits: 1).first,
                          let date = formatter.date(from: String(stamp)) else { return true }
                    return date < cutoff
                }
                if recent.isEmpty {
                    try fileManager.removeItem(at: url)
                } else if recent.count != lines.count {
                    try (recent.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                    try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
            } catch {
                NSLog("Touch log cleanup failed (error %ld)", (error as NSError).code)
            }
        }
    }
}
