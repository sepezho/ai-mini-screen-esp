import Foundation

enum FirmwareInstaller {
    private static let board = "esp32:esp32:esp32c6:CDCOnBoot=cdc"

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

    static func upload(port: String, isOriginalDevice: () -> Bool) -> String {
        let paths = ["/opt/homebrew/bin/arduino-cli", "/usr/local/bin/arduino-cli"]
        guard let cli = paths.first(where: FileManager.default.isExecutableFile(atPath:)),
              let sketch = Bundle.main.resourceURL?.appendingPathComponent("AIScreen") else {
            return "Install Arduino CLI and the ESP32 core and libraries listed in the README."
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temporary) }
            if let error = try run(cli, arguments: ["compile", "--fqbn", board, "--output-dir", temporary.path, sketch.path]) {
                return "Firmware build failed. " + error
            }
            guard isOriginalDevice() else { return "The selected device disconnected. Reconnect it and confirm again." }
            if let error = try run(cli, arguments: ["upload", "--fqbn", board, "--port", port,
                                                    "--input-dir", temporary.path, sketch.path]) {
                return "Firmware upload failed. " + error
            }
            return "Firmware installed. Waiting for USB reconnect."
        } catch { return "Firmware installer could not start. \(error.localizedDescription)" }
    }
}
