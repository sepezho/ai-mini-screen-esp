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

        mutating func receive(_ line: String) {
            if let role = DisplayRole(line: line) { self.role = role }
            if let orientation = DisplayOrientation(reply: line) {
                self.orientation = orientation
                if rotation?.target == orientation { finishRotation(error: nil) }
            } else if line == "ROTATION|ERR" {
                finishRotation(error: "The display could not save its orientation.")
            }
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
        return data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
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

    func update(frame: ScreenFrame, report: @escaping @Sendable ([DisplayConnection], [USBDevice], [USBDevice]) -> Void) {
        queue.async {
            let devices = Self.devices()
            let present = Set(devices.keys).subtracting(self.flashing.map { [$0] } ?? [])
            let now = Date()
            let uptime = ProcessInfo.processInfo.systemUptime
            for (path, connection) in self.connections where !present.contains(path) || devices[path] != connection.device {
                self.closeConnection(path)
                self.retryAfter.removeValue(forKey: path)
            }
            self.retryAfter = self.retryAfter.filter { present.contains($0.key) && $0.value > now }
            for path in present where self.connections[path] == nil && self.retryAfter[path] == nil {
                if let device = devices[path], let connection = self.connect(device) { self.connections[path] = connection }
                else { self.retryAfter[path] = now.addingTimeInterval(5) }
            }
            var ready: [DisplayConnection] = []
            var unrecognized: [USBDevice] = []
            for (path, var connection) in self.connections {
                var buffer = [UInt8](repeating: 0, count: 1024)
                let length = Darwin.read(connection.fd, &buffer, buffer.count)
                if length > 0 {
                    connection.received += String(decoding: buffer.prefix(length), as: UTF8.self)
                    while let end = connection.received.firstIndex(where: \.isNewline) {
                        let line = connection.received[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                        connection.received.removeSubrange(...end)
                        connection.receive(line)
                    }
                    if connection.received.count > 2048 { connection.received = "" }
                }
                let alive = length > 0 || (length < 0 && (errno == EAGAIN || errno == EINTR))
                let payload = connection.role?.packet(for: frame) ?? "\nWHOAMI\n"
                if alive && (connection.role != nil || now.timeIntervalSince(connection.opened) < 4)
                    && self.send(payload, to: connection.fd) {
                    self.retryRotation(&connection, uptime: uptime)
                    self.connections[path] = connection
                    if let role = connection.role {
                        ready.append(DisplayConnection(device: connection.device, role: role,
                                                       orientation: connection.orientation))
                    }
                } else {
                    self.connections[path] = connection
                    self.closeConnection(path)
                    self.retryAfter[path] = now.addingTimeInterval(5)
                    if alive && connection.role == nil, let device = devices[path] { unrecognized.append(device) }
                }
            }
            report(ready.sorted { $0.device.path < $1.device.path }, devices.values.sorted { $0.path < $1.path }, unrecognized.sorted { $0.path < $1.path })
        }
    }
}
