import Foundation
import SQLite3

@main
struct T3StatusTests {
    static func main() throws {
        if CommandLine.arguments.contains("--agent-event") {
            EventInbox.receive(CommandLine.arguments)
            return
        }
        if CommandLine.arguments.contains("--read-bridge") {
            let events = EventInbox.drain()
            precondition(events.count == 2 && events[0].provider == "Codex" && events[1].provider == "Codex")
            precondition(events[0].detail == "Running tests" && events[1].detail == "Thinking")
            precondition(events[1].parentID == events[0].id)
            precondition(!events[0].id.contains("local-harness-root"))
            print("PASS generic harness bridge accepts normalized captions and hashes IDs")
            return
        }
        if CommandLine.arguments.contains("--live") {
            guard let status = T3Status.read() else { throw CocoaError(.fileReadUnknown) }
            let rootProviders = Set(status.events.filter { $0.parentID == nil }.map(\.provider))
            guard rootProviders.contains("Claude"), rootProviders.contains("Codex") else {
                throw CocoaError(.fileReadUnknown)
            }
            print("PASS live T3 detects active Claude Code and OpenAI runs")
            return
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.sqlite")
        var database: OpaquePointer?
        precondition(sqlite3_open(file.path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }

        func execute(_ sql: String) {
            precondition(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
        }
        execute("""
            CREATE TABLE orchestration_v2_projection_threads(thread_id TEXT, archived_at TEXT, deleted_at TEXT);
            CREATE TABLE orchestration_v2_projection_runs(run_id TEXT, thread_id TEXT, ordinal INTEGER,
                provider TEXT, provider_thread_id TEXT, status TEXT, payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_subagents(subagent_id TEXT, thread_id TEXT,
                provider TEXT, driver TEXT, status TEXT, child_thread_id TEXT, run_id TEXT, completed_at TEXT, payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_provider_threads(provider_thread_id TEXT, provider TEXT, payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_turn_items(run_id TEXT, node_id TEXT, type TEXT, status TEXT, ordinal INTEGER);
            INSERT INTO orchestration_v2_projection_threads VALUES
                ('a',NULL,NULL),('b',NULL,NULL),('child',NULL,NULL),('archived','done',NULL),('other',NULL,NULL);
            INSERT INTO orchestration_v2_projection_runs VALUES
                ('openai-run','a',1,'pi','p','running','{"rootNodeId":"root","startedAt":"2026-11-27T12:00:00.000Z","modelSelection":{"model":"openai/gpt-6-sol"}}'),
                ('queued','a',2,'pi','p','queued','{"modelSelection":{"model":"anthropic/claude-fable-5"}}'),
                ('claude-run','b',1,'claudeAgent','q','running','{}'),
                ('child-run','child',1,'codex','r','running','{}'),
                ('archived-run','archived',1,'codex','r','running','{}'),
                ('unsupported','other',1,'other','r','running','{"modelSelection":{"model":"gemini-pro"}}');
            INSERT INTO orchestration_v2_projection_subagents VALUES
                ('agent','a','codex','codex','running','child','openai-run',NULL,'{"nativeTaskRef":{"nativeId":"native-child"}}'),
                ('old','b','claudeAgent','claudeAgent','completed',NULL,'claude-run','done','{}');
            INSERT INTO orchestration_v2_projection_provider_threads VALUES
                ('p','codex','{"nativeThreadRef":{"nativeId":"native-session"}}'),('q','claudeAgent','{}');
            INSERT INTO orchestration_v2_projection_turn_items VALUES ('openai-run','root','file_change','running',1);
            """)

        let now = Date()
        guard let snapshot = T3Status.read(from: file, now: now) else { preconditionFailure("T3 metadata query failed") }
        precondition(snapshot.events.count == 3)
        precondition(snapshot.events.contains { $0.provider == "Codex" && $0.detail == "Editing code" && $0.turnStartedAt != nil })
        precondition(snapshot.events.contains { $0.provider == "Claude" && $0.parentID == nil })
        precondition(snapshot.events.contains { $0.provider == "Codex" && $0.parentID != nil })
        precondition(snapshot.aliases.contains(EventInbox.hash("Codex:native-session")))
        precondition(snapshot.aliases.contains(EventInbox.hash("Codex:native-session:agent:native-child")))
        let activity = ScreenEvent(provider: "Codex", id: EventInbox.hash("Codex:native-session"),
                                   state: "work", detail: "Thinking", date: now)
        var display = SessionDisplay()
        display.consume([activity], now: now)
        display.replaceHarness(snapshot, now: now)
        let result = display.frame(mode: .activity, mascot: true, now: now).agents
        precondition(result.claude == 1 && result.openAI == 2 && result.openAISubagents == 1)
        execute("UPDATE orchestration_v2_projection_runs SET status='completed'; UPDATE orchestration_v2_projection_subagents SET status='completed';")
        guard let ended = T3Status.read(from: file, now: now) else { preconditionFailure("T3 reread failed") }
        display.replaceHarness(ended, now: now)
        precondition(display.frame(mode: .activity, mascot: true, now: now).agents.rows.isEmpty)
        print("PASS T3 active provider, queued run precedence, subagents, read-only snapshot and CLI deduplication")
    }
}
