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
    static let retentionChoices = [1, 3, 7, 14]
    static let defaultRetentionDays = 7
    var retentionDays: Int {
        get {
            let days = UserDefaults.standard.integer(forKey: "touchLogRetentionDays")
            return Self.retentionChoices.contains(days) ? days : Self.defaultRetentionDays
        }
        set {
            guard Self.retentionChoices.contains(newValue) else { return }
            UserDefaults.standard.set(newValue, forKey: "touchLogRetentionDays")
            queue.async { self.prune() }
        }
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
        queue.async {
            do {
                try TouchLogFiles.removeLegacy(in: self.directory)
            } catch {
                NSLog("Legacy touch log cleanup failed (error %ld)", (error as NSError).code)
            }
        }
        cleanup.resume()
    }

    func record(_ contact: TapRecognizer.ContactReport, at now: Date = Date(),
                queueDelay: TimeInterval? = nil, failure: String? = nil, dispatchDrift: CGFloat? = nil) {
        guard isEnabled else { return }
        queue.async {
            self.append(contact.logLine(queueDelay: queueDelay, failure: failure, dispatchDrift: dispatchDrift), at: now)
        }
    }

    private func append(_ message: String, at date: Date) {
        let hour = Int(date.timeIntervalSince1970 / 3600)
        do {
            let url = directory.appendingPathComponent(TouchLogFiles.name(hour: hour))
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
        let cutoff = Date().addingTimeInterval(-86400 * Double(retentionDays))
        let boundary = Int(cutoff.timeIntervalSince1970 / 3600)
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "log" {
            guard let hour = TouchLogFiles.hour(of: url), hour <= boundary else { continue }
            do {
                if hour < boundary {
                    try fileManager.removeItem(at: url)
                    continue
                }
                let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                // Click reports arrive after posting and can be slightly out of timestamp order.
                let recent = lines.filter { line in
                    guard let stamp = line.split(separator: " ", maxSplits: 1).first,
                          let date = formatter.date(from: String(stamp)) else { return false }
                    return date >= cutoff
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

extension TouchLog {
    func evidence(profile: TapProfile, goal: TapEvidence.Goal, incident: TapIncident, since: Date) async -> TapAnalysis {
        await scan(profile: profile, since: since, initial: TapAnalysis(profile: profile, goal: goal, incident: incident)) {
            $0.record($1, at: $2)
        }
    }

    func grip(profile: TapProfile, since: Date) async -> GripAnalysis {
        let config = profile.config
        return await scan(profile: profile, since: since, initial: GripAnalysis()) { analysis, line, _ in
            analysis.record(line, config: config)
        }
    }

    private func scan<Result: Sendable>(profile: TapProfile, since: Date, initial: Result,
            record: @escaping @Sendable (inout Result, String, Date) -> Void) async -> Result {
        let directory = directory
        let hours = retentionDays * 24
        return await Task.detached(priority: .utility) {
            var evidence = initial
            let filter = ContactLogFilter(profile: profile)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let now = Date()
            let cutoff = max(since, now.addingTimeInterval(-3600 * Double(hours)))
            let hour = Int(now.timeIntervalSince1970 / 3600)
            var remaining = 50_000
            for offset in 0...hours {
                if hour - offset < Int(cutoff.timeIntervalSince1970 / 3600) { break }
                let url = directory.appendingPathComponent(TouchLogFiles.name(hour: hour - offset))
                guard let file = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? file.close() }
                guard let end = try? file.seekToEnd() else { continue }
                let length = min(end, 8 * 1024 * 1024)
                guard (try? file.seek(toOffset: end - length)) != nil,
                      let data = try? file.read(upToCount: Int(length)) else { continue }
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
                for line in lines.dropFirst(end > length ? 1 : 0).reversed() {
                    guard let stamp = line.prefix(40).split(separator: " ").first,
                          let date = formatter.date(from: String(stamp)),
                          date >= cutoff, date <= now else { continue }
                    let entry = String(line)
                    if filter.accepts(entry) { record(&evidence, entry, date) }
                    remaining -= 1
                    if remaining == 0 { return evidence }
                }
            }
            return evidence
        }.value
    }
}
