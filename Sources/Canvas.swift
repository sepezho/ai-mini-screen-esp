import CoreGraphics
import CoreText
import Foundation
import ImageIO

enum CanvasError: LocalizedError {
    case invalid(String)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .unavailable: "Could not read or render the AI Canvas scene."
        }
    }
}

struct CanvasDocument: Codable, Sendable {
    let revision: UUID
    let scene: CanvasScene
}

struct CanvasScene: Codable, Sendable {
    static let maxBytes = 768 * 1024
    var background: String?
    let elements: [CanvasElement]

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw CanvasError.invalid("The scene exceeds 768 KiB.") }
        guard let scene = try? JSONDecoder().decode(Self.self, from: data) else {
            throw CanvasError.invalid("Expected a scene object with an elements array.")
        }
        try scene.validate()
        return scene
    }

    func validate() throws {
        if let background, CanvasColor(background) == nil { throw CanvasError.invalid("Use a #RRGGBB background color.") }
        guard elements.count <= 48 else { throw CanvasError.invalid("A scene can contain at most 48 elements.") }
        for (index, element) in elements.enumerated() {
            do { try element.validate() }
            catch { throw CanvasError.invalid("Element \(index + 1): \(error.localizedDescription)") }
        }
    }
}

private struct CanvasColor {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    init?(_ value: String) {
        guard value.utf8.count == 7, value.first == "#",
              value.utf8.dropFirst().allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let rgb = UInt32(value.dropFirst(), radix: 16) else { return nil }
        red = CGFloat((rgb >> 16) & 255) / 255
        green = CGFloat((rgb >> 8) & 255) / 255
        blue = CGFloat(rgb & 255) / 255
    }

    var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

struct CanvasElement: Codable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case text, rect, line, circle, image }
    enum Alignment: String, Codable, CaseIterable, Sendable { case left, center, right }

    let type: Kind
    let x: Double
    let y: Double
    var width: Double?
    var height: Double?
    var x2: Double?
    var y2: Double?
    var radius: Double?
    var size: Double?
    var stroke: Double?
    var text: String?
    var color: String?
    var bold: Bool?
    var align: Alignment?
    var data: String?

    fileprivate func validate() throws {
        guard (0...1000).contains(x), (0...1000).contains(y) else {
            throw CanvasError.invalid("Coordinates must be in 0...1000.")
        }
        if let color, CanvasColor(color) == nil { throw CanvasError.invalid("Use a #RRGGBB color.") }
        switch type {
        case .text, .rect, .image:
            guard let width, let height, (1...1000).contains(width), (1...1000).contains(height) else {
                throw CanvasError.invalid("Width and height must be in 1...1000.")
            }
            if type == .text {
                guard let text, !text.isEmpty, text.utf8.count <= 4096,
                      (20...350).contains(size ?? 80) else {
                    throw CanvasError.invalid("Text must contain 1–4096 UTF-8 bytes and have a size in 20...350.")
                }
            } else if type == .image, imageSource() == nil {
                throw CanvasError.invalid("Use base64 PNG or JPEG, at most 350 KiB and 1600 × 1600 pixels.")
            }
        case .line:
            guard let x2, let y2, (0...1000).contains(x2), (0...1000).contains(y2),
                  (1...100).contains(stroke ?? 5) else {
                throw CanvasError.invalid("A line requires x2 and y2 in 0...1000, and stroke in 1...100.")
            }
        case .circle:
            guard let radius, (1...500).contains(radius) else {
                throw CanvasError.invalid("Circle radius must be in 1...500.")
            }
        }
    }

    fileprivate func imageSource() -> CGImageSource? {
        guard let data, data.utf8.count <= 480_000, let bytes = Data(base64Encoded: data),
              bytes.count <= 350 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.png", "public.jpeg"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...1600).contains(width), (1...1600).contains(height) else { return nil }
        return source
    }
}

struct AutomaticCanvas {
    private struct Activity: Equatable {
        let title: String
        let status: String
        let detail: String
        let summary: String
        let color: String
    }

    private var activity: Activity?
    private var lastDocument: CanvasDocument?

    static func prefersSavedScene(savedAt: Date?, turnStartedAt: Date?, hasActivity: Bool) -> Bool {
        guard hasActivity, let savedAt, let turnStartedAt else { return true }
        return savedAt >= turnStartedAt
    }

    mutating func document(title: String, status: String, detail: String, summary: String,
                           tone: Int) -> CanvasDocument {
        let color = switch tone {
        case 3: "#FFC47C"
        case 4: "#7BE7AD"
        default: "#8EACFF"
        }
        let next = Activity(title: title, status: status, detail: detail, summary: summary, color: color)
        if let lastDocument, activity == next { return lastDocument }

        let scene = CanvasScene(background: "#101827", elements: [
            CanvasElement(type: .rect, x: 48, y: 160, width: 904, height: 629, color: "#1D2B42"),
            CanvasElement(type: .rect, x: 48, y: 160, width: 904, height: 16, color: color),
            CanvasElement(type: .text, x: 54, y: 53, width: 890, height: 100,
                          size: 59, text: title, color: color, bold: true),
            CanvasElement(type: .text, x: 82, y: 251, width: 830, height: 220,
                          size: 113, text: status, color: "#F1F5FF", bold: true),
            CanvasElement(type: .text, x: 84, y: 505, width: 830, height: 225,
                          size: 68, text: detail, color: "#C1CFEA"),
            CanvasElement(type: .text, x: 54, y: 853, width: 890, height: 102,
                          size: 60, text: summary, color: "#A5B9DD")
        ])
        let document = CanvasDocument(revision: UUID(), scene: scene)
        activity = next
        lastDocument = document
        return document
    }
}

enum CanvasStore {
    static let directory: URL = {
        #if AISCREEN_TEST
        if let path = ProcessInfo.processInfo.environment["AISCREEN_TEST_CANVAS"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AI Screen/Canvas", isDirectory: true)
    }()

    static var location: URL { directory.appendingPathComponent("scene.json") }

    static func write(_ scene: CanvasScene, in directory: URL = directory) throws -> CanvasDocument {
        try scene.validate()
        let document = CanvasDocument(revision: UUID(), scene: scene)
        let data = try JSONEncoder().encode(document)
        guard data.count <= CanvasScene.maxBytes + 256 else {
            throw CanvasError.invalid("The encoded scene exceeds 768 KiB.")
        }
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directory.appendingPathComponent("scene.json")
        try data.write(to: destination, options: .atomic)
        return document
    }

    static func read(at location: URL = location) -> CanvasDocument? {
        guard let size = (try? location.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              (1...(CanvasScene.maxBytes + 256)).contains(size),
              let bytes = try? Data(contentsOf: location),
              let document = try? JSONDecoder().decode(CanvasDocument.self, from: bytes),
              (try? document.scene.validate()) != nil else { return nil }
        return document
    }

    static func clear(at location: URL = location) throws {
        do { try FileManager.default.removeItem(at: location) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
}

enum CanvasRenderer {
    static func commands(for document: CanvasDocument, width: Int, height: Int) throws -> [String] {
        guard (32...480).contains(width), (32...480).contains(height), width * height <= 160_000,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { throw CanvasError.unavailable }
        let background = document.scene.background.flatMap(CanvasColor.init)?.cg ?? CGColor(srgbRed: 0.06, green: 0.09, blue: 0.15, alpha: 1)
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        for element in document.scene.elements {
            draw(element, in: context, width: CGFloat(width), height: CGFloat(height))
        }
        var commands = ["CANVAS|BEGIN|\(width)|\(height)\n"]
        var chunk = "CANVAS|PIXELS|"
        let prefixCount = chunk.utf8.count
        var index = 0
        while index < width * height {
            let color = rgb565(pixels, index)
            var run = 1
            while run < 65535, index + run < width * height, rgb565(pixels, index + run) == color { run += 1 }
            appendHex(UInt16(run), to: &chunk)
            appendHex(color, to: &chunk)
            index += run
            if chunk.utf8.count == prefixCount + 50 * 8 {
                commands.append(chunk + "\n")
                chunk = "CANVAS|PIXELS|"
            }
        }
        if chunk.utf8.count > prefixCount { commands.append(chunk + "\n") }
        commands.append("CANVAS|END\n")
        return commands
    }

    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    private static func appendHex(_ value: UInt16, to chunk: inout String) {
        for shift in [12, 8, 4, 0] {
            chunk.unicodeScalars.append(UnicodeScalar(hexDigits[Int((value >> shift) & 15)]))
        }
    }

    private static func rgb565(_ pixels: UnsafePointer<UInt8>, _ index: Int) -> UInt16 {
        let offset = index * 4
        return (UInt16(pixels[offset] & 248) << 8) | (UInt16(pixels[offset + 1] & 252) << 3) | UInt16(pixels[offset + 2] >> 3)
    }

    private static func draw(_ element: CanvasElement, in context: CGContext, width: CGFloat, height: CGFloat) {
        let shortEdge = min(width, height)
        let x = element.x * width / 1000
        let y = height - element.y * height / 1000
        let w = (element.width ?? 0) * width / 1000
        let h = (element.height ?? 0) * height / 1000
        let box = CGRect(x: x, y: y - h, width: w, height: h)
        let color = element.color.flatMap(CanvasColor.init)?.cg ?? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(color)
        switch element.type {
        case .rect: context.fill(box)
        case .circle:
            let radius = (element.radius ?? 0) * shortEdge / 1000
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        case .line:
            context.setStrokeColor(color)
            context.setLineWidth(max(1, (element.stroke ?? 5) * shortEdge / 1000))
            context.setLineCap(.round)
            context.move(to: CGPoint(x: x, y: y))
            context.addLine(to: CGPoint(x: (element.x2 ?? 0) * width / 1000, y: height - (element.y2 ?? 0) * height / 1000))
            context.strokePath()
        case .text:
            guard let text = element.text else { return }
            let size = max(4, (element.size ?? 80) * shortEdge / 1000)
            let font = CTFontCreateUIFontForLanguage(element.bold == true ? .emphasizedSystem : .system, size, nil)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let alignment: CTTextAlignment
            switch element.align {
            case .center: alignment = .center
            case .right: alignment = .right
            default: alignment = .left
            }
            var value = alignment
            let style = withUnsafePointer(to: &value) {
                var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)
                return CTParagraphStyleCreate(&setting, 1)
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): color,
                .init(kCTParagraphStyleAttributeName as String): style
            ]
            let string = NSAttributedString(string: text, attributes: attributes)
            let setter = CTFramesetterCreateWithAttributedString(string)
            let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: box, transform: nil), nil)
            context.clip(to: box)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
        case .image:
            guard let source = element.imageSource(), let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, Int(max(w, h).rounded(.up)))
            ] as CFDictionary) else { return }
            let scale = min(w / CGFloat(bitmap.width), h / CGFloat(bitmap.height))
            let scaledWidth = CGFloat(bitmap.width) * scale, scaledHeight = CGFloat(bitmap.height) * scale
            context.draw(bitmap, in: CGRect(x: box.midX - scaledWidth / 2, y: box.midY - scaledHeight / 2,
                                            width: scaledWidth, height: scaledHeight))
        }
    }
}
