import SwiftUI

@main
@MainActor
struct SwarmTrackerApp: App {
    @StateObject private var store = TrackerStore()

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environmentObject(store)
        }
    }
}
