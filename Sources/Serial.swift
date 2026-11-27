import Foundation
import Darwin
import IOKit

struct USBDevice: Identifiable, Hashable, Sendable {
    let path: String
    let id: UInt64

    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct DisplayConnection: Equatable, Sendable {
    let device: USBDevice
    let role: DisplayRole
    var orientation: DisplayOrientation? = nil
    var canvasSupported = false
    var displayedCanvas: UUID? = nil
    var canvasFailed = false
}

enum DisplayOrientation: Int, CaseIterable, Sendable {
    case upright = 0
    case right = 90
    case upsideDown = 180
    case left = 270

    init?(reply: String) {
        let prefix = "ROTATION|"
        guard reply.hasPrefix(prefix) else { return nil }
        let value = reply.dropFirst(prefix.count)
        guard let degrees = Int(value), String(degrees) == value else { return nil }
        self.init(rawValue: degrees)
    }

    var clockwise: Self { Self(rawValue: (rawValue + 90) % 360) ?? .upright }
    var command: String { "\nROTATE|\(rawValue)\n" }
    var degrees: String { "\(rawValue)°" }
}

enum DisplayRole: Equatable, Sendable {
    case dashUni
    case legacy
    case roster
    case current(boardID: String, width: Int, height: Int)

    init?(line: String) {
        switch line {
        case "ROLE=uni": self = .dashUni
        case "ROLE=aiscreen": self = .legacy
        case "ROLE=aiscreen2": self = .roster
        default:
            let fields = line.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 4, fields[0] == "ROLE=aiscreen3", !fields[1].isEmpty,
                  fields[1].count <= 64, fields[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  let width = Int(fields[2]), let height = Int(fields[3]),
                  (32...1024).contains(width), (32...1024).contains(height) else { return nil }
            self = .current(boardID: String(fields[1]), width: width, height: height)
        }
    }

    var profile: BoardProfile? {
        guard case let .current(id, width, height) = self else { return nil }
        return BoardProfile.supported.first {
            $0.id == id && (($0.width == width && $0.height == height) ||
                           ($0.width == height && $0.height == width))
        }
    }

    var dimensions: String? {
        guard case let .current(_, width, height) = self else { return nil }
        return "\(width) × \(height)"
    }

    func packet(for frame: ScreenFrame) -> String {
        switch self {
        case .current: frame.event
        case .roster: frame.rosterEventV2
        case .legacy: frame.legacyEvent
        case .dashUni: frame.serial
        }
    }
}

final class SerialScreens: @unchecked Sendable {
    private struct CanvasGeometry: Hashable {
        let width: Int
        let height: Int
    }

    private struct CanvasKey: Equatable {
        let revision: UUID
        let geometry: CanvasGeometry
        let orientation: DisplayOrientation?
    }

    private struct CanvasUpload {
        let key: CanvasKey
        let commands: [String]
        var index = 0
        var deadline: TimeInterval?
    }

    private struct CanvasFailure {
        let key: CanvasKey
        let attempts: Int
        let retryAt: TimeInterval
    }

    private struct Update {
        let frame: ScreenFrame
        let canvas: CanvasDocument?
        let report: @Sendable ([DisplayConnection], [USBDevice], [USBDevice]) -> Void
    }

    private struct RotationRequest {
        let target: DisplayOrientation
        let completion: @Sendable (String?) -> Void
        var deadline: TimeInterval
        var retried = false
    }

    private struct Connection {
        let device: USBDevice
        let fd: Int32
        let opened: Date
        var received = ""
        var role: DisplayRole?
        var orientation: DisplayOrientation?
        var rotation: RotationRequest?
        var canvasSupported = false
        var canvasUpload: CanvasUpload?
        var canvasDisplayed: CanvasKey?
        var canvasFailure: CanvasFailure?
        var canvasStartsAfter: TimeInterval = 0

        func canvasKey(for revision: UUID) -> CanvasKey? {
            guard canvasSupported, case let .current(_, width, height) = role else { return nil }
            return CanvasKey(revision: revision, geometry: CanvasGeometry(width: width, height: height),
                             orientation: orientation)
        }

        mutating func receive(_ line: String, uptime: TimeInterval) {
            if let role = DisplayRole(line: line), self.role != role {
                self.role = role
                canvasSupported = false
                resetCanvas()
            }
            if let orientation = DisplayOrientation(reply: line) {
                if self.orientation != orientation {
                    self.orientation = orientation
                    resetCanvas()
                }
                if rotation?.target == orientation { finishRotation(error: nil) }
            } else if line == "ROTATION|ERR" {
                finishRotation(error: "The display could not save its orientation.")
            }
            if line == "CANVAS|1", case .current = role { canvasSupported = true }
            receiveCanvas(line, uptime: uptime)
        }

        mutating func resetCanvas() {
            // A superseded line may still be acknowledged. Keep its ACK out of the next upload.
            if let deadline = canvasUpload?.deadline { canvasStartsAfter = max(canvasStartsAfter, deadline) }
            canvasUpload = nil
            canvasDisplayed = nil
            canvasFailure = nil
        }

        private mutating func receiveCanvas(_ line: String, uptime: TimeInterval) {
            if line == "CANVAS|ERR" {
                if let key = canvasUpload?.key ?? canvasDisplayed { failCanvas(key, uptime: uptime) }
                return
            }
            guard var upload = canvasUpload, upload.deadline != nil else { return }
            if line == "CANVAS|NEXT", upload.index + 1 < upload.commands.count {
                upload.index += 1
                upload.deadline = nil
                canvasUpload = upload
            } else if line == "CANVAS|OK", upload.index == upload.commands.count - 1 {
                canvasDisplayed = upload.key
                canvasUpload = nil
                canvasFailure = nil
            } else if line == "CANVAS|NEXT" || line == "CANVAS|OK" {
                failCanvas(upload.key, uptime: uptime)
            }
        }

        mutating func failCanvas(_ key: CanvasKey, uptime: TimeInterval, permanent: Bool = false) {
            let attempts = canvasFailure?.key == key ? (canvasFailure?.attempts ?? 0) + 1 : 1
            canvasFailure = CanvasFailure(key: key, attempts: permanent ? 2 : attempts, retryAt: uptime + 1.5)
            canvasUpload = nil
            canvasDisplayed = nil
        }

        mutating func finishRotation(error: String?) {
            let request = rotation
            rotation = nil
            request?.completion(error)
        }
    }
    private let queue = DispatchQueue(label: "ai.screen.serial", qos: .utility)
    private var connections: [String: Connection] = [:]
    private var retryAfter: [String: Date] = [:]
    private let updateLock = NSLock()
    private var pendingUpdate: Update?
    private var updateScheduled = false

    private var lastFrame: ScreenFrame?
    private var renderedRevision: UUID?
    private var renderedCommands: [CanvasGeometry: [String]] = [:]
    private var canvasPumpScheduled = false
    private var flashing: String?

    func rotateClockwise(device: USBDevice, completion: @escaping @Sendable (String?) -> Void) {
        queue.async {
            guard var connection = self.connections[device.path], connection.device == device,
                  Self.devices()[device.path] == device,
                  let orientation = connection.orientation,
                  connection.rotation == nil else {
                completion("Rotation is unavailable for this display.")
                return
            }
            let target = orientation.clockwise
            guard self.send(target.command, to: connection.fd) else {
                completion("Could not send rotation over USB.")
                return
            }
            connection.resetCanvas()
            connection.rotation = RotationRequest(target: target, completion: completion,
                                                  deadline: ProcessInfo.processInfo.systemUptime + 1.5)
            self.connections[device.path] = connection
        }
    }

    private func closeConnection(_ path: String) {
        guard var connection = connections.removeValue(forKey: path) else { return }
        close(connection.fd)
        connection.finishRotation(error: "The display disconnected during rotation.")
    }

    private func retryRotation(_ connection: inout Connection, uptime: TimeInterval) {
        guard var request = connection.rotation, uptime >= request.deadline else { return }
        if !request.retried, send(request.target.command, to: connection.fd) {
            request.retried = true
            request.deadline = uptime + 1.5
            connection.rotation = request
        } else {
            // Refresh orientation before allowing another click after a lost reply.
            connection.orientation = nil
            connection.canvasSupported = false
            connection.finishRotation(error: "The display did not confirm rotation.")
            _ = send("\nWHOAMI\n", to: connection.fd)
        }
    }

    func flash(device: USBDevice, board: BoardProfile, completion: @escaping @Sendable (String) -> Void) {
        queue.async {
            let port = device.path
            guard self.flashing == nil, Self.devices()[port] == device else {
                completion("The selected ESP is unavailable.")
                return
            }
            self.flashing = port
            self.closeConnection(port)
            DispatchQueue.global(qos: .userInitiated).async {
                let result = FirmwareInstaller.upload(port: port, board: board) {
                    Self.devices()[port] == device
                }
                self.queue.async {
                    self.flashing = nil
                    completion(result)
                }
            }
        }
    }

    private static func devices() -> [String: USBDevice] {
        guard let matching = IOServiceMatching("IOSerialBSDClient") else { return [:] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var paths: [String: USBDevice] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let path = IORegistryEntryCreateCFProperty(service, "IOCalloutDevice" as CFString,
                                                       kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard let path, path.hasPrefix("/dev/cu.usbmodem") else { continue }
            let vendor = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "idVendor" as CFString,
                kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? NSNumber
            var id: UInt64 = 0
            if vendor?.intValue == 0x303a, IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS {
                paths[path] = USBDevice(path: path, id: id)
            }
        }
        return paths
    }

    private func connect(_ device: USBDevice) -> Connection? {
        let fd = open(device.path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var settings = termios()
        guard ioctl(fd, TIOCEXCL) == 0, tcgetattr(fd, &settings) == 0 else { close(fd); return nil }
        cfmakeraw(&settings)
        settings.c_cflag |= tcflag_t(CLOCAL | CREAD)
        settings.c_cflag &= ~tcflag_t(HUPCL)
        cfsetspeed(&settings, speed_t(B115200))
        guard tcsetattr(fd, TCSANOW, &settings) == 0 else { close(fd); return nil }
        var signals = Int32(TIOCM_DTR | TIOCM_RTS)
        _ = ioctl(fd, TIOCMBIC, &signals)
        return Connection(device: device, fd: fd, opened: Date())
    }

    private func send(_ string: String, to fd: Int32) -> Bool {
        let data = Data(string.utf8)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.05
        return data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
                let count = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if count > 0 { offset += count; continue }
                if count < 0 && errno == EINTR { continue }
                if count < 0 && errno == EAGAIN {
                    var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&descriptor, 1, 40) > 0 && descriptor.revents & Int16(POLLOUT) != 0 { continue }
                }
                return false
            }
            return true
        }
    }

    func update(frame: ScreenFrame, canvas: CanvasDocument? = nil,
                report: @escaping @Sendable ([DisplayConnection], [USBDevice], [USBDevice]) -> Void) {
        // The menu timer can fire while a scene renders. Only its newest update is useful.
        updateLock.lock()
        pendingUpdate = Update(frame: frame, canvas: canvas, report: report)
        let shouldSchedule = !updateScheduled
        updateScheduled = true
        updateLock.unlock()
        if shouldSchedule { queue.async { self.takeUpdate() } }
    }

    private func takeUpdate() {
        updateLock.lock()
        let update = pendingUpdate
        pendingUpdate = nil
        updateScheduled = false
        updateLock.unlock()
        guard let update else { return }
        lastFrame = update.frame
        if renderedRevision != update.canvas?.revision {
            renderedRevision = update.canvas?.revision
            renderedCommands.removeAll()
        }

        let devices = Self.devices()
        let present = Set(devices.keys).subtracting(flashing.map { [$0] } ?? [])
        let now = Date()
        for (path, connection) in connections where !present.contains(path) || devices[path] != connection.device {
            closeConnection(path)
            retryAfter.removeValue(forKey: path)
        }
        retryAfter = retryAfter.filter { present.contains($0.key) && $0.value > now }
        for path in present where connections[path] == nil && retryAfter[path] == nil {
            if let device = devices[path], let connection = connect(device) { connections[path] = connection }
            else { retryAfter[path] = now.addingTimeInterval(5) }
        }

        var ready: [DisplayConnection] = []
        var unrecognized: [USBDevice] = []
        for (path, var connection) in connections {
            let uptime = ProcessInfo.processInfo.systemUptime
            let alive = readReplies(&connection, uptime: uptime)
            if alive && (connection.role != nil || now.timeIntervalSince(connection.opened) < 4)
                && sendUpdate(update, to: &connection, uptime: uptime) {
                connections[path] = connection
                if let role = connection.role {
                    ready.append(DisplayConnection(device: connection.device, role: role,
                                                   orientation: connection.orientation,
                                                   canvasSupported: connection.canvasSupported,
                                                   displayedCanvas: connection.canvasDisplayed?.revision,
                                                   canvasFailed: (connection.canvasFailure?.attempts ?? 0) >= 2))
                }
            } else {
                connections[path] = connection
                closeConnection(path)
                retryAfter[path] = now.addingTimeInterval(5)
                if alive && connection.role == nil, let device = devices[path] { unrecognized.append(device) }
            }
        }
        scheduleCanvasPump()
        update.report(ready.sorted { $0.device.path < $1.device.path },
                      devices.values.sorted { $0.path < $1.path }, unrecognized.sorted { $0.path < $1.path })
    }

    private func readReplies(_ connection: inout Connection, uptime: TimeInterval) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let length = Darwin.read(connection.fd, &buffer, buffer.count)
        if length > 0 {
            connection.received += String(decoding: buffer.prefix(length), as: UTF8.self)
            while let end = connection.received.firstIndex(where: \.isNewline) {
                let line = connection.received[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                connection.received.removeSubrange(...end)
                connection.receive(line, uptime: uptime)
            }
            if connection.received.count > 2048 { connection.received = "" }
        }
        return length > 0 || (length < 0 && (errno == EAGAIN || errno == EINTR))
    }

    private func sendUpdate(_ update: Update, to connection: inout Connection, uptime: TimeInterval) -> Bool {
        let fallback = connection.role?.packet(for: update.frame) ?? "\nWHOAMI\n"
        if connection.rotation != nil {
            retryRotation(&connection, uptime: uptime)
            return true
        }
        guard let scene = update.canvas, let key = connection.canvasKey(for: scene.revision) else {
            if connection.canvasUpload != nil || connection.canvasDisplayed != nil || connection.canvasFailure != nil {
                connection.resetCanvas()
            }
            return send(fallback, to: connection.fd)
        }

        if let upload = connection.canvasUpload, upload.key != key {
            connection.resetCanvas()
            return send(fallback, to: connection.fd)
        }
        if connection.canvasDisplayed == key { return send("CANVAS|KEEP\n", to: connection.fd) }
        if connection.canvasUpload?.key == key { return true }
        if let failure = connection.canvasFailure, failure.key == key,
           failure.attempts >= 2 || uptime < failure.retryAt {
            return send(fallback, to: connection.fd)
        }
        guard uptime >= connection.canvasStartsAfter else { return send(fallback, to: connection.fd) }

        do {
            let commands: [String]
            if let cached = renderedCommands[key.geometry] {
                commands = cached
            } else {
                commands = try CanvasRenderer.commands(for: scene, width: key.geometry.width, height: key.geometry.height)
                renderedCommands[key.geometry] = commands
            }
            guard commands.count >= 2 else {
                connection.failCanvas(key, uptime: uptime, permanent: true)
                return send(fallback, to: connection.fd)
            }
            connection.canvasUpload = CanvasUpload(key: key, commands: commands)
            return sendCanvasCommand(&connection, uptime: ProcessInfo.processInfo.systemUptime)
        } catch {
            connection.failCanvas(key, uptime: uptime, permanent: true)
            return send(fallback, to: connection.fd)
        }
    }

    private func sendCanvasCommand(_ connection: inout Connection, uptime: TimeInterval) -> Bool {
        guard var upload = connection.canvasUpload, upload.deadline == nil else { return true }
        guard send(upload.commands[upload.index], to: connection.fd) else { return false }
        upload.deadline = uptime + 1
        connection.canvasUpload = upload
        return true
    }

    private func scheduleCanvasPump() {
        guard !canvasPumpScheduled, connections.values.contains(where: { $0.canvasUpload != nil }) else { return }
        canvasPumpScheduled = true
        // One pending dispatch and one unacknowledged command per display.
        queue.asyncAfter(deadline: .now() + .milliseconds(3)) { [weak self] in self?.pumpCanvas() }
    }

    private func pumpCanvas() {
        canvasPumpScheduled = false
        for (path, var connection) in connections where connection.canvasUpload != nil {
            let uptime = ProcessInfo.processInfo.systemUptime
            guard readReplies(&connection, uptime: uptime) else {
                closeConnection(path)
                retryAfter[path] = Date().addingTimeInterval(5)
                continue
            }
            if let upload = connection.canvasUpload, let deadline = upload.deadline, uptime >= deadline {
                connection.failCanvas(upload.key, uptime: uptime)
            }
            let alive: Bool
            if connection.canvasUpload == nil, connection.canvasDisplayed == nil, let frame = lastFrame,
               let role = connection.role {
                alive = send(role.packet(for: frame), to: connection.fd)
            } else {
                alive = sendCanvasCommand(&connection, uptime: uptime)
            }
            if alive { connections[path] = connection }
            else {
                closeConnection(path)
                retryAfter[path] = Date().addingTimeInterval(5)
            }
        }
        scheduleCanvasPump()
    }
}

#if AISCREEN_TEST
extension SerialScreens {
    static func verifyCanvasTransport(frame: ScreenFrame) {
        var fds = [Int32](repeating: -1, count: 2)
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { fds.forEach { close($0) } }
        for fd in fds { precondition(fcntl(fd, F_SETFL, O_NONBLOCK) == 0) }

        let serial = SerialScreens()
        let now = ProcessInfo.processInfo.systemUptime
        let boardID = "waveshare-esp32-c6-lcd-1-3"
        let document = CanvasDocument(revision: UUID(), scene: CanvasScene(background: "#112233", elements: []))
        let canvas = Update(frame: frame, canvas: document) { _, _, _ in }
        let dashboard = Update(frame: frame, canvas: nil) { _, _, _ in }
        var connection = Connection(device: USBDevice(path: "/dev/test-canvas", id: 1), fd: fds[0], opened: Date())

        func take() -> String {
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = read(fds[1], &buffer, buffer.count)
            return count > 0 ? String(decoding: buffer.prefix(count), as: UTF8.self) : ""
        }

        func reply(_ value: String, at uptime: TimeInterval) {
            let bytes = Array((value + "\r\n").utf8)
            precondition(bytes.withUnsafeBytes { write(fds[1], $0.baseAddress, $0.count) } == bytes.count)
            precondition(serial.readReplies(&connection, uptime: uptime))
        }

        reply("ROLE=aiscreen3|\(boardID)|240|240", at: now)
        reply("ROTATION|0", at: now)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take() == frame.event)
        reply("CANVAS|1", at: now)

        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take() == "CANVAS|BEGIN|240|240\n")
        precondition(serial.sendCanvasCommand(&connection, uptime: now) && take().isEmpty)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take().isEmpty)
        reply("CANVAS|NEXT", at: now)
        precondition(serial.sendCanvasCommand(&connection, uptime: now) && take().hasPrefix("CANVAS|PIXELS|"))
        reply("CANVAS|NEXT", at: now)
        precondition(serial.sendCanvasCommand(&connection, uptime: now) && take() == "CANVAS|END\n")
        reply("CANVAS|OK", at: now)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take() == "CANVAS|KEEP\n")
        precondition(serial.sendUpdate(dashboard, to: &connection, uptime: now) && take() == frame.event)

        reply("ROLE=aiscreen3|\(boardID)|320|172", at: now)
        reply("ROTATION|90", at: now)
        reply("CANVAS|1", at: now)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take() == "CANVAS|BEGIN|320|172\n")
        reply("CANVAS|ERR", at: now)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now) && take() == frame.event)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now + 2) && take() == "CANVAS|BEGIN|320|172\n")
        reply("CANVAS|OK", at: now + 2)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now + 10) && take() == frame.event)

        precondition(serial.sendUpdate(dashboard, to: &connection, uptime: now + 10) && take() == frame.event)
        precondition(serial.sendUpdate(canvas, to: &connection, uptime: now + 10) && take() == "CANVAS|BEGIN|320|172\n")
        let replacement = CanvasDocument(revision: UUID(), scene: document.scene)
        let updated = Update(frame: frame, canvas: replacement) { _, _, _ in }
        precondition(serial.sendUpdate(updated, to: &connection, uptime: now) && take() == frame.event)
        reply("CANVAS|NEXT", at: now)
        precondition(serial.sendUpdate(updated, to: &connection, uptime: now) && take() == frame.event)
        precondition(serial.sendUpdate(updated, to: &connection, uptime: now + 10) && take() == "CANVAS|BEGIN|320|172\n")
    }
}
#endif
