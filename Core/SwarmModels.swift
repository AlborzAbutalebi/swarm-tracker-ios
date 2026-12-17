import Foundation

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
}

public enum SnapshotError: Error, LocalizedError {
    case tooLarge, unsupportedVersion, wrongScope, invalidIdentifier, duplicateIdentifier
    case unsafeURL, missingURL, emptyTitle, olderSnapshot, sampleFeed

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "The update file exceeds 5 MB."
        case .unsupportedVersion: return "This snapshot version is not supported."
        case .wrongScope: return "This file is not a Dot swarm snapshot."
        case .invalidIdentifier: return "A snapshot item uses an invalid identifier."
        case .duplicateIdentifier: return "Two snapshot items use the same identifier."
        case .unsafeURL: return "An artifact has an unsafe or unsupported URL."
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
                for milestone in worker.milestones {
                    try check(milestone.id, title: milestone.title)
                    for artifact in milestone.artifacts {
                        try check(artifact.id, title: artifact.title)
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
