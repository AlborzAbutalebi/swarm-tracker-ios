import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum WorkerStatus: String, Codable, CaseIterable, Sendable {
    case queued, running, paused, blocked, completed
    public var label: String { rawValue.capitalized }
}

public enum MilestoneKind: String, Codable, Sendable {
    case update, finding, blocker, deliverable
    public var label: String { rawValue.capitalized }
}

public enum ArtifactKind: String, Codable, Sendable {
    case image, video, pdf, link
    public var fileExtension: String {
        switch self {
        case .image: return "image"
        case .video: return "mp4"
        case .pdf: return "pdf"
        case .link: return ""
        }
    }
}

public struct SwarmSnapshot: Codable, Sendable {
    public let schemaVersion: Int
    public let scope: String
    public let origin: Origin
    public let generatedAt: Date
    public let swarms: [Swarm]

    public enum Origin: String, Codable, Sendable { case sample, dot }
}

public struct Swarm: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let workers: [Worker]
}

public struct Worker: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let assignment: String
    public let model: String
    public let effort: String
    public let status: WorkerStatus
    public let updatedAt: Date
    public let presentationSlot: Int?
    public let archivedAt: Date?
    public let milestones: [Milestone]
}

public struct Milestone: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    public let at: Date
    public let kind: MilestoneKind
    public let artifacts: [Artifact]
}

public struct Artifact: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kind: ArtifactKind
    // Optional for media imported locally; required for a user-opened link.
    public let url: URL?
    /// Content-addressed, optional v1 extension. Only an explicitly followed folder may resolve it.
    public let relativePath: String?
}

public enum SnapshotError: Error, LocalizedError {
    case tooLarge, unsupportedVersion, wrongScope, invalidIdentifier, duplicateIdentifier
    case unsafeURL, missingURL, invalidMediaReference, emptyTitle, olderSnapshot, sampleFeed

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "The update file exceeds 5 MB."
        case .unsupportedVersion: return "This snapshot version is not supported."
        case .wrongScope: return "This file is not a Dot swarm snapshot."
        case .invalidIdentifier: return "A snapshot item uses an invalid identifier."
        case .duplicateIdentifier: return "Two snapshot items use the same identifier."
        case .unsafeURL: return "An artifact has an unsafe or unsupported URL."
        case .invalidMediaReference: return "An attachment has an invalid private media reference."
        case .missingURL: return "A link artifact is missing its address."
        case .emptyTitle: return "An item has no title."
        case .olderSnapshot: return "This update is older than the snapshot already on this device."
        case .sampleFeed: return "The configured feed returned sample data, not a Dot update."
        }
    }
}

public enum SnapshotCodec {
    public static let maxBytes = 5_000_000
    public static func decode(_ data: Data) throws -> SwarmSnapshot {
        guard data.count <= maxBytes else { throw SnapshotError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let date = ISO8601DateFormatter()
            date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let result = date.date(from: value) { return result }
            date.formatOptions = [.withInternetDateTime]
            if let result = date.date(from: value) { return result }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected ISO 8601 date")
        }
        let value = try decoder.decode(SwarmSnapshot.self, from: data)
        guard value.schemaVersion == 1 else { throw SnapshotError.unsupportedVersion }
        guard value.scope == "dot-swarm" else { throw SnapshotError.wrongScope }
        var ids: Set<String> = []
        func check(_ id: String, title: String) throws {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
            guard (1...100).contains(id.utf8.count),
                  id.unicodeScalars.allSatisfy(allowed.contains) else {
                throw SnapshotError.invalidIdentifier
            }
            guard ids.insert(id).inserted else { throw SnapshotError.duplicateIdentifier }
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SnapshotError.emptyTitle
            }
        }
        for swarm in value.swarms {
            try check(swarm.id, title: swarm.title)
            for worker in swarm.workers {
                try check(worker.id, title: worker.name)
                if let slot = worker.presentationSlot, !(1...1_000_000_000).contains(slot) { throw SnapshotError.invalidIdentifier }
                for milestone in worker.milestones {
                    try check(milestone.id, title: milestone.title)
                    for artifact in milestone.artifacts {
                        try check(artifact.id, title: artifact.title)
                        if let path = artifact.relativePath {
                            guard artifact.url == nil, FolderMediaReference(path, kind: artifact.kind) != nil else {
                                throw SnapshotError.invalidMediaReference
                            }
                        }
                        if let url = artifact.url {
                            guard FeedAddress.isHTTPS(url) else { throw SnapshotError.unsafeURL }
                        } else if artifact.kind == .link {
                            throw SnapshotError.missingURL
                        }
                    }
                }
            }
        }
        return value
    }
}

public enum FeedAddress {
    public static func isHTTPS(_ url: URL) -> Bool {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return c.scheme?.lowercased() == "https" && c.host?.isEmpty == false
            && c.user == nil && c.password == nil && c.fragment == nil
    }

    public static func endpoint(from text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              isHTTPS(url), url.query == nil else { return nil }
        return url
    }

    public static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        isHTTPS(a) && isHTTPS(b)
            && a.host?.lowercased() == b.host?.lowercased()
            && (a.port ?? 443) == (b.port ?? 443)
    }
}


/// There is no free-form filename, URL, or nesting. The digest is also verified before preview.
public struct FolderMediaReference: Sendable {
    public let filename: String
    public let digest: String
    public let suffix: String

    public init?(_ path: String, kind: ArtifactKind) {
        guard path.hasPrefix("media/") else { return nil }
        let file = String(path.dropFirst(6))
        let parts = file.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].utf8.count == 64,
              parts[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let ext = String(parts[1])
        switch (kind, ext) {
        case (.image, "png"), (.image, "jpg"), (.video, "mp4"), (.pdf, "pdf"): break
        default: return nil
        }
        filename = file; digest = String(parts[0]); suffix = ext
    }
}

public enum FolderMediaError: Error, LocalizedError {
    case unavailable, untrusted, size, changed, inactive, rootUnavailable, directoryUnavailable, coordination, downloading, accessDenied
    public var errorDescription: String? {
        switch self {
        case .rootUnavailable: return "The followed folder is not available. Reopen it in Sources."
        case .directoryUnavailable: return "Waiting for the media folder to appear on this device."
        case .coordination: return "The Files provider is still preparing this attachment."
        case .downloading: return "Downloading this attachment from iCloud. The app will retry."
        case .accessDenied: return "The Files provider could not open this attachment yet."
        case .unavailable: return "This file hasn’t arrived on this device yet. Check your connection and retry."
        case .untrusted: return "This attachment is not a supported regular file in the followed folder."
        case .size: return "The attachment is empty or exceeds the 50 MB limit."
        case .changed: return "The file doesn’t match the published attachment. Wait for it to sync and retry."
        case .inactive: return "Follow the folder containing this snapshot to open its private attachments."
        }
    }
}

/// Descriptor-relative opens pin both directories and never follow symlinks, even during a rename.
public enum ConfinedMediaReader {
    public static let maxBytes = 50_000_000

    public static func read(in folder: URL, ref: FolderMediaReference, maxBytes: Int = maxBytes) throws -> Data {
        guard folder.isFileURL else { throw FolderMediaError.untrusted }
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw FolderMediaError.rootUnavailable }
        defer { close(root) }
        let directory = openat(root, "media", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else {
            throw errno == ENOENT ? FolderMediaError.directoryUnavailable : (errno == EACCES || errno == EPERM) ? FolderMediaError.accessDenied : FolderMediaError.untrusted
        }
        defer { close(directory) }
        let media = openat(directory, ref.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard media >= 0 else { throw errno == ENOENT ? FolderMediaError.unavailable : FolderMediaError.untrusted }
        let handle = FileHandle(fileDescriptor: media, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(media, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1 else { throw FolderMediaError.untrusted }
        guard (1...Int64(maxBytes)).contains(Int64(info.st_size)) else { throw FolderMediaError.size }
        var data = Data()
        while data.count <= maxBytes,
              let chunk = try handle.read(upToCount: min(65_536, maxBytes + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
        }
        guard !data.isEmpty, data.count <= maxBytes else { throw FolderMediaError.size }
        return data
    }
}
