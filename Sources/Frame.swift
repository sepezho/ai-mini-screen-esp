import Foundation

struct ScreenFrame {
    let title: String
    let status: String
    let detail: String
    let footer: String
    let color: Int
    let mascot: Bool
    let agents: AgentPage
    let showSubagents: Bool

    private func field(_ value: String, limit: Int) -> String {
        String(value.unicodeScalars.map {
            (32...126).contains($0.value) && $0.value != 124 ? Character($0) : "?"
        }.prefix(limit))
    }

    private var isRoster: Bool { title == "Agent roster" || title == "Compact roster" }

    private func descriptionFields(version: String) -> [String] {
        let v3 = version == "AI3"
        let legacyTitle = !v3 && title == "Compact roster" ? "Agent roster" : title
        let isUsage = title == "Limits" || title == "Token usage"
        let compatibleDetail = !v3 && isUsage ? detail.replacingOccurrences(of: "~", with: " ") : detail
        return [field(legacyTitle, limit: 24), field(status, limit: 24),
                field(compatibleDetail, limit: v3 ? 180 : 104),
                field(footer, limit: 36)]
    }

    var event: String {
        let subagents = [String(agents.claudeSubagents), String(agents.openAISubagents), showSubagents ? "1" : "0"]
        return rosterEvent(version: "AI3", extra: subagents)
    }

    var rosterEventV2: String { rosterEvent(version: "AI2", extra: []) }

    private func rosterEvent(version: String, extra: [String]) -> String {
        let metadata = [String(agents.claude), String(agents.openAI), String(agents.page), String(agents.pages)]
        let rows = agents.rows.map { row in
            let number = row.number < 10 ? "0\(row.number)" : String(row.number)
            return "\(row.provider.wireCode)\(number):\(field(row.caption, limit: 24))"
        }
        return ([version, String(color), mascot && (version == "AI3" || title != "Compact roster") ? "1" : "0"] + descriptionFields(version: version) + metadata + extra + rows)
            .joined(separator: "|") + "\n"
    }

    var legacyEvent: String {
        let fields = isRoster ?
            [field(agents.rows.first?.provider.rawValue ?? "Agent activity", limit: 24),
             field(agents.rows.first?.caption ?? "Idle", limit: 24), "", field(footer, limit: 36)] : descriptionFields(version: "AI1")
        return (["AI1", String(color), "0"] + fields).joined(separator: "|") + "\n"
    }

    var serial: String {
        func line(_ id: String, _ x: Int, _ y: Int, _ size: Int, _ color: Int, _ value: String) -> String {
            "T:\(id):\(x):\(y):\(size):\(color):\(value)"
        }
        var lines = ["FRM ai-screen", "R:edge:4:4:232:232:8", line("title", 16, 32, 2, 1, title),
                     line("status", 16, 81, 2, color, String(status.prefix(17))),
                     line("footer", 16, 211, 1, 8, footer)]
        let text = isRoster ?
            agents.rows.map { "\($0.provider.rawValue) \($0.number)  \($0.caption)" } :
            stride(from: 0, to: detail.count, by: 34).prefix(4).map {
                field(String(detail.dropFirst($0)), limit: 34)
            }
        for (index, value) in text.enumerated() {
            lines.append(line("detail\(index)", 16, 109 + index * 20, 1, 1, field(value, limit: 34)))
        }
        return (lines + ["END", ""]).joined(separator: "\n")
    }
}
