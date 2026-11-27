import CoreGraphics
import Foundation
import ImageIO

@main
enum CanvasTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "--canvas":
            exit(CanvasCommand.run(Array(args.dropFirst())))
        case "--mcp":
            CanvasMCP.start()
        case "--install-skill":
            exit(CanvasSkillInstaller.run(Array(args.dropFirst())))
        default:
            do {
                try geometry()
                try content()
                try persistence()
                try automaticActivity()
                print("Canvas renderer, RGB565 transport, Unicode, image, and store checks passed.")
            } catch {
                FileHandle.standardError.write(Data("Canvas test failed: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    static func automaticActivity() throws {
        var activity = AutomaticCanvas()
        let first = activity.document(title: "Codex", status: "Running tests",
                                      detail: "Agent 1 is working.", summary: "1 working", tone: 4)
        let same = activity.document(title: "Codex", status: "Running tests",
                                     detail: "Agent 1 is working.", summary: "1 working", tone: 4)
        let done = activity.document(title: "Codex", status: "Turn complete",
                                     detail: "Ready for the next task.", summary: "0 working", tone: 4)
        try check(first.revision == same.revision && first.revision != done.revision,
                  "Automatic Canvas should only publish changed activity")
        let saved = Date()
        let later = saved.addingTimeInterval(10)
        try check(!AutomaticCanvas.prefersSavedScene(savedAt: saved, turnStartedAt: later, hasActivity: true) &&
                  AutomaticCanvas.prefersSavedScene(savedAt: later, turnStartedAt: saved, hasActivity: true) &&
                  AutomaticCanvas.prefersSavedScene(savedAt: saved, turnStartedAt: later, hasActivity: false),
                  "Live activity must temporarily yield to a newly published layout and restore old artwork on idle")
        try done.scene.validate()
        let commands = try CanvasRenderer.commands(for: done, width: 240, height: 240)
        try check(commands.first == "CANVAS|BEGIN|240|240\n" && commands.last == "CANVAS|END\n",
                  "Automatic Canvas must render a complete device frame")
    }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(description: message) }
    }

    static func document(_ json: String) throws -> CanvasDocument {
        try CanvasDocument(revision: UUID(), scene: CanvasScene.decode(Data(json.utf8)))
    }

    static func decode(_ document: CanvasDocument, width: Int, height: Int) throws -> ([UInt16], [Int]) {
        let commands = try CanvasRenderer.commands(for: document, width: width, height: height)
        try check(commands.first == "CANVAS|BEGIN|\(width)|\(height)\n", "Unexpected dimensions")
        try check(commands.last == "CANVAS|END\n", "Missing end command")
        var pixels: [UInt16] = []
        var lengths: [Int] = []
        let prefix = "CANVAS|PIXELS|"
        for command in commands.dropFirst().dropLast() {
            try check(command.hasPrefix(prefix) && command.hasSuffix("\n"), "Invalid pixel command")
            let bytes = Array(command.dropFirst(prefix.count).dropLast())
            try check((8...400).contains(bytes.count) && bytes.count.isMultiple(of: 8), "Invalid chunk size")
            for offset in stride(from: 0, to: bytes.count, by: 8) {
                guard let run = Int(String(bytes[offset..<offset + 4]), radix: 16), run > 0,
                      let color = UInt16(String(bytes[offset + 4..<offset + 8]), radix: 16),
                      pixels.count + run <= width * height else {
                    throw Failure(description: "Invalid RGB565 run")
                }
                lengths.append(run)
                pixels.append(contentsOf: repeatElement(color, count: run))
            }
        }
        try check(pixels.count == width * height, "Frame does not cover all pixels")
        return (pixels, lengths)
    }

    static func geometry() throws {
        let test = try document("""
        {"background":"#001000","elements":[
          {"type":"rect","x":0,"y":0,"width":500,"height":250,"color":"#FF0000"},
          {"type":"rect","x":500,"y":750,"width":500,"height":250,"color":"#0000FF"}
        ]}
        """)
        for (width, height) in [(240, 135), (135, 240), (320, 240), (240, 320)] {
            let (pixels, _) = try decode(test, width: width, height: height)
            let sample = pixels[(height / 8) * width + width / 4]
            let bottom = pixels[(height * 7 / 8) * width + width * 3 / 4]
            let middle = pixels[(height / 2) * width + width / 2]
            try check(sample == 0xF800, "Top-left red at \(width)x\(height) is \(String(sample, radix: 16)), bottom-right \(String(bottom, radix: 16)), center \(String(middle, radix: 16))")
            try check(pixels[(height * 7 / 8) * width + width * 3 / 4] == 0x001F, "Bottom-right blue pixel is misplaced")
            try check(pixels[(height / 2) * width + width / 2] == 0x0080, "Green background has incorrect bit packing")
        }
        let fill = try document(##"{"background":"#FFFFFF","elements":[]}"##)
        let (pixels, lengths) = try decode(fill, width: 480, height: 320)
        try check(pixels.allSatisfy { $0 == 0xFFFF }, "White background is not RGB565 white")
        try check(lengths == [65_535, 65_535, 22_530], "Run did not split at the UInt16 limit")
    }

    static func content() throws {
        let png = NSMutableData()
        guard let canvas = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(description: "Could not allocate image fixture")
        }
        canvas.setFillColor(CGColor(red: 0, green: 1, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let image = canvas.makeImage(),
              let writer = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else {
            throw Failure(description: "Could not encode image fixture")
        }
        CGImageDestinationAddImage(writer, image, nil)
        try check(CGImageDestinationFinalize(writer), "PNG fixture is invalid")
        let base64 = (png as Data).base64EncodedString()
        let test = try document("""
        {"background":"#000000","elements":[
          {"type":"text","x":10,"y":10,"width":980,"height":450,"text":"Готово 世界","size":150,"color":"#FFFFFF"},
          {"type":"image","x":500,"y":500,"width":500,"height":500,"data":"\(base64)"}
        ]}
        """)
        let (pixels, _) = try decode(test, width: 160, height: 120)
        try check(pixels.prefix(160 * 54).contains { $0 != 0 }, "Unicode text rendered an empty box")
        try check(pixels[90 * 160 + 120] == 0x07FF, "PNG did not render as RGB565 cyan")
        try check(pixels[95 * 160 + 65] == 0, "Image exceeded its box")
    }

    static func persistence() throws {
        try CanvasStore.clear()
        try check(CanvasStore.read() == nil, "Store was not empty")
        let valid = try document(#"{"elements":[{"type":"circle","x":500,"y":500,"radius":40}]}"#)
        let stored = try CanvasStore.write(valid.scene)
        try check(CanvasStore.read()?.revision == stored.revision, "Scene revision did not persist")
        let malformed = [
            "{",
            #"{"elements":[{"type":"circle","x":500,"y":0,"radius":501}]}"#,
            #"{"elements":[{"type":"image","x":0,"y":0,"width":50,"height":50,"data":"https://example.test/image.png"}]}"#
        ]
        for json in malformed {
            do {
                let bad = try CanvasScene.decode(Data(json.utf8))
                _ = try CanvasStore.write(bad)
                throw Failure(description: "Invalid scene passed validation")
            } catch is CanvasError { }
            try check(CanvasStore.read()?.revision == stored.revision, "Bad input changed existing scene")
        }
        try CanvasStore.clear()
        try CanvasStore.clear()
        try check(CanvasStore.read() == nil, "Repeated clear did not leave the store empty")
    }
}
