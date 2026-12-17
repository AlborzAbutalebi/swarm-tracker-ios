import Foundation
import XCTest
@testable import SwarmCore

final class SwarmCoreTests: XCTestCase {
    private func sample(workers: Int = 1, status: String = "running") throws -> Data {
        let workers = (0..<workers).map { index -> [String: Any] in
            ["id": "worker_\(index)", "name": "Worker \(index)", "assignment": "Publish only approved results",
             "status": status, "model": "Example model", "effort": "high",
             "updatedAt": "2026-01-05T12:30:00Z",
             "milestones": [
                ["id": "milestone_\(index)", "title": "Update", "body": "Example",
                 "at": "2026-01-05T12:15:00.123Z", "kind": "finding", "artifacts": [
                    ["id": "artifact_\(index)", "title": "Approved screenshot", "kind": "image"]
                 ]]
             ]]
        }
        return try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "scope": "dot-swarm", "origin": "sample",
            "generatedAt": "2026-01-05T12:40:00Z",
            "swarms": [["id": "swarm_1", "title": "Sample", "summary": "Example", "workers": workers]]
        ], options: [.sortedKeys])
    }

    private func replacing(_ data: Data, _ old: String, _ new: String) -> Data {
        Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: old, with: new).utf8)
    }

    func testReadsValidSampleWithDatesAndMedia() throws {
        let snapshot = try SnapshotCodec.decode(sample())
        XCTAssertEqual(snapshot.origin, .sample)
        XCTAssertEqual(snapshot.swarms[0].workers[0].status, .running)
        XCTAssertEqual(snapshot.swarms[0].workers[0].milestones[0].artifacts[0].kind, .image)
    }

    func testSupportsMoreThanSixWorkers() throws {
        XCTAssertEqual(try SnapshotCodec.decode(sample(workers: 120)).swarms[0].workers.count, 120)
    }

    func testEmptyWorkerList() throws {
        XCTAssertTrue(try SnapshotCodec.decode(sample(workers: 0)).swarms[0].workers.isEmpty)
    }

    func testRejectsBadScopeAndDuplicateID() throws {
        let valid = try sample()
        XCTAssertThrowsError(try SnapshotCodec.decode(replacing(valid, "dot-swarm", "codex-work")))
        XCTAssertThrowsError(try SnapshotCodec.decode(replacing(valid, "artifact_0", "worker_0")))
        XCTAssertThrowsError(try SnapshotCodec.decode(replacing(valid, "artifact_0", "../asset")))
    }

    func testRejectsUnsafeLinkAndMalformedDate() throws {
        let valid = try sample()
        let bad = #"{"id":"new","kind":"link","title":"Link","url":"http://my.example/report"}"#
        let decoded = String(decoding: valid, as: UTF8.self)
        let wrong = decoded.replacingOccurrences(of: #"{"id":"artifact_0","kind":"image","title":"Approved screenshot"}"#, with: bad)
        XCTAssertNotEqual(wrong, decoded)
        XCTAssertThrowsError(try SnapshotCodec.decode(Data(wrong.utf8)))
        XCTAssertThrowsError(try SnapshotCodec.decode(replacing(valid, "2026-01-05T12:40:00Z", "not a date")))
        XCTAssertThrowsError(try SnapshotCodec.decode(sample(status: "undefined")))
        XCTAssertThrowsError(try SnapshotCodec.decode(Data(repeating: 0, count: SnapshotCodec.maxBytes + 1)))
    }

    func testRequiresHTTPSAndScopesOriginByPortAndHost() throws {
        let original = try XCTUnwrap(FeedAddress.endpoint(from: " https://team.example/feed.json "))
        let sameHost = try XCTUnwrap(URL(string: "https://TEAM.example:443/file.pdf?x=1"))
        let otherPort = try XCTUnwrap(URL(string: "https://team.example:444/file.pdf"))
        let lookalike = try XCTUnwrap(URL(string: "https://team.example.other.example/file.pdf"))
        let plainHTTP = try XCTUnwrap(URL(string: "http://team.example/file.pdf"))
        XCTAssertTrue(FeedAddress.sameOrigin(original, sameHost))
        XCTAssertFalse(FeedAddress.sameOrigin(original, otherPort))
        XCTAssertFalse(FeedAddress.sameOrigin(original, lookalike))
        XCTAssertFalse(FeedAddress.sameOrigin(original, plainHTTP))
        XCTAssertNil(FeedAddress.endpoint(from: "https://person:secret@team.example/feed.json"))
        XCTAssertNil(FeedAddress.endpoint(from: "https://team.example/feed.json?token=secret"))
        XCTAssertNil(FeedAddress.endpoint(from: "https://team.example/feed.json#ref"))
    }
}
