import Foundation
import SQLite3

enum T3Status {
    static let overridePath = ProcessInfo.processInfo.environment["AISCREEN_T3_STATE"]
    static let database = overridePath.map { URL(fileURLWithPath: $0) } ??
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata/statev2.sqlite")

    private static let live = "('preparing','queued','starting','running','waiting')"

    static func read(from path: URL = database, now: Date = Date()) -> HarnessSnapshot? {
        var connection: OpaquePointer?
        let opened = sqlite3_open_v2(path.path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        defer { sqlite3_close(connection) }
        guard opened == SQLITE_OK, let connection else { return nil }
        sqlite3_busy_timeout(connection, 120)
        guard sqlite3_exec(connection, "BEGIN", nil, nil, nil) == SQLITE_OK else { return nil }

        let roots = """
            WITH ranked AS (
                SELECT r.*, ROW_NUMBER() OVER (
                    PARTITION BY r.thread_id
                    ORDER BY CASE WHEN r.status IN ('running','waiting') THEN 0 ELSE 1 END,
                             r.ordinal DESC
                ) AS rank
                FROM orchestration_v2_projection_runs r
                JOIN orchestration_v2_projection_threads t USING (thread_id)
                WHERE r.status IN \(live) AND t.archived_at IS NULL AND t.deleted_at IS NULL
                    AND NOT EXISTS (
                        SELECT 1 FROM orchestration_v2_projection_subagents a
                        WHERE a.child_thread_id = r.thread_id AND a.status IN \(live)
                    )
            )
            SELECT r.thread_id, r.provider, json_extract(r.payload_json,'$.modelSelection.model'),
                   r.status, NULL,
                   (SELECT i.type FROM orchestration_v2_projection_turn_items i
                    WHERE i.run_id=r.run_id AND i.status IN ('running','in_progress')
                      AND i.node_id=json_extract(r.payload_json,'$.rootNodeId')
                    ORDER BY i.ordinal DESC LIMIT 1),
                   COALESCE(json_extract(r.payload_json,'$.startedAt'),
                            json_extract(r.payload_json,'$.requestedAt'))
            FROM ranked r WHERE r.rank=1
            """
        let children = """
            SELECT a.subagent_id, COALESCE(a.driver,a.provider),
                   COALESCE(json_extract(a.payload_json,'$.modelSelection.model'),
                            json_extract(a.payload_json,'$.model')),
                   a.status, a.thread_id, NULL, NULL
            FROM orchestration_v2_projection_subagents a
            JOIN orchestration_v2_projection_threads t ON t.thread_id=a.thread_id
            WHERE a.status IN \(live) AND a.completed_at IS NULL
                AND t.archived_at IS NULL AND t.deleted_at IS NULL
            """
        guard let rootRows = rows(connection, sql: roots), let childRows = rows(connection, sql: children) else { return nil }
        let dateParser = ISO8601DateFormatter()
        let fractionalDateParser = ISO8601DateFormatter()
        fractionalDateParser.formatOptions.insert(.withFractionalSeconds)
        let events = (rootRows + childRows).compactMap { values -> ScreenEvent? in
            guard let id = values[0], let provider = AgentProvider(name: values[1] ?? "", model: values[2] ?? "") else { return nil }
            let waiting = values[3] == "waiting"
            let preparatory = ["queued", "starting", "preparing"].contains(values[3] ?? "")
            let caption = preparatory ? "Starting" : activity(values[5]).rawValue
            let child = values[4] != nil
            return ScreenEvent(provider: provider.rawValue, id: EventInbox.hash("T3:\(child ? "child" : "root"):\(id)"),
                               state: waiting ? "attention" : "work", detail: waiting ? "" : caption, date: now,
                               parentID: values[4].map { EventInbox.hash("T3:root:\($0)") },
                               turnStartedAt: values[6].flatMap { fractionalDateParser.date(from: $0) ?? dateParser.date(from: $0) })
        }
        let native = """
            SELECT provider, json_extract(payload_json,'$.nativeThreadRef.nativeId')
            FROM orchestration_v2_projection_provider_threads
            WHERE provider IN ('codex','claudeAgent')
            """
        let nativeChildren = """
            SELECT COALESCE(a.driver,a.provider),
                   json_extract(p.payload_json,'$.nativeThreadRef.nativeId'),
                   json_extract(a.payload_json,'$.nativeTaskRef.nativeId')
            FROM orchestration_v2_projection_subagents a
            JOIN orchestration_v2_projection_runs r ON r.run_id=a.run_id
            JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id=r.provider_thread_id
            WHERE a.provider IN ('codex','claudeAgent')
            """
        let aliases = (rows(connection, sql: native) ?? []).compactMap { row -> String? in
            guard let driver = row[0], let provider = AgentProvider(name: driver), let id = row[1] else { return nil }
            return EventInbox.hash("\(provider.rawValue):\(id)")
        } + (rows(connection, sql: nativeChildren) ?? []).compactMap { row -> String? in
            guard let driver = row[0], let provider = AgentProvider(name: driver), let id = row[1], let child = row[2] else { return nil }
            return EventInbox.hash("\(provider.rawValue):\(id):agent:\(child)")
        }
        return HarnessSnapshot(events: events, aliases: Set(aliases))
    }

    private static func rows(_ db: OpaquePointer, sql: String) -> [[String?]]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        var result: [[String?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return result
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { index in
                    sqlite3_column_text(statement, index).map { String(cString: $0) }
                })
            default: return nil
            }
        }
    }

    private static func activity(_ type: String?) -> AgentCaption {
        switch type {
        case "command_execution": .running
        case "file_change": .editing
        case "web_search": .researching
        case "dynamic_tool", "mcp_tool_call": .tool
        case "subagent": .delegating
        default: .thinking
        }
    }
}
