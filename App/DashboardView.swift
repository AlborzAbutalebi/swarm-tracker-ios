import SwiftUI
import AVFoundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

private extension WorkerStatus {
    var icon: String {
        switch self {
        case .running: return "waveform.path.ecg"
        case .queued: return "hourglass"
        case .paused: return "pause.circle"
        case .blocked: return "exclamationmark.octagon"
        case .completed: return "checkmark.circle"
        }
    }
    var tint: Color {
        switch self {
        case .running: return .teal
        case .queued: return .indigo
        case .paused: return .secondary
        case .blocked: return .orange
        case .completed: return .green
        }
    }
}
private enum DeskFilter: String, CaseIterable {
    case active = "Active", queued = "Queued", held = "On hold", completed = "Completed", archived = "Archived", all = "All"
    func matches(_ worker: Worker) -> Bool {
        if self == .all { return true }
        if worker.archivedAt != nil { return self == .archived }
        switch self {
        case .active: return worker.status == .running
        case .queued: return worker.status == .queued
        case .held: return worker.status == .paused || worker.status == .blocked
        case .completed: return worker.status == .completed
        case .archived: return false
        case .all: return true
        }
    }
}

@MainActor
struct DashboardView: View {
    @EnvironmentObject private var store: TrackerStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = ""
    @State private var filter: DeskFilter = .active
    @State private var showingSettings = false
    @State private var importing = false
    @State private var importError: String?
    @State private var tab = 0
    private var pollKey: String { scenePhase == .active ? store.refreshKey : "" }
    private var allWorkers: [Worker] { store.snapshot?.swarms.flatMap(\.workers) ?? [] }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        hero
                        filters
                        if !(store.snapshot?.swarms ?? []).contains(where: { !matchingWorkers($0).isEmpty }) {
                            ContentUnavailableView("No \(filter == .all ? "" : filter.rawValue.lowercased() + " ")workers", systemImage: "rectangle.3.group",
                                                   description: Text("Try All to see the rest of the roster, or change your search."))
                        }
                        ForEach(store.snapshot?.swarms ?? []) { swarm in section(swarm) }
                    }.padding(.horizontal).padding(.vertical, 10)
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("Swarm Tracker")
                .searchable(text: $search, prompt: "Workers, models, or assignments")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { showingSettings = true } label: { Label("Sources and settings", systemImage: "gearshape") }
                            Button { importing = true } label: { Label("Import snapshot", systemImage: "square.and.arrow.down") }
                        } label: { Label("Sources and settings", systemImage: "ellipsis.circle") }
                    }
                }
                .refreshable { await store.refresh() }
            }
            .tabItem { Label("Agents", systemImage: "rectangle.3.group") }.tag(0)
            NavigationStack { OutputsView() }.tabItem { Label("Outputs", systemImage: "photo.stack") }.tag(1)
        }
        .tint(.teal)
        .sheet(isPresented: $showingSettings) { FeedSettingsView().environmentObject(store) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { try store.importSnapshot(result.get()) } catch { importError = error.localizedDescription }
        }
        .alert("Could not import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
        .task(id: pollKey) {
            guard !pollKey.isEmpty else { return }
            let presenter = store.watchWhileOpen()
            defer { presenter?.stop() }
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for: .seconds(store.followsFolder ? 10 : 30)) } catch { return }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Image(systemName: "dot.radiowaves.left.and.right")
                Text("CONTROL ROOM").font(.caption2.bold()).tracking(1.5)
                Spacer()
                if store.refreshing { ProgressView().tint(.white).accessibilityLabel("Checking feed") }
            }.foregroundStyle(.white.opacity(0.84))
            let n = allWorkers.filter { $0.status == .running && $0.archivedAt == nil }.count
            Text("\(n) running").font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(.white).accessibilityAddTraits(.isHeader)
            Text("\(allWorkers.filter { $0.status == .queued && $0.archivedAt == nil }.count) queued  ·  \(allWorkers.count) total")
                .font(.subheadline).foregroundStyle(.white.opacity(0.86))
            Divider().overlay(.white.opacity(0.26))
            TimelineView(.periodic(from: .now, by: 15)) { context in
                VStack(alignment: .leading, spacing: 5) {
                    Label(store.source.rawValue, systemImage: store.followsFolder ? "folder.badge.gearshape" : "tray")
                        .font(.caption.weight(.semibold))
                    if store.snapshot?.origin == .sample {
                        Text("Demo data. Connect a source to see your workers.")
                    } else {
                        if let checked = store.lastChecked {
                            Text("Last successful check: \(checked.formatted(date: .omitted, time: .standard))")
                        } else { Text("No successful check this session") }
                        if let published = store.snapshot?.generatedAt {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Image(systemName: context.date.timeIntervalSince(published) > 1800 ? "clock.badge.exclamationmark" : "clock")
                                Text("Last published \(published.formatted(.relative(presentation: .named)))")
                            }
                        }
                    }
                    if let error = store.errorText { Label(error, systemImage: "exclamationmark.triangle") }
                }.font(.caption).foregroundStyle(.white.opacity(0.91)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(19)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.17, blue: 0.23), Color(red: 0.07, green: 0.26, blue: 0.29)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ROSTER").font(.caption2.bold()).tracking(1.4).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(DeskFilter.allCases, id: \.self) { f in
                        Button { filter = f } label: {
                            HStack(spacing: 3) {
                                if filter == f { Image(systemName: "checkmark").font(.caption2.bold()); }
                                Text(f.rawValue)
                            }
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                            .background(filter == f ? Color.teal.opacity(0.17) : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                }.padding(.vertical, 3)
            }.scrollIndicators(.hidden)
        }
    }

    private func matchingWorkers(_ swarm: Swarm) -> [Worker] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return swarm.workers.filter { w in
            filter.matches(w) && (q.isEmpty || [w.name, w.assignment, w.model, swarm.title].contains { $0.localizedCaseInsensitiveContains(q) })
        }
    }
    @ViewBuilder private func section(_ swarm: Swarm) -> some View {
        let workers = matchingWorkers(swarm)
        if !workers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(swarm.title).font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(swarm.summary).font(.subheadline).foregroundStyle(.secondary)
                LazyVGrid(columns: [type.isAccessibilitySize ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 300), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(workers) { w in
                        NavigationLink { WorkerDetailView(workerID: w.id) } label: {
                            WorkerCard(worker: w, number: w.presentationSlot ?? store.displayNumbers[w.id] ?? 1)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct WorkerCard: View {
    let worker: Worker
    let number: Int
    @Environment(\.dynamicTypeSize) private var type
    private let colors: [Color] = [.teal, .indigo, .purple, .orange, .blue, .pink, .brown, .mint]
    private let marks = ["circle.grid.cross", "square.grid.2x2", "triangle", "diamond", "hexagon", "circle.hexagongrid", "circle.dotted", "square.split.diagonal.2x2"]
    private var index: Int { max(number - 1, 0) % colors.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { numberLabel; Spacer(); stateLabel }
                VStack(alignment: .leading, spacing: 4) { numberLabel; stateLabel }
            }
            Text(worker.name).font(.headline).foregroundStyle(.primary)
            Text(worker.assignment).font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { model; effort }
                VStack(alignment: .leading, spacing: 3) { model; effort }
            }.foregroundStyle(.secondary).font(.caption.weight(.semibold))
            if let last = worker.milestones.max(by: { $0.at < $1.at }) {
                Label(last.title, systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .leading) { Capsule().fill(colors[index]).frame(width: 3).padding(.vertical, 15) }
        .accessibilityElement(children: .combine)
    }
    private var numberLabel: some View {
        Label { Text("\(worker.presentationSlot == nil ? "WORKER" : "SLOT") \(String(format: "%02d", number))").tracking(0.6) }
        icon: { Image(systemName: marks[index]).foregroundStyle(colors[index]) }
        .font(.caption2.monospaced().bold())
    }
    private var stateLabel: some View {
        Label(worker.archivedAt != nil ? "Archived" : worker.status.label, systemImage: worker.archivedAt != nil ? "archivebox" : worker.status.icon)
            .font(.caption.weight(.semibold)).foregroundStyle(worker.archivedAt != nil ? Color.secondary : worker.status.tint)
    }
    private var model: some View { Label(worker.model, systemImage: "cpu") }
    private var effort: some View { Label(worker.effort, systemImage: "gauge.with.dots.needle.67percent") }
}

@MainActor
private struct WorkerDetailView: View {
    @EnvironmentObject private var store: TrackerStore
    let workerID: String

    private var worker: Worker? { store.snapshot?.swarms.lazy.flatMap(\.workers).first { $0.id == workerID } }

    var body: some View {
        Group {
            if let worker {
                List {
                    Section {
                        Text(worker.assignment)
                        Label(worker.status.label, systemImage: worker.status.icon)
                            .foregroundStyle(worker.status.tint)
                        LabeledContent("Model", value: worker.model)
                        LabeledContent("Reasoning", value: worker.effort)
                        LabeledContent("Updated") { Text(worker.updatedAt, format: .dateTime.month().day().hour().minute()) }
                    }
                    Section("Milestones") {
                        if worker.milestones.isEmpty {
                            Text("No shareable milestone in this snapshot.").foregroundStyle(.secondary)
                        }
                        ForEach(worker.milestones.sorted(by: { $0.at > $1.at })) { milestone in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(milestone.kind.label.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.teal)
                                Text(milestone.title).font(.headline)
                                Text(milestone.at, format: .dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(verbatim: milestone.body)
                                ForEach(milestone.artifacts) { artifact in
                                    if artifact.kind == .link, let url = artifact.url {
                                        Link(destination: url) { Label(artifact.title, systemImage: "arrow.up.right.square") }
                                    } else {
                                        NavigationLink {
                                            ArtifactPreviewView(artifact: artifact)
                                        } label: {
                                            Label(artifact.title, systemImage: artifact.kind == .video ? "play.rectangle" : artifact.kind == .pdf ? "doc.richtext" : "photo")
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 5)
                        }
                    }
                }
                .navigationTitle(worker.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("Worker not in this snapshot", systemImage: "person.crop.circle.badge.questionmark")
            }
        }
    }
}

// User-facing outputs only. This list is derived exclusively from published milestone artifacts.
private struct PublishedOutput: Identifiable {
    let artifact: Artifact
    let worker: String
    let at: Date
    var id: String { artifact.id }
}

@MainActor
private struct OutputsView: View {
    @EnvironmentObject private var store: TrackerStore

    private var outputs: [PublishedOutput] {
        var items: [PublishedOutput] = []
        for swarm in store.snapshot?.swarms ?? [] {
            for worker in swarm.workers {
                for milestone in worker.milestones {
                    for artifact in milestone.artifacts where artifact.kind != .link {
                        items.append(PublishedOutput(artifact: artifact, worker: worker.name, at: milestone.at))
                    }
                }
            }
        }
        return items.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at > $1.at }
    }

    var body: some View {
        if outputs.isEmpty {
            ContentUnavailableView("No published files yet", systemImage: "photo.stack",
                                   description: Text("Images, animations, and PDFs will appear here when a worker publishes them."))
                .navigationTitle("Outputs")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("Files shared with you, newest first")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if store.canReadFolderMedia, let count = store.availability, count.expected > 0 {
                        Label("\(count.ready) of \(count.expected) recent files ready offline", systemImage: "checkmark.icloud")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityIdentifier("offline-output-status")
                    }
                    if store.canReadFolderMedia, let message = store.availability?.note {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(outputs) { item in
                        NavigationLink {
                            ArtifactPreviewView(artifact: item.artifact)
                        } label: {
                            HStack(spacing: 14) {
                                OutputThumbnail(item: item.artifact)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.artifact.title).font(.headline).lineLimit(3)
                                    Text(item.worker).font(.subheadline).foregroundStyle(.secondary)
                                    Text(item.at, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 3)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }.padding(10).background(.background, in: RoundedRectangle(cornerRadius: 15))
                        }.buttonStyle(.plain).accessibilityIdentifier("output-" + item.id)
                    }
                }.padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Outputs")
        }
    }
}

@MainActor
private struct OutputThumbnail: View {
    @EnvironmentObject private var store: TrackerStore
    let item: Artifact
    @State private var thumbnail: UIImage?
    private var icon: String { item.kind == .video ? "play.rectangle" : item.kind == .pdf ? "doc.richtext" : "photo" }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.teal.opacity(0.09))
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else {
                Image(systemName: icon).font(.title2).foregroundStyle(.teal)
            }
        }
        .frame(width: 86, height: 68).clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
        .task(id: item.relativePath ?? item.id) {
            var url = store.localMedia(item)
            // Do not prefetch large movies or documents to render a list. They load on tap.
            if url == nil, item.kind == .image, item.relativePath != nil, store.canReadFolderMedia {
                url = try? await store.folderMedia(item)
            }
            guard let url, !Task.isCancelled else { return }
            let kind = item.kind
            let image = await Task.detached(priority: .utility) { () -> UIImage? in
                switch kind {
                case .image:
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let img = CGImageSourceCreateThumbnailAtIndex(source, 0,
                            [kCGImageSourceCreateThumbnailFromImageAlways: true,
                             kCGImageSourceCreateThumbnailWithTransform: true,
                             kCGImageSourceThumbnailMaxPixelSize: 216] as CFDictionary) else { return nil }
                    return UIImage(cgImage: img)
                case .pdf: return PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 170, height: 136), for: .cropBox)
                case .video:
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 216, height: 160)
                    guard let frame = try? await generator.image(at: .zero).image else { return nil }
                    return UIImage(cgImage: frame)
                case .link: return nil
                }
            }.value
            if !Task.isCancelled { thumbnail = image }
        }
    }
}
