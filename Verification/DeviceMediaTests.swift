import XCTest
import CryptoKit
import AVFoundation
import ImageIO
import PDFKit
@testable import SwarmTracker

final class DeviceMediaTests: XCTestCase {
    func testPrivateReadAndActualDecoders() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let media = root.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for (name, ext, kind) in [("DemoPreview","png",ArtifactKind.image),("DemoAnimation","mp4",.video),("DemoReport","pdf",.pdf)] {
            let bundled = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: ext))
            let bytes = try Data(contentsOf: bundled)
            let digest = SHA256.hash(data: bytes).map { String(format:"%02x",$0) }.joined()
            let ref = try XCTUnwrap(FolderMediaReference("media/" + digest + "." + ext, kind: kind))
            let file = media.appendingPathComponent(ref.filename)
            try bytes.write(to: file, options: .atomic)
            let checked = try FollowFolderReader.media(in: root, ref: ref)
            XCTAssertEqual(checked, bytes)
            try TrackerStore.validateMedia(checked, kind: kind, suffix: ext)
            if kind == .image { XCTAssertNotNil(UIImage(data: checked)?.cgImage) }
            if kind == .pdf { XCTAssertGreaterThan(PDFDocument(data:checked)?.pageCount ?? 0, 0) }
            if kind == .video {
                let asset = AVURLAsset(url: file)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                XCTAssertFalse(tracks.isEmpty)
                let frame = try await AVAssetImageGenerator(asset:asset).image(at:.zero)
                XCTAssertGreaterThan(frame.image.width, 0)
            }
            try Data("changed".utf8).write(to:file,options:.atomic)
            XCTAssertThrowsError(try FollowFolderReader.media(in:root,ref:ref))
        }
    }
}
