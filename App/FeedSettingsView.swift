import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct FeedSettingsView: View {
    @EnvironmentObject private var store: TrackerStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var issue: String?
    @State private var confirmClear = false
    @State private var pickingFolder = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.followsFolder {
                        Label("Following a Files folder", systemImage: "folder.badge.gearshape")
                        Button("Stop following folder", role: .destructive) { store.stopFollowingFolder() }
                    } else {
                        Text("No folder is being followed.").foregroundStyle(.secondary)
                    }
                    Button(store.followsFolder ? "Choose a different folder" : "Choose snapshot folder") {
                        pickingFolder = true
                    }
                    if store.followsFolder {
                        Button("Check folder now") { Task { await store.refresh() } }.disabled(store.refreshing)
                    }
                    if let issue = issue ?? (store.followsFolder ? store.errorText : nil) {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Follow Snapshot")
                } footer: {
                    Text("Choose a folder in Files once. While the app is open it checks swarm-snapshot.json about every 10 seconds. A snapshot publisher still needs to update that file. Nothing is uploaded by this app.")
                }
                Section {
                    Text("Dot has no documented native subagent feed for this app. A compatible private endpoint must be set up separately. This app does not read ChatGPT, Work or Codex history.")
                    if let current = store.feedURL {
                        LabeledContent("Configured host", value: current.host ?? "—")
                    }
                } header: { Text("Private feed (optional)") }
                Section {
                    TextField("HTTPS snapshot URL", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("HTTPS snapshot address")
                    SecureField("Bearer token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save and check") {
                        do {
                            try store.configureFeed(url: address, token: token)
                            token = ""
                            issue = nil
                            Task { await store.refresh() }
                        } catch { issue = error.localizedDescription }
                    }
                    if store.feedURL != nil {
                        Button("Disconnect feed", role: .destructive) { store.disableFeed() }
                    }
                    if store.refreshing { ProgressView("Checking the feed") }
                    if !store.followsFolder, let issue = issue ?? store.errorText {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("The token is stored only in this iPhone’s Keychain. Refresh runs every 30 seconds while Swarm Tracker is in the foreground. No background sync or push alerts.")
                }
                Section("On this iPhone") {
                    Button("View bundled sample") { store.restoreSample(); dismiss() }
                    Button("Clear local snapshots and files", role: .destructive) { confirmClear = true }
                }
            }
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { address = store.feedURL?.absoluteString ?? "" }
            .sheet(isPresented: $pickingFolder) {
                FollowFolderPicker { url in
                    pickingFolder = false
                    do {
                        try store.followFolder(url)
                        issue = nil
                        Task { await store.refresh() }
                    } catch { issue = error.localizedDescription }
                } cancelled: { pickingFolder = false }
            }
            .confirmationDialog("Clear Swarm Tracker’s local data?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear files and disconnect", role: .destructive) {
                    do { try store.clearOnDevice(); address = ""; token = ""; issue = nil }
                    catch { issue = error.localizedDescription }
                }
            } message: {
                Text("This only removes copies saved in Swarm Tracker. It does not delete anything in ChatGPT or Files.")
            }
        }
    }
}

private struct FollowFolderPicker: UIViewControllerRepresentable {
    let picked: (URL) -> Void
    var cancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(picked: picked, cancelled: cancelled)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        let cancelled: () -> Void

        init(picked: @escaping (URL) -> Void, cancelled: @escaping () -> Void) {
            self.picked = picked
            self.cancelled = cancelled
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { cancelled(); return }
            picked(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancelled() }
    }
}
