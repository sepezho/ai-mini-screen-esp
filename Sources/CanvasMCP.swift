import Foundation

enum CanvasCommand {
    private static let prompt = "Select AI Canvas in the AI Screen menu or include it in the carousel."

    static func run(_ arguments: [String]) -> Int32 {
        do {
            switch arguments {
            case ["show"]:
                let input = FileHandle.standardInput
                var bytes = Data()
                while let part = try input.read(upToCount: 16_384), !part.isEmpty {
                    guard bytes.count + part.count <= CanvasScene.maxBytes else {
                        throw CanvasError.invalid("The scene exceeds 768 KiB.")
                    }
                    bytes.append(part)
                }
                write(try publish(CanvasScene.decode(bytes)))
            case ["clear"]: write(try call("clear_canvas", arguments: [:]))
            case ["status"]: write(try call("canvas_status", arguments: [:]))
            default: throw CanvasError.invalid("Use --canvas show, --canvas clear, or --canvas status.")
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 1
        }
    }

    private static func publish(_ scene: CanvasScene) throws -> [String: Any] {
        let document = try CanvasStore.write(scene)
        return ["stored": true, "revision": document.revision.uuidString,
                "elements": scene.elements.count, "display": prompt]
    }

    static func call(_ tool: String, arguments: [String: Any]) throws -> [String: Any] {
        switch tool {
        case "show_canvas":
            guard let value = arguments["scene"] as? [String: Any], JSONSerialization.isValidJSONObject(value),
                  let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else {
                throw CanvasError.invalid("Pass a scene object containing elements.")
            }
            return try publish(CanvasScene.decode(bytes))
        case "clear_canvas":
            try CanvasStore.clear()
            return ["stored": false, "display": prompt]
        case "canvas_status":
            if let document = CanvasStore.read() {
                return ["stored": true, "revision": document.revision.uuidString,
                        "elements": document.scene.elements.count, "display": prompt]
            }
            return ["stored": false, "elements": 0, "display": prompt]
        default:
            throw CanvasError.invalid("Unknown AI Screen tool.")
        }
    }

    static func write(_ object: [String: Any]) {
        guard let bytes = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
}

enum CanvasMCP {
    private static let supportedVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
    private static let limit = CanvasScene.maxBytes + 32 * 1024

    static func start() {
        var line = Data()
        var overflow = false
        while true {
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty { break }
            for byte in chunk {
                if byte == 10 {
                    if overflow { reject(id: NSNull(), code: -32700, message: "Request exceeds the transport limit.") }
                    else if !line.isEmpty { receive(line) }
                    line.removeAll(keepingCapacity: true)
                    overflow = false
                } else if !overflow {
                    if line.count == limit { overflow = true; line.removeAll(keepingCapacity: false) }
                    else { line.append(byte) }
                }
            }
        }
    }

    private static func receive(_ line: Data) {
        let value: Any
        do { value = try JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed]) }
        catch { reject(id: NSNull(), code: -32700, message: "Invalid JSON."); return }
        guard let request = value as? [String: Any],
              request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
            reject(id: NSNull(), code: -32600, message: "Invalid JSON-RPC request.")
            return
        }
        guard let id = request["id"] else { return } // Notifications have no reply.
        guard id is String || id is NSNumber else {
            reject(id: NSNull(), code: -32600, message: "Invalid request ID.")
            return
        }
        let params = request["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            let offered = params["protocolVersion"] as? String ?? ""
            result = ["protocolVersion": supportedVersions.contains(offered) ? offered : supportedVersions.last!,
                      "capabilities": ["tools": [:]],
                      "serverInfo": ["name": "ai-screen", "version": "1.0"]]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": tools]
        case "tools/call":
            guard let name = params["name"] as? String else {
                reject(id: id, code: -32602, message: "Expected a tool name.")
                return
            }
            do {
                let payload = try CanvasCommand.call(name, arguments: params["arguments"] as? [String: Any] ?? [:])
                let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
                result = ["content": [["type": "text", "text": String(decoding: json, as: UTF8.self)]],
                          "structuredContent": payload]
            } catch {
                result = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
        default:
            reject(id: id, code: -32601, message: "Method not found.")
            return
        }
        CanvasCommand.write(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func reject(id: Any, code: Int, message: String) {
        CanvasCommand.write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private static let tools: [[String: Any]] = {
        func range(_ low: Int, _ high: Int) -> [String: Any] {
            ["type": "number", "minimum": low, "maximum": high]
        }
        let xy = range(0, 1000)
        let dimension = range(1, 1000)
        let color: [String: Any] = ["type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"]
        func shape(_ type: String, _ required: [String], _ extra: [String: Any]) -> [String: Any] {
            var properties = extra
            properties["type"] = ["const": type]
            properties["x"] = xy
            properties["y"] = xy
            properties["color"] = color
            return ["type": "object", "properties": properties, "required": ["type", "x", "y"] + required,
                    "additionalProperties": false]
        }
        let scene: [String: Any] = [
            "type": "object", "required": ["elements"], "additionalProperties": false,
            "properties": [
                "background": color,
                "elements": ["type": "array", "maxItems": 48, "items": ["oneOf": [
                    shape("text", ["width", "height", "text"], [
                        "width": dimension, "height": dimension, "text": ["type": "string", "minLength": 1, "maxLength": 4096],
                        "size": range(20, 350), "bold": ["type": "boolean"],
                        "align": ["enum": ["left", "center", "right"]]
                    ]),
                    shape("rect", ["width", "height"], ["width": dimension, "height": dimension]),
                    shape("line", ["x2", "y2"], ["x2": xy, "y2": xy, "stroke": range(1, 100)]),
                    shape("circle", ["radius"], ["radius": range(1, 500)]),
                    shape("image", ["width", "height", "data"], [
                        "width": dimension, "height": dimension,
                        "data": ["type": "string", "maxLength": 480000, "description": "Base64 PNG or JPEG."]
                    ])
                ]]]
            ]
        ]
        let empty: [String: Any] = ["type": "object", "properties": [:], "additionalProperties": false]
        return [
            ["name": "show_canvas", "description": "Store a visual scene for the local ESP display. Coordinates run from 0 to 1000 with the origin at top left. The scene appears when AI Canvas is active.",
             "inputSchema": ["type": "object", "properties": ["scene": scene], "required": ["scene"],
                             "additionalProperties": false]],
            ["name": "clear_canvas", "description": "Clear the AI Canvas scene on this Mac.", "inputSchema": empty],
            ["name": "canvas_status", "description": "Report whether an AI Canvas scene is stored locally.", "inputSchema": empty,
             "annotations": ["readOnlyHint": true, "openWorldHint": false]]
        ]
    }()
}
