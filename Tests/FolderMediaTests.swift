import Foundation
import XCTest
@testable import SwarmCore

final class FolderMediaTests: XCTestCase {
    private let sum = String(repeating: "a", count: 64)
    func testOnlyContentAddressedTypeMatchingReferences() {
        for (kind, ext) in [(ArtifactKind.image,"png"),(.image,"jpg"),(.video,"mp4"),(.pdf,"pdf")] {
            XCTAssertEqual(FolderMediaReference("media/\(sum).\(ext)", kind: kind)?.digest, sum)
        }
        for path in ["", "/media/\(sum).png", "media/../file.png", "media/nested/\(sum).png",
                     "https://example.org/a.png", "media/\(sum).mp4", "media/\(sum.uppercased()).jpg",
                     "media/\(sum).png?token=none", "media/%2e%2e/file.png"] {
            XCTAssertNil(FolderMediaReference(path, kind: .image))
        }
        XCTAssertNil(FolderMediaReference("media/\(sum).pdf", kind: .link))
    }

    func testOldSnapshotsAndWorkerMetadataDecodeWithoutMigration() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Examples/SampleSwarm.json"))
        let sample = try SnapshotCodec.decode(data)
        XCTAssertEqual(sample.swarms[0].workers[0].presentationSlot, 1)
        XCTAssertNil(sample.swarms[0].workers[0].archivedAt)
        let pre = String(decoding: data, as: UTF8.self)
        let legacy = pre.replacingOccurrences(of: "\"presentationSlot\": 1,", with: "")
        XCTAssertNil(try SnapshotCodec.decode(Data(legacy.utf8)).swarms[0].workers[0].presentationSlot)
        let original = "\"id\": \"demo-image\""
        let withRef = pre.replacingOccurrences(of: original, with: original + ", \"relativePath\":\"media/\(sum).png\"")
        XCTAssertEqual(try SnapshotCodec.decode(Data(withRef.utf8)).swarms[0].workers[0].milestones[0].artifacts[0].relativePath, "media/\(sum).png")
        let ambiguous = withRef.replacingOccurrences(of: original, with: original + ", \"url\":\"https://example.org/photo.png\"")
        XCTAssertThrowsError(try SnapshotCodec.decode(Data(ambiguous.utf8)))
    }

    func testReadsBoundedRegularFilesAndRejectsLinksOrMissingContent() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: media, withIntermediateDirectories: false)
        let ref = try XCTUnwrap(FolderMediaReference("media/\(sum).png", kind: .image))
        let file = media.appendingPathComponent(ref.filename)
        XCTAssertThrowsError(try ConfinedMediaReader.read(in: root, ref: ref))
        try Data("demo".utf8).write(to: file)
        XCTAssertEqual(try ConfinedMediaReader.read(in: root, ref: ref), Data("demo".utf8))
        XCTAssertThrowsError(try ConfinedMediaReader.read(in: root, ref: ref, maxBytes: 3))
        let other = root.appendingPathComponent("example.data")
        try fm.moveItem(at: file, to: other)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertThrowsError(try ConfinedMediaReader.read(in: root, ref: ref))
        try fm.removeItem(at: media)
        let otherDir = root.appendingPathComponent("example-folder")
        try fm.createDirectory(at: otherDir, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: media, withDestinationURL: otherDir)
        XCTAssertThrowsError(try ConfinedMediaReader.read(in: root, ref: ref))
    }
}
