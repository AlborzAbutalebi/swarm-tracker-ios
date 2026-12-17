import SwiftUI
import UniformTypeIdentifiers

private extension WorkerStatus {
    var icon: String {
        switch self {
        case .queued: return "clock"
        case .running: return "bolt.circle.fill"
        case .paused: return "pause.circle.fill"
        case .blocked: return "exclamationmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .queued, .paused: return .secondary
        case .running: return .teal
        case .blocked: return .orange
        case .completed: return .green
        }
    }
}

@MainActor
struct DashboardView: View {
    @EnvironmentObject private var store: TrackerStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""
    @State private var status: WorkerStatus?
    @State private var showingSettings = false
    @State private var importing = false
    @State private var importError: String?

    private var pollKey: String {
        scenePhase == .active ? store.refreshKey : ""
    }
    private var allWorkers: [Worker] { store.snapshot?.swarms.flatMap(\.workers) ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    summary
                    filters
                    ForEach(store.snapshot?.swarms ?? []) { swarm in
                        swarmSection(swarm)
                    }
                    if allWorkers.isEmpty || (store.snapshot?.swarms ?? []).allSatisfy({ matchingWorkers($0).isEmpty }) {
                        ContentUnavailableView("No matching workers", systemImage: "line.3.horizontal.decrease.circle",
                                               description: Text("Try another search or status filter, or import a Dot snapshot."))
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Swarm Tracker")
            .searchable(text: $search, prompt: "Search workers")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { importing = true } label: {
                        Label("Import snapshot", systemImage: "square.and.arrow.down")
                    }
                    Button { showingSettings = true } label: {
                        Label("Sources and settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) { FeedSettingsView().environmentObject(store) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do { try store.importSnapshot(result.get()) }
                catch { importError = error.localizedDescription }
            }
            .alert("Could not import", isPresented: Binding(
                get: { importError != nil }, set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: { Text(importError ?? "") }
            .refreshable { await store.refresh() }
        }
        .task(id: pollKey) {
            guard !pollKey.isEmpty else { return }
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for: .seconds(store.followsFolder ? 10 : 30)) } catch { return }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Label(store.source.rawValue, systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.teal)
                Spacer()
                if store.refreshing { ProgressView().accessibilityLabel("Refreshing") }
            }
            Text("\(allWorkers.count) workers")
                .font(.largeTitle.bold())
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
            Text("\(count(.running)) running · \(count(.completed)) completed · \(count(.paused)) paused")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if store.snapshot?.origin == .sample {
                Label("Sample data. Not a Dot update.", systemImage: "info.circle")
                    .font(.footnote)
            } else if let date = store.snapshot?.generatedAt {
                LabeledContent("Snapshot dated") {
                    Text(date, format: .dateTime.month().day().hour().minute())
                }
                .font(.footnote)
            }
            if let checked = store.lastChecked {
                LabeledContent("Last successful fetch") {
                    Text(checked, format: .dateTime.hour().minute().second())
                }
                .font(.footnote)
            } else if store.followsFolder {
                Label("Watching swarm-snapshot.json while open", systemImage: "folder")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if store.feedURL == nil {
                Label("No automatic sync configured", systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = store.errorText {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(.background, in: RoundedRectangle(cornerRadius: 20))
        .padding(.top, 8)
    }

    private var filters: some View {
        Menu {
            Button { status = nil } label: {
                Label("All statuses", systemImage: status == nil ? "checkmark" : "line.3.horizontal.decrease")
            }
            ForEach(WorkerStatus.allCases, id: \.self) { value in
                Button { status = value } label: {
                    Label(value.label, systemImage: status == value ? "checkmark" : value.icon)
                }
            }
        } label: {
            Label(status?.label ?? "All statuses", systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline.weight(.semibold))
        }
        .accessibilityLabel("Filter workers by status")
        .accessibilityValue(status?.label ?? "All statuses")
    }

    private func count(_ value: WorkerStatus) -> Int {
        allWorkers.lazy.filter { $0.status == value }.count
    }

    private func matchingWorkers(_ swarm: Swarm) -> [Worker] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return swarm.workers.filter { worker in
            (status == nil || status == worker.status)
                && (trimmed.isEmpty || [worker.name, worker.assignment, worker.model, swarm.title]
                    .contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }))
        }
    }

    @ViewBuilder
    private func swarmSection(_ swarm: Swarm) -> some View {
        let workers = matchingWorkers(swarm)
        if !workers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(swarm.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(swarm.summary).font(.subheadline).foregroundStyle(.secondary)
                ForEach(workers) { worker in
                    NavigationLink {
                        WorkerDetailView(workerID: worker.id)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(worker.name).font(.headline).foregroundStyle(.primary)
                                Text(worker.assignment).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                Label(worker.status.label, systemImage: worker.status.icon)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(worker.status.tint)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(13)
                        .background(.background, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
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
