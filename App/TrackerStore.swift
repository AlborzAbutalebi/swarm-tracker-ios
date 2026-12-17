import Foundation
import SwiftUI
import Security
import UniformTypeIdentifiers
import ImageIO
import PDFKit
import CryptoKit
import AVFoundation

enum SourceType: String {
    case sample = "Sample"
    case imported = "Imported snapshot"
    case feed = "Private feed"
    case followedFolder = "Followed folder"
}

enum TrackerError: LocalizedError {
    case address, token, response(Int), insecureArtifact, mediaSize, mediaType, expiredConfiguration
    var errorDescription: String? {
        switch self {
        case .address: return "Enter an HTTPS feed address without credentials, a query, or a fragment."
        case .token: return "Enter a bearer token for your private feed."
        case .response(let code): return "The feed or file request failed (HTTP \(code)). Redirects are not followed."
        case .insecureArtifact: return "Remote media must be hosted on the same HTTPS origin as your configured feed."
        case .mediaSize: return "This file exceeds the 50 MB attachment limit."
        case .mediaType: return "Select a valid PNG/JPEG/HEIC/GIF image, H.264 MP4/MOV video or PDF, matching the attachment type."
        case .expiredConfiguration: return "The source changed during this request. Try again."
        }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum FeedToken {
    private static let service = "com.swarmtracker.private-feed"
    private static func query(for endpoint: URL) -> [String: Any] {
        let account = SHA256.hash(data: Data(endpoint.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func save(_ value: String, for endpoint: URL) throws {
        let bytes = Data(value.utf8)
        let status = SecItemUpdate(query(for: endpoint) as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query(for: endpoint)
            attributes[kSecValueData as String] = bytes
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let inserted = SecItemAdd(attributes as CFDictionary, nil)
            guard inserted == errSecSuccess else { throw failure(inserted) }
        } else if status != errSecSuccess {
            throw failure(status)
        }
    }

    static func read(for endpoint: URL) -> String? {
        var attributes = query(for: endpoint)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear(for endpoint: URL) {
        SecItemDelete(query(for: endpoint) as CFDictionary)
    }

    private static func failure(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Could not save this token in the iPhone Keychain."])
    }
}

enum FollowFolderError: LocalizedError {
    case noAccess, missingFile, invalidFile, unreadableFile

    var errorDescription: String? {
        switch self {
        case .noAccess: return "Cannot reopen the selected folder. Choose it again in Sources."
        case .missingFile: return "Waiting for swarm-snapshot.json in the selected folder."
        case .invalidFile: return "swarm-snapshot.json must be a regular file, not a shortcut or folder."
        case .unreadableFile: return "Could not read the snapshot. The last loaded data is still visible."
        }
    }
}

enum FollowFolderReader {
    static let filename = "swarm-snapshot.json"

    static func bookmark(for url: URL) throws -> Data {
        guard url.startAccessingSecurityScopedResource() else { throw FollowFolderError.noAccess }
        defer { url.stopAccessingSecurityScopedResource() }
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw FollowFolderError.noAccess
        }
        return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func read(bookmark: Data) throws -> (data: Data, renewedBookmark: Data?) {
        var stale = false
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        } catch { throw FollowFolderError.noAccess }
        guard folder.startAccessingSecurityScopedResource() else { throw FollowFolderError.noAccess }
        defer { folder.stopAccessingSecurityScopedResource() }
        let data = try readSelectedDirectory(folder)
        let refreshed = stale
            ? try? folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            : nil
        return (data, refreshed)
    }

    /// Keep security scope active until macOS/iOS has coordinated the bytes into memory.
    static func media(bookmark: Data, ref: FolderMediaReference, limit: Int = ConfinedMediaReader.maxBytes) throws -> Data {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
              root.startAccessingSecurityScopedResource() else { throw FollowFolderError.noAccess }
        defer { root.stopAccessingSecurityScopedResource() }
        return try media(in: root, ref: ref, limit: limit)
    }

    static func media(in root: URL, ref: FolderMediaReference, limit: Int = ConfinedMediaReader.maxBytes) throws -> Data {
        let folder = root.appendingPathComponent("media", isDirectory: true)
        let candidate = folder.appendingPathComponent(ref.filename)
        guard let directory = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              directory.isDirectory == true else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: folder)
            throw FolderMediaError.directoryUnavailable
        }
        guard directory.isSymbolicLink != true else { throw FolderMediaError.untrusted }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        if let attrs = try? candidate.resourceValues(forKeys: keys) {
            guard attrs.isSymbolicLink != true else { throw FolderMediaError.untrusted }
            if attrs.isUbiquitousItem == true, attrs.ubiquitousItemDownloadingStatus == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: candidate)
                throw FolderMediaError.downloading
            }
        }
        // The coordinator asks the Files provider to materialize the exact item. Never open its
        // callback URL directly: re-open by pinned directory descriptors, then compare its digest.
        var coordError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: candidate, options: [],
                                                         error: &coordError) { _ in
            result = Result { try ConfinedMediaReader.read(in: root, ref: ref, maxBytes: limit) }
        }
        guard let result else { throw FolderMediaError.coordination }
        let data = try result.get()
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == ref.digest else {
            throw FolderMediaError.changed
        }
        return data
    }

    // Resolve the child path anew each poll: an atomic rename can replace its inode.
    // The caller holds the folder's security scope across the entire coordinated read.
    static func readSelectedDirectory(_ directory: URL) throws -> Data {
        let file = directory.appendingPathComponent(filename, isDirectory: false)
        var coordinationError: NSError?
        var value: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [],
                                                         error: &coordinationError) { coordinated in
            value = Result {
                let properties = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true else {
                    throw FollowFolderError.invalidFile
                }
                guard properties.fileSize ?? 0 <= SnapshotCodec.maxBytes else { throw SnapshotError.tooLarge }
                let handle = try FileHandle(forReadingFrom: coordinated)
                defer { try? handle.close() }
                // Stop at the cap even if a non-cooperating writer changed file size.
                var data = Data()
                while data.count <= SnapshotCodec.maxBytes,
                      let chunk = try handle.read(upToCount: min(65_536, SnapshotCodec.maxBytes + 1 - data.count)),
                      !chunk.isEmpty {
                    data.append(chunk)
                }
                guard data.count <= SnapshotCodec.maxBytes else { throw SnapshotError.tooLarge }
                return data
            }
        }
        if let value {
            do { return try value.get() }
            catch {
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(nsError.code) {
                    throw FollowFolderError.missingFile
                }
                throw error
            }
        }
        if let coordinationError,
           coordinationError.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(coordinationError.code) {
            throw FollowFolderError.missingFile
        }
        throw FollowFolderError.unreadableFile
    }
}

/// Foreground-only acceleration. File providers may coalesce/drop notifications, so the timer remains.
final class FolderChangePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let changed: @Sendable () -> Void
    private var registered = false

    init?(bookmark: Data, changed: @escaping @Sendable () -> Void) {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
              folder.startAccessingSecurityScopedResource() else { return nil }
        self.presentedItemURL = folder
        self.changed = changed
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .utility
        presentedItemOperationQueue = queue
        super.init()
        NSFileCoordinator.addFilePresenter(self)
        registered = true
    }
    func stop() {
        guard registered else { return }
        registered = false
        NSFileCoordinator.removeFilePresenter(self)
        presentedItemURL?.stopAccessingSecurityScopedResource()
    }
    func presentedItemDidChange() { changed() }
    func presentedSubitemDidAppear(at url: URL) { if url.lastPathComponent == FollowFolderReader.filename { changed() } }
    func presentedSubitemDidChange(at url: URL) { if url.lastPathComponent == FollowFolderReader.filename { changed() } }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        if [oldURL.lastPathComponent, newURL.lastPathComponent].contains(FollowFolderReader.filename) { changed() }
    }
}

@MainActor
final class TrackerStore: ObservableObject {
    @Published private(set) var snapshot: SwarmSnapshot?
    @Published private(set) var displayNumbers: [String: Int] = [:]
    @Published private(set) var source: SourceType = .sample
    @Published private(set) var feedURL: URL?
    @Published private(set) var followsFolder = false
    @Published private(set) var lastChecked: Date?
    @Published private(set) var refreshing = false
    @Published private(set) var errorText: String?
    private var generation = UUID()
    private var installedFeedURL: URL?
    private var folderDigest: Data?
    private var acceptedFolderDate: Date?
    private let folderSourceKey = "SwarmFeed.followFolderSource.v1"
    private let followFolderKey = "SwarmFeed.followFolderBookmark.v1"
    private let fm = FileManager.default
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private let endpointKey = "SwarmFeed.endpoint.v1"
    private let sourceKey = "SwarmFeed.snapshotSource.v1"
    private let snapshotOriginKey = "SwarmFeed.snapshotOrigin.v1"
    private let maxMediaBytes = 50_000_000

    private var storage: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SwarmTracker", isDirectory: true)
    }
    private var snapshotsFile: URL { storage.appendingPathComponent("snapshot.json") }
    private var mediaDirectory: URL { storage.appendingPathComponent("artifacts", isDirectory: true) }

    init() {
        let prefs = UserDefaults.standard
        followsFolder = prefs.data(forKey: followFolderKey) != nil
        if followsFolder, prefs.string(forKey: folderSourceKey) == nil {
            prefs.set(UUID().uuidString, forKey: folderSourceKey)
        }
        if let text = prefs.string(forKey: endpointKey) { feedURL = FeedAddress.endpoint(from: text) }
        if let text = prefs.string(forKey: snapshotOriginKey) {
            installedFeedURL = FeedAddress.endpoint(from: text)
        }
        if let stored = try? Data(contentsOf: snapshotsFile),
           let value = try? SnapshotCodec.decode(stored) {
            snapshot = value
            source = SourceType(rawValue: prefs.string(forKey: sourceKey) ?? "")
                ?? (value.origin == .sample ? .sample : .imported)
            updateNumbers(value)
            if followsFolder && source == .followedFolder {
                acceptedFolderDate = value.generatedAt
            }
        } else {
            restoreSample()
        }
    }

    func restoreSample() {
        generation = UUID()
        if let url = Bundle.main.url(forResource: "SampleSwarm", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? SnapshotCodec.decode(data) {
            snapshot = decoded
            source = .sample
            installedFeedURL = nil
            updateNumbers(decoded)
            lastChecked = nil
            errorText = nil
        } else {
            errorText = "The bundled sample could not be opened."
        }
    }

    func importSnapshot(_ url: URL) throws {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= SnapshotCodec.maxBytes else { throw SnapshotError.tooLarge }
        let data = try Data(contentsOf: url)
        let value = try SnapshotCodec.decode(data)
        if value.origin == .dot, source == .imported, let old = snapshot,
           value.generatedAt < old.generatedAt {
            throw SnapshotError.olderSnapshot
        }
        generation = UUID()
        try install(data, value: value, source: value.origin == .sample ? .sample : .imported)
    }

    func configureFeed(url: String, token: String) throws {
        guard let endpoint = FeedAddress.endpoint(from: url) else { throw TrackerError.address }
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = clean.utf8.allSatisfy { $0 >= 33 && $0 <= 126 }
        guard !clean.isEmpty, clean.utf8.count <= 4_096, valid else { throw TrackerError.token }
        try FeedToken.save(clean, for: endpoint)
        if followsFolder { stopFollowingFolder() }
        if let previous = feedURL, previous != endpoint { FeedToken.clear(for: previous) }
        UserDefaults.standard.set(endpoint.absoluteString, forKey: endpointKey)
        generation = UUID()
        lastChecked = nil
        errorText = nil
        feedURL = endpoint
    }

    func disableFeed() {
        generation = UUID()
        if let endpoint = feedURL { FeedToken.clear(for: endpoint) }
        UserDefaults.standard.removeObject(forKey: endpointKey)
        feedURL = nil
        lastChecked = nil
        errorText = nil
    }

    func clearOnDevice() throws {
        disableFeed()
        stopFollowingFolder()
        if fm.fileExists(atPath: storage.path) { try fm.removeItem(at: storage) }
        try? fm.removeItem(at: availabilityFile)
        UserDefaults.standard.removeObject(forKey: sourceKey)
        UserDefaults.standard.removeObject(forKey: snapshotOriginKey)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("SwarmFeed.workerNumbers.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        displayNumbers = [:]
        restoreSample()
    }

    func watchWhileOpen() -> FolderChangePresenter? {
        guard followsFolder, let bookmark = UserDefaults.standard.data(forKey: followFolderKey) else { return nil }
        let started = generation
        return FolderChangePresenter(bookmark: bookmark) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == started else { return }
                await self.refresh()
            }
        }
    }

    /// For old snapshots without an explicit presentation slot, keep a source-local worker number
    /// stable across polls and launches. A worker number does not claim to be a platform runtime slot.
    private func updateNumbers(_ value: SwarmSnapshot) {
        let sourceID = (source == .followedFolder ? UserDefaults.standard.string(forKey: folderSourceKey) : installedFeedURL?.absoluteString) ?? source.rawValue
        let digest = SHA256.hash(data: Data(sourceID.utf8)).map { String(format: "%02x", $0) }.joined()
        let key = "SwarmFeed.workerNumbers." + digest
        var numbers = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        var next = (numbers.values.max() ?? 0) + 1
        for swarm in value.swarms {
            for w in swarm.workers where numbers[w.id] == nil { numbers[w.id] = next; next += 1 }
        }
        if displayNumbers != numbers { displayNumbers = numbers; UserDefaults.standard.set(numbers, forKey: key) }
    }

    var refreshKey: String {
        if followsFolder { return "folder-" + generation.uuidString }
        return feedURL.map { "https-" + $0.absoluteString } ?? ""
    }

    func followFolder(_ url: URL) throws {
        let bookmark = try FollowFolderReader.bookmark(for: url)
        UserDefaults.standard.set(bookmark, forKey: followFolderKey)
        UserDefaults.standard.set(UUID().uuidString, forKey: folderSourceKey)
        generation = UUID()
        folderDigest = nil
        warmKey = ""; availability = nil; warmAttempt = .distantPast
        acceptedFolderDate = nil
        lastChecked = nil
        errorText = nil
        followsFolder = true
        // Changing folders while already following needs to restart the task.
        objectWillChange.send()
    }

    func stopFollowingFolder() {
        UserDefaults.standard.removeObject(forKey: followFolderKey)
        UserDefaults.standard.removeObject(forKey: folderSourceKey)
        generation = UUID()
        folderDigest = nil
        warmKey = ""; availability = nil; warmAttempt = .distantPast
        acceptedFolderDate = nil
        followsFolder = false
        lastChecked = nil
        errorText = nil
    }

    private func refreshFolder() async {
        guard !refreshing, let bookmark = UserDefaults.standard.data(forKey: followFolderKey) else { return }
        let started = generation
        refreshing = true
        defer { refreshing = false }
        do {
            let output = try await Task.detached(priority: .utility) {
                try FollowFolderReader.read(bookmark: bookmark)
            }.value
            try Task.checkCancellation()
            guard started == generation else { return }
            let digest = Data(SHA256.hash(data: output.data))
            if digest != folderDigest || source != .followedFolder {
                let value = try SnapshotCodec.decode(output.data)
                if let acceptedFolderDate, value.generatedAt < acceptedFolderDate { throw SnapshotError.olderSnapshot }
                try install(output.data, value: value, source: .followedFolder)
                folderDigest = digest
                acceptedFolderDate = value.generatedAt
            }
            if let renewed = output.renewedBookmark {
                UserDefaults.standard.set(renewed, forKey: followFolderKey)
            }
            lastChecked = .now
            errorText = nil
        } catch is CancellationError {
        } catch {
            guard started == generation && !Task.isCancelled else { return }
            errorText = (error as? LocalizedError)?.errorDescription ?? FollowFolderError.unreadableFile.errorDescription
        }
    }

    func refresh() async {
        if followsFolder { await refreshFolder(); if errorText == nil { await warmRecentMedia() }; return }
        guard !refreshing, let endpoint = feedURL else { return }
        guard let token = FeedToken.read(for: endpoint) else { errorText = "No feed token is configured."; return }
        let started = generation
        refreshing = true
        defer { refreshing = false }
        do {
            var request = URLRequest(url: endpoint)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (bytes, response) = try await session.bytes(for: request)
            try verify(response, origin: endpoint)
            guard response.expectedContentLength <= Int64(SnapshotCodec.maxBytes) else {
                throw SnapshotError.tooLarge
            }
            var result = Data()
            for try await byte in bytes {
                guard result.count < SnapshotCodec.maxBytes else { throw SnapshotError.tooLarge }
                result.append(byte)
            }
            try Task.checkCancellation()
            guard started == generation else { return }
            let value = try SnapshotCodec.decode(result)
            if value.origin != .dot { throw SnapshotError.sampleFeed }
            if installedFeedURL == endpoint, let existing = snapshot,
               value.generatedAt < existing.generatedAt { throw SnapshotError.olderSnapshot }
            try install(result, value: value, source: .feed, endpoint: endpoint)
            lastChecked = .now
        } catch is CancellationError {
        } catch {
            guard started == generation && !Task.isCancelled else { return }
            errorText = (error as? LocalizedError)?.errorDescription ?? "Could not refresh the private feed."
        }
    }

    private func install(_ data: Data, value: SwarmSnapshot, source: SourceType, endpoint: URL? = nil) throws {
        try ensureStorage()
        try data.write(to: snapshotsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        UserDefaults.standard.set(source.rawValue, forKey: sourceKey)
        UserDefaults.standard.set(endpoint?.absoluteString, forKey: snapshotOriginKey)
        installedFeedURL = endpoint
        self.source = source
        snapshot = value
        updateNumbers(value)
        if source != .feed { lastChecked = nil }
        errorText = nil
    }

    private func ensureStorage() throws {
        var target = storage
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? target.setResourceValues(flags)
    }

    private func verify(_ response: URLResponse, origin: URL) throws {
        guard let http = response as? HTTPURLResponse else { throw TrackerError.response(0) }
        guard (200...299).contains(http.statusCode) else { throw TrackerError.response(http.statusCode) }
        guard let url = http.url, FeedAddress.sameOrigin(url, origin) else { throw TrackerError.insecureArtifact }
    }

    var mayFetchFeedMedia: Bool { source == .feed && feedURL != nil && installedFeedURL == feedURL }

    struct Availability: Codable {
        let checkedAt: Date
        let expected: Int
        let images: Int
        let videos: Int
        let documents: Int
        let note: String?
        var ready: Int { images + videos + documents }
    }
    @Published private(set) var availability: Availability?
    private var warming = false
    private var warmKey = ""
    private var warmAttempt = Date.distantPast
    private var availabilityFile: URL {
        fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SwarmTrackerAvailability.json")
    }
    /// Bounded offline preparation for at most two recently published files. No titles, paths,
    /// identifiers or account details go into the on-device availability indicator.
    private func warmRecentMedia() async {
        guard canReadFolderMedia, !warming, let snapshot else { return }
        var items: [(Date, Artifact)] = []
        for s in snapshot.swarms { for w in s.workers { for m in w.milestones {
            for a in m.artifacts where a.relativePath != nil && a.kind != .link { items.append((m.at, a)) }
        } } }
        let recent = items.sorted { $0.0 == $1.0 ? $0.1.id < $1.1.id : $0.0 > $1.0 }.prefix(2).map(\.1)
        let key = recent.compactMap(\.relativePath).joined(separator: "\n")
        if warmKey == key, let availability, availability.ready == recent.count || Date.now.timeIntervalSince(warmAttempt) < 8 { return }
        warming = true
        defer { warming = false }
        let start = generation
        var image = 0, video = 0, pdf = 0
        var note: String?
        for a in recent {
            guard !Task.isCancelled, start == generation, canReadFolderMedia else { return }
            do {
                let url = try await folderMedia(a, limit: 8_000_000)
                if a.kind == .video {
                    let asset = AVURLAsset(url: url)
                    let tracks = try await asset.loadTracks(withMediaType: .video)
                    guard !tracks.isEmpty else { continue }
                    video += 1
                } else if a.kind == .image { image += 1 }
                else if a.kind == .pdf { pdf += 1 }
            } catch let error as FolderMediaError { note = error.errorDescription }
              catch let error as FollowFolderError { note = error.errorDescription }
              catch let error as TrackerError { note = error.errorDescription }
              catch { note = "The Files provider could not finish the read. Keep the app open and retry." }
        }
        guard !Task.isCancelled, start == generation, canReadFolderMedia else { return }
        warmKey = key; warmAttempt = .now
        let info = Availability(checkedAt: .now, expected: recent.count, images: image, videos: video, documents: pdf, note: note)
        availability = info
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(info) {
            try? data.write(to: availabilityFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    var canReadFolderMedia: Bool {
        source == .followedFolder && followsFolder && acceptedFolderDate != nil
    }

    /// Automatic only for attachments bound to this folder, never a link or an imported snapshot.
    func folderMedia(_ artifact: Artifact, limit: Int = ConfinedMediaReader.maxBytes) async throws -> URL {
        guard canReadFolderMedia,
              let path = artifact.relativePath, let ref = FolderMediaReference(path, kind: artifact.kind),
              let bookmark = UserDefaults.standard.data(forKey: followFolderKey) else { throw FolderMediaError.inactive }
        if let cached = localMedia(artifact) { return cached }
        let started = generation
        let data = try await Task.detached(priority: .utility) {
            let data = try FollowFolderReader.media(bookmark: bookmark, ref: ref, limit: limit)
            try Self.validateMedia(data, kind: artifact.kind, suffix: ref.suffix)
            return data
        }.value
        try Task.checkCancellation()
        guard started == generation, canReadFolderMedia else { throw TrackerError.expiredConfiguration }
        return try storeValidated(data, for: artifact)
    }

    func getMedia(_ artifact: Artifact) async throws -> URL {
        if let local = localMedia(artifact) { return local }
        guard artifact.kind != .link,
              let endpoint = feedURL, source == .feed, installedFeedURL == endpoint,
              let url = artifact.url, FeedAddress.sameOrigin(url, endpoint),
              let token = FeedToken.read(for: endpoint) else { throw TrackerError.insecureArtifact }
        let started = generation
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (download, response) = try await session.download(for: request)
        try verify(response, origin: endpoint)
        try Task.checkCancellation()
        guard started == generation else { throw TrackerError.expiredConfiguration }
        return try saveMedia(download, for: artifact)
    }

    func localMedia(_ artifact: Artifact) -> URL? {
        let target = storedMediaURL(artifact)
        if artifact.relativePath != nil && !canReadFolderMedia { return nil }
        if fm.fileExists(atPath: target.path) { return target }
        guard artifact.relativePath == nil, snapshot?.origin == .sample else { return nil }
        switch artifact.id {
        case "demo-image": return Bundle.main.url(forResource: "DemoPreview", withExtension: "png")
        case "demo-pdf": return Bundle.main.url(forResource: "DemoReport", withExtension: "pdf")
        case "demo-video": return Bundle.main.url(forResource: "DemoAnimation", withExtension: "mp4")
        default: return nil
        }
    }

    private func storedMediaURL(_ artifact: Artifact) -> URL {
        // Use a local hash only. Avoid reusing an attachment if a new feed reuses an ID.
        let origin = snapshot?.origin.rawValue ?? "dot"
        let key = [origin, installedFeedURL?.absoluteString ?? "", artifact.id,
                   artifact.kind.rawValue, artifact.url?.absoluteString ?? ""].joined(separator: "\n")
        let extended = artifact.relativePath.map {
            key + "\n" + (UserDefaults.standard.string(forKey: folderSourceKey) ?? "") + "\n" + $0
        } ?? key
        let safeName = SHA256.hash(data: Data(extended.utf8)).map { String(format: "%02x", $0) }.joined()
        return mediaDirectory.appendingPathComponent((artifact.relativePath == nil ? "" : "folder-") + safeName)
            .appendingPathExtension(artifact.relativePath.flatMap { FolderMediaReference($0, kind: artifact.kind)?.suffix } ?? artifact.kind.fileExtension)
    }

    func importMedia(_ url: URL, for artifact: Artifact) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try saveMedia(url, for: artifact)
    }

    private func saveMedia(_ url: URL, for artifact: Artifact) throws -> URL {
        let s = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard s.isRegularFile == true else { throw TrackerError.mediaType }
        guard let size = s.fileSize, size <= maxMediaBytes else { throw TrackerError.mediaSize }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try Self.validateMedia(data, kind: artifact.kind, suffix: nil)
        return try storeValidated(data, for: artifact)
    }

    nonisolated static func validateMedia(_ data: Data, kind: ArtifactKind, suffix: String?) throws {
        guard !data.isEmpty, data.count <= ConfinedMediaReader.maxBytes else { throw TrackerError.mediaSize }
        // Constrain the accepted bytes; extensions and supplied MIME types are not trusted.
        switch kind {
        case .image:
            guard let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(image),
                  ["public.jpeg", "public.png", "public.heic", "com.compuserve.gif"].contains(type as String),
                  (suffix == nil || (suffix == "png" && type as String == "public.png") || (suffix == "jpg" && type as String == "public.jpeg")),
                  let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
                  let width = props[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = props[kCGImagePropertyPixelHeight as String] as? Int,
                  (1...8192).contains(width), (1...8192).contains(height), width * height <= 32_000_000 else { throw TrackerError.mediaType }
        case .pdf:
            guard data.starts(with: Data("%PDF-".utf8)), PDFDocument(data: data) != nil else {
                throw TrackerError.mediaType
            }
        case .video:
            // Validate container signature without trying to decode arbitrary bytes at import.
            guard data.count >= 12, data[4..<8].elementsEqual("ftyp".utf8) else { throw TrackerError.mediaType }
        case .link:
            throw TrackerError.mediaType
        }
    }

    // Keep older published files available on demand without allowing many waves to fill the phone.
    // Manual imports are intentionally excluded: they may be the user's only local copy.
    private func trimFolderCache(keeping newest: URL) {
        guard let files = try? fm.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: [.fileSizeKey,.contentModificationDateKey]) else { return }
        var records: [(URL, Int, Date)] = []
        for f in files where f.lastPathComponent.hasPrefix("folder-") {
            if let m = try? f.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey]) {
                records.append((f, m.fileSize ?? 0, m.contentModificationDate ?? .distantPast))
            }
        }
        var total = records.reduce(0) { $0 + $1.1 }
        for (f, bytes, _) in records.sorted(by: { $0.2 < $1.2 }) where total > 200_000_000 && f != newest {
            do { try fm.removeItem(at: f); total -= bytes } catch { continue }
        }
    }

    private func storeValidated(_ data: Data, for artifact: Artifact) throws -> URL {
        try ensureStorage()
        try fm.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        let target = storedMediaURL(artifact)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        if artifact.relativePath != nil { trimFolderCache(keeping: target) }
        return target
    }
}
