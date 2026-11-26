import CoreFoundation
import Foundation

struct UsageSnapshot: Sendable {
    let limitLines: [String]
    let tokenLines: [String]
}

enum UsageReader {
    private static let days: TimeInterval = 14 * 24 * 60 * 60
    private static let quotaFreshness: TimeInterval = 900
    private static let maximumFiles = 24
    private static let maximumFileBytes = 384 * 1024

    private struct Clock {
        let now: Date
        let fractional = ISO8601DateFormatter()
        let plain = ISO8601DateFormatter()

        init(now: Date) {
            self.now = now
            fractional.formatOptions.insert(.withFractionalSeconds)
        }

        func parse(_ value: Any?) -> Date? {
            guard let text = value as? String else { return nil }
            return fractional.date(from: text) ?? plain.date(from: text)
        }

        func isFresh(_ date: Date, maxAge: TimeInterval) -> Bool {
            let age = now.timeIntervalSince(date)
            return age >= -30 && age <= maxAge
        }
    }

    private struct Quota {
        let label: String
        let remaining: Int
        let observed: Date
        let windowMinutes: Int
    }

    private struct Usage {
        var model: String
        var tokens: Int64
    }

    private struct CodexFile {
        let id: String
        var usage: [String: Int64]
        var quotas: [Quota]
    }

    private struct LogFile {
        let url: URL
        let modified: Date
        let length: UInt64
    }

    static func read() -> UsageSnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let environment = ProcessInfo.processInfo.environment
        let codex = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let claude = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let feed = environment["AISCREEN_QUOTAS_FILE"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0).resolvingSymlinksInPath()
        }
        return read(home: home, codexHome: codex, claudeHome: claude, quotaFeed: feed, now: Date())
    }

    static func read(home: URL, codexHome: URL? = nil, claudeHome: URL? = nil,
                     quotaFeed: URL? = nil, now: Date) -> UsageSnapshot {
        let clock = Clock(now: now)
        let codex = (codexHome ?? home.appendingPathComponent(".codex")).appendingPathComponent("sessions")
        let claude = (claudeHome ?? home.appendingPathComponent(".claude")).appendingPathComponent("projects")
        let feed = quotaFeed ?? home.appendingPathComponent("work/agent-export/serve/subscriber-quotas.json")
        var totals = [String: Int64]()
        var latestQuotas = [String: Quota]()
        var sessions = Set<String>()
        for file in recentLogs(at: codex, clock: clock) {
            guard let scan = readCodex(file, clock: clock), sessions.insert(scan.id).inserted else { continue }
            for (model, count) in scan.usage { add(count, model: model, to: &totals) }
            for quota in scan.quotas { record(quota, in: &latestQuotas) }
        }

        var messages = [String: Usage]()
        for file in recentLogs(at: claude, clock: clock) {
            guard let tail = tail(of: file) else { continue }
            for line in tail.split(separator: 10) {
                guard let event = object(line), event["type"] as? String == "assistant",
                      let date = clock.parse(event["timestamp"]), clock.isFresh(date, maxAge: days),
                      let message = event["message"] as? [String: Any],
                      let id = message["id"] as? String, !id.isEmpty, id.count <= 256,
                      let usage = message["usage"] as? [String: Any] else { continue }
                let fields = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
                let tokens = sum(fields.compactMap { integer(usage[$0]) })
                guard tokens > (messages[id]?.tokens ?? 0) else { continue }
                messages[id] = Usage(model: modelName(message["model"], claude: true), tokens: tokens)
            }
        }
        for usage in messages.values { add(usage.tokens, model: usage.model, to: &totals) }

        for quota in readQuotas(feed, clock: clock) { record(quota, in: &latestQuotas) }
        let quotaLines = latestQuotas.values.sorted {
            if $0.label.prefix(5) != $1.label.prefix(5) { return $0.label < $1.label }
            if $0.windowMinutes != $1.windowMinutes { return $0.windowMinutes < $1.windowMinutes }
            return $0.label < $1.label
        }.map { "\($0.label)  \($0.remaining)% left" }

        let leaders = totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        let tokenLines = totals.isEmpty ? [] :
            ["Recent tokens  \(compact(sum(totals.values)))"] +
            leaders.prefix(4).map { "\($0.key)  \(compact($0.value))" }
        return UsageSnapshot(limitLines: displayLines(quotaLines), tokenLines: displayLines(tokenLines))
    }

    private static func recentLogs(at directory: URL, clock: Clock) -> [LogFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        guard let iterator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var matches: [LogFile] = []
        for case let url as URL in iterator.prefix(30_000) where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let date = values.contentModificationDate, clock.isFresh(date, maxAge: days),
                  let size = values.fileSize, size > 0 else { continue }
            matches.append(LogFile(url: url, modified: date, length: UInt64(size)))
        }
        return Array(matches.sorted {
            $0.modified == $1.modified ? $0.url.path < $1.url.path : $0.modified > $1.modified
        }.prefix(maximumFiles))
    }

    private static func tail(of file: LogFile) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
        defer { try? handle.close() }
        if file.length <= maximumFileBytes { return try? handle.read(upToCount: maximumFileBytes) }
        do {
            try handle.seek(toOffset: file.length - UInt64(maximumFileBytes) - 1)
            guard let data = try handle.read(upToCount: maximumFileBytes + 1),
                  let firstLine = data.firstIndex(of: 10) else { return nil }
            return data.suffix(from: data.index(after: firstLine))
        } catch { return nil }
    }

    private static func readCodex(_ file: LogFile, clock: Clock) -> CodexFile? {
        guard let tail = tail(of: file) else { return nil }
        var output = CodexFile(id: file.url.lastPathComponent, usage: [:], quotas: [])
        if let handle = try? FileHandle(forReadingFrom: file.url) {
            defer { try? handle.close() }
            if let bytes = try? handle.read(upToCount: 32 * 1024) {
                for line in bytes.split(separator: 10).prefix(4) {
                    guard let event = object(line), event["type"] as? String == "session_meta",
                          let payload = event["payload"] as? [String: Any],
                          let id = (payload["session_id"] ?? payload["id"]) as? String,
                          !id.isEmpty, id.count <= 256 else { continue }
                    output = CodexFile(id: id, usage: [:], quotas: [])
                    break
                }
            }
        }

        var model = "Codex other"
        // The initial sample of a truncated log is a baseline. It can include older work.
        var previous: Int64? = file.length > maximumFileBytes ? nil : 0
        var quotas = [String: Quota]()
        for line in tail.split(separator: 10) {
            guard let event = object(line), let payload = event["payload"] as? [String: Any] else { continue }
            if event["type"] as? String == "turn_context", payload["model"] != nil {
                model = modelName(payload["model"], claude: false)
            }
            guard event["type"] as? String == "event_msg", payload["type"] as? String == "token_count",
                  let date = clock.parse(event["timestamp"]) else { continue }
            if let info = payload["info"] as? [String: Any],
               let usage = info["total_token_usage"] as? [String: Any],
               let total = integer(usage["total_tokens"]) {
                if let previous, total > previous, clock.isFresh(date, maxAge: days) {
                    add(total - previous, model: model, to: &output.usage)
                }
                previous = max(previous ?? 0, total)
            }
            guard clock.isFresh(date, maxAge: quotaFreshness),
                  let limits = payload["rate_limits"] as? [String: Any] else { continue }
            let group = limits["limit_id"] as? String
            guard group == nil || group == "codex" else { continue }
            for key in ["primary", "secondary"] {
                guard let window = limits[key] as? [String: Any],
                      let minutes = integer(window["window_minutes"]), (1...525_600).contains(minutes),
                      let used = decimal(window["used_percent"]), (0...100).contains(used),
                      let resetsAt = integer(window["resets_at"]), Date(timeIntervalSince1970: Double(resetsAt)) > clock.now
                else { continue }
                let last = Quota(label: "Codex " + durationLabel(Int(minutes)),
                                 remaining: Int((100 - used).rounded(.down)), observed: date, windowMinutes: Int(minutes))
                record(last, in: &quotas)
            }
        }
        output.quotas = Array(quotas.values)
        return output
    }

    private static func readQuotas(_ path: URL, clock: Clock) -> [Quota] {
        guard let values = try? path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...64 * 1024).contains(size),
              let bytes = try? Data(contentsOf: path), let feed = object(bytes),
              integer(feed["schemaVersion"]) == 1,
              let generated = clock.parse(feed["generatedAt"]),
              let expiry = integer(feed["staleAfterSeconds"]), expiry > 0,
              clock.isFresh(generated, maxAge: min(90, Double(expiry))),
              let providers = feed["quotas"] as? [String: Any] else { return [] }

        var results: [Quota] = []
        for name in ["claude", "chatgpt"] {
            guard let source = providers[name] as? [String: Any], source["available"] as? Bool == true,
                  let fetched = clock.parse(source["fetchedAt"]), clock.isFresh(fetched, maxAge: quotaFreshness),
                  fetched <= generated.addingTimeInterval(30),
                  let windows = source["windows"] as? [[String: Any]] else { continue }
            if name == "chatgpt" {
                // The feed also supports account-level ChatGPT entries, which aren't Codex quotas.
                guard let origin = source["source"] as? String, origin.lowercased().contains("codex") else { continue }
            }
            for window in windows.prefix(8) {
                guard let label = window["label"] as? String,
                      let minutes = windowLength(label),
                      let remaining = integer(window["remaining"]), (0...100).contains(remaining),
                      let reset = clock.parse(window["resetsAt"]), reset > clock.now else { continue }
                let provider = name == "chatgpt" ? "Codex" : label.localizedCaseInsensitiveContains("fable") ? "Fable" : "Claude"
                results.append(Quota(label: provider + " " + durationLabel(minutes), remaining: Int(remaining),
                                     observed: fetched, windowMinutes: minutes))
            }
        }
        return results
    }

    private static func windowLength(_ label: String) -> Int? {
        let value = label.lowercased().replacingOccurrences(of: "-", with: " ")
        if let duration = value.range(of: #"\b[1-9][0-9]{0,5}\s*(?:weeks?|w|days?|d|hours?|hrs?|h|minutes?|mins?|m)\b"#,
                                      options: .regularExpression) {
            let reported = value[duration]
            if let amount = Int(reported.prefix(while: \.isNumber)),
               let unit = reported.drop(while: { $0.isNumber || $0.isWhitespace }).first {
                let scale = unit == "w" ? 10_080 : unit == "d" ? 1440 : unit == "h" ? 60 : 1
                let minutes = amount * scale
                return (1...525_600).contains(minutes) ? minutes : nil
            }
        }
        if value.range(of: #"\b(?:weekly|week)\b"#, options: .regularExpression) != nil { return 10_080 }
        if value.range(of: #"\b(?:daily|day)\b"#, options: .regularExpression) != nil { return 1440 }
        return nil
    }

    private static func durationLabel(_ minutes: Int) -> String {
        if minutes == 10_080 { return "weekly" }
        if minutes == 1440 { return "daily" }
        if minutes % 10_080 == 0 { return "\(minutes / 10_080)w" }
        if minutes % 1440 == 0 { return "\(minutes / 1440)d" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    private static func record(_ quota: Quota, in result: inout [String: Quota]) {
        if result[quota.label]?.observed ?? .distantPast < quota.observed {
            result[quota.label] = quota
        }
    }

    private static func modelName(_ raw: Any?, claude: Bool) -> String {
        let fallback = claude ? "Claude other" : "Codex other"
        guard let source = raw as? String, source.utf8.count <= 128 else { return fallback }
        let value = source.lowercased()
        if claude {
            guard value.hasPrefix("claude-"),
                  let tier = ["sonnet", "opus", "haiku", "fable"].first(where: {
                      value.split(separator: "-").contains(Substring($0))
                  }) else { return fallback }
            return "Claude \(tier.capitalized)" + (version(in: value).map { " \($0)" } ?? "")
        }
        if value.hasPrefix("gpt-"), let number = version(in: String(value.dropFirst(4))) {
            let tier = ["astra", "sol", "codex", "mini", "nano", "pro", "spark"].first {
                value.split(separator: "-").contains(Substring($0))
            }
            return "GPT-\(number)" + (tier.map { " \($0.capitalized)" } ?? "")
        }
        for label in ["o1", "o3", "o4"] where value == label || value.hasPrefix(label + "-") {
            return value.split(separator: "-").contains("mini") ? label + " mini" : label
        }
        return fallback
    }

    private static func version(in value: String) -> String? {
        guard let range = value.range(of: #"(?<![0-9])[0-9]{1,2}(?:[.-][0-9]{1,2})?(?![0-9])"#,
                                      options: .regularExpression) else { return nil }
        return String(value[range]).replacingOccurrences(of: "-", with: ".")
    }

    private static func object(_ bytes: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
    }

    private static func decimal(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let number = decimal(value), number >= 0, number < Double(Int64.max),
              number.rounded(.towardZero) == number else { return nil }
        return Int64(number)
    }

    private static func sum<S: Sequence>(_ values: S) -> Int64 where S.Element == Int64 {
        values.reduce(0) { current, next in
            let (total, overflow) = current.addingReportingOverflow(next)
            return overflow ? Int64.max : total
        }
    }

    private static func add(_ count: Int64, model: String, to values: inout [String: Int64]) {
        guard count > 0 else { return }
        values[model] = sum([values[model, default: 0], count])
    }

    private static func compact(_ value: Int64) -> String {
        for (unit, scale) in [("T", 1.0e12), ("B", 1.0e9), ("M", 1.0e6), ("k", 1.0e3)] {
            guard Double(value) >= scale else { continue }
            let amount = Double(value) / scale
            let format = amount < 10 ? "%.1f" : "%.0f"
            let text = String(format: format, locale: Locale(identifier: "en_US_POSIX"), amount)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
        }
        return String(value)
    }

    private static func displayLines(_ lines: [String]) -> [String] {
        lines.prefix(5).map { String($0.prefix(33)) }
    }
}
