import Foundation
import os
import Testing
@testable import UsageCore

@Suite struct FollowTests {
    /// Some clients keep a session's file open for as long as it runs, and the system tells of the change only once
    /// the file is closed.
    @Test func requestsShowUpWhileTheirFileIsStillOpen() async throws { try await follows(sessionFrom: Date()) }

    /// A session of weeks ago that is taken up again is not among the files being watched.
    @Test func requestsShowUpInAnOldSessionTakenUpAgain() async throws { try await follows(sessionFrom: Date().addingTimeInterval(-17 * 86400)) }

    private func follows(sessionFrom written: Date) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".codex/sessions/2026"), path = dir.appendingPathComponent("rollout-a.jsonl").path
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func record(_ id: String, _ at: String) -> Data {
            Data((#"{"timestamp":"2026-12-22T04:00:\#(at)Z","type":"token_usage_record","payload":{"response_id":"\#(id)","model":"gpt","usage":{"input_tokens":9,"output_tokens":7}}}"# + "\n").utf8)
        }
        let start = #"{"timestamp":"2026-12-22T04:00:00.000Z","type":"session_meta","payload":{"id":"t","cwd":"/w"}}"# + "\n" + #"{"timestamp":"2026-12-22T04:00:01.000Z","type":"turn_context","payload":{"model":"gpt"}}"# + "\n"
        try (Data(start.utf8) + record("r1", "02.000")).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: path)

        let seen = OSAllocatedUnfairLock(initialState: 0)
        let engine = try UsageEngine(home: home.path, database: home.appendingPathComponent("i.sqlite").path) { s in
            let n = s.events.count
            seen.withLock { $0 = n }
        }
        func waits(for n: Int, _ seconds: Double) async throws -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if seen.withLock({ $0 }) == n { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        engine.follow(closely: true)
        engine.start()
        #expect(try await waits(for: 1, 5))
        try await Task.sleep(for: .seconds(1.5))
        let h = FileHandle(forWritingAtPath: path)!
        h.seekToEndOfFile()
        for i in 2...3 {
            h.write(record("r\(i)", "0\(i + 2).000"))
            #expect(try await waits(for: i, 5), "request \(i) while the file is open")
        }
        try h.close()
    }
}
