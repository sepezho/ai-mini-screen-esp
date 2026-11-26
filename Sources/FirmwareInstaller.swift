import Foundation

struct BoardProfile: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    let fqbn: String
    let buildFlags: String
    let chip: String
    let controller: String
    let source: String

    var dimensions: String { "\(width) × \(height)" }

    static let supported: [BoardProfile] = {
        guard let url = Bundle.main.url(forResource: "boards", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let profiles = try? JSONDecoder().decode([BoardProfile].self, from: data) else { return [] }
        return profiles
    }()
}

enum FirmwareInstaller {

    private static func run(_ cli: String, arguments: [String]) throws -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let log = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return nil }
        let lines = String(decoding: log, as: UTF8.self).split(whereSeparator: \.isNewline)
        return lines.suffix(4).joined(separator: "\n")
    }

    static func upload(port: String, board: BoardProfile, isOriginalDevice: () -> Bool) -> String {
        let paths = ["/opt/homebrew/bin/arduino-cli", "/usr/local/bin/arduino-cli"]
        guard let cli = paths.first(where: FileManager.default.isExecutableFile(atPath:)),
              let sketch = Bundle.main.resourceURL?.appendingPathComponent("AIScreen") else {
            return "Install Arduino CLI and the ESP32 core and libraries listed in the README."
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temporary) }
            var compile = ["compile", "--fqbn", board.fqbn, "--output-dir", temporary.path]
            if !board.buildFlags.isEmpty {
                compile += ["--build-property", "compiler.cpp.extra_flags=\(board.buildFlags)"]
            }
            if let error = try run(cli, arguments: compile + [sketch.path]) {
                return "Firmware build failed. " + error
            }
            guard isOriginalDevice() else { return "The selected device disconnected. Reconnect it and confirm again." }
            if let error = try run(cli, arguments: ["upload", "--fqbn", board.fqbn, "--port", port,
                                                    "--input-dir", temporary.path, sketch.path]) {
                return "Firmware upload failed. " + error
            }
            return "Firmware installed. Waiting for USB reconnect."
        } catch { return "Firmware installer could not start. \(error.localizedDescription)" }
    }
}
