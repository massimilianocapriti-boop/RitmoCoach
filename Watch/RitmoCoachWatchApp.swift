import SwiftUI

@main
struct RitmoCoachWatchApp: App {
    @State private var workoutManager = WorkoutManager()
    @State private var settingsStore = WatchSettingsStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(workoutManager)
                .environment(settingsStore)
        }
    }
}

struct RootView: View {
    @Environment(WorkoutManager.self) private var workoutManager

    var body: some View {
        if let summary = workoutManager.summary {
            SummaryView(summary: summary)
        } else if workoutManager.goal != nil {
            WorkoutView()
        } else {
            StartView()
        }
    }
}
