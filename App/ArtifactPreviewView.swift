import SwiftUI
import UIKit
import AVKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
struct ArtifactPreviewView: View {
    @EnvironmentObject private var store: TrackerStore
    let artifact: Artifact
    @State private var local: URL?
    @State private var video: AVPlayer?
    @State private var busy = false
    @State private var importing = false
    @State private var message: String?

    private var acceptedFiles: [UTType] {
        switch artifact.kind {
        case .image: return [.png, .jpeg, .heic, .gif]
        case .video: return [.mpeg4Movie, .quickTimeMovie]
        case .pdf: return [.pdf]
        case .link: return []
        }
    }

    var body: some View {
        Group {
            if let local {
                switch artifact.kind {
                case .image:
                    if let image = UIImage(contentsOfFile: local.path) {
                        ScrollView([.vertical, .horizontal]) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .containerRelativeFrame(.horizontal)
                                .accessibilityLabel(artifact.title)
                        }
                    } else {
                        Text("The selected image could not be displayed.")
                    }
                case .video:
                    if let video { VideoPlayer(player: video).accessibilityLabel(artifact.title) }
                case .pdf:
                    PDFPreview(url: local).accessibilityLabel(artifact.title)
                case .link: EmptyView()
                }
            } else {
                ContentUnavailableView {
                    Label("Preview unavailable", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text(message ?? (artifact.relativePath == nil ? "Import the approved file from Files, or fetch it from your private feed if available." : "Opening the published attachment from your followed folder."))
                } actions: {
                    if busy { ProgressView("Loading approved file") }
                    if artifact.relativePath != nil {
                        if !busy { Button("Retry") { Task { await load() } }.buttonStyle(.borderedProminent) }
                    } else {
                        Button("Choose file") { importing = true }.buttonStyle(.borderedProminent).disabled(busy)
                    }
                    if artifact.url != nil, store.mayFetchFeedMedia {
                        Button("Load from private feed") { Task { await fetch() } }.disabled(busy)
                    }
                }
            }
        }
        .navigationTitle(artifact.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: artifact.relativePath ?? artifact.id) { await load() }
        .onDisappear { video?.pause() }
        .fileImporter(isPresented: $importing, allowedContentTypes: acceptedFiles) { result in
            do { open(try store.importMedia(result.get(), for: artifact)) }
            catch { message = error.localizedDescription }
        }
    }

    private func load() async {
        if let cached = store.localMedia(artifact) { await show(cached); return }
        guard artifact.relativePath != nil else { return }
        busy = true
        defer { busy = false }
        do { try Task.checkCancellation(); await show(try await store.folderMedia(artifact)) }
        catch is CancellationError {}
        catch { if !Task.isCancelled { message = (error as? LocalizedError)?.errorDescription ?? "Could not load this attachment." } }
    }

    private func show(_ url: URL) async {
        if artifact.kind == .video {
            let asset = AVURLAsset(url: url)
            guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                message = "This video could not be played."; return
            }
        }
        guard !Task.isCancelled else { return }
        open(url)
    }

    private func open(_ url: URL) {
        local = url
        message = nil
        if artifact.kind == .video { video = AVPlayer(url: url) }
    }

    private func fetch() async {
        busy = true
        defer { busy = false }
        do { open(try await store.getMedia(artifact)) }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "This file could not be loaded." }
    }
}

private struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayDirection = .vertical
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}
