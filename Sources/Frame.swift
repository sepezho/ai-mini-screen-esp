import Foundation

struct ScreenFrame {
    let title: String
    let status: String
    let detail: String
    let footer: String
    let color: Int
    let mascot: Bool
    let phase: Int

    var event: String {
        func field(_ value: String, limit: Int) -> String {
            String(value.unicodeScalars.map {
                (32...126).contains($0.value) && $0.value != 124 ? Character($0) : "?"
            }.prefix(limit))
        }
        return ["AI1", String(color), mascot ? "1" : "0", field(title, limit: 24),
                field(status, limit: 24), field(detail, limit: 104), field(footer, limit: 36)]
            .joined(separator: "|") + "\n"
    }

    var serial: String {
        func line(_ id: String, _ x: Int, _ y: Int, _ size: Int, _ color: Int, _ value: String) -> String {
            "T:\(id):\(x):\(y):\(size):\(color):\(value)"
        }
        var lines = ["FRM ai-screen", "R:edge:4:4:232:232:8", line("title", 16, 32, 2, 1, title), line("status", 16, 81, 2, color, status),
                     line("footer", 16, 211, 1, 8, footer)]
        let clean = String(detail.unicodeScalars.map { (32...126).contains($0.value) ? Character($0) : "?" }.prefix(104))
        let width = mascot ? 22 : 34
        for index in stride(from: 0, to: clean.count, by: width) {
            let row = index / width
            lines.append(line("detail\(row)", 16, 116 + row * 15, 1, 1,
                              String(clean.dropFirst(index).prefix(width))))
        }
        if mascot {
            let y = 135 + (phase % 2) * 5
            lines.append("R:pet:164:\(y):49:35:\(color)")
            lines.append(line("face", 171, y + 10, 2, color, phase % 5 == 4 ? "-_-" : "^_^"))
        }
        return (lines + ["END", ""]).joined(separator: "\n")
    }
}
