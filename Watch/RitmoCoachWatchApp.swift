import SwiftUI
import HealthKit
import WatchKit
import RitmoCore

@main
struct RitmoCoachWatchApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.workoutManager)
                .environment(appDelegate.settingsStore)
        }
    }
}

/// Riceve dal sistema le richieste di avvio arrivate dall'iPhone: watchOS apre
/// l'app (anche in background) e chiama `handle(_:)` con il tipo di attività.
@MainActor
final class AppDelegate: NSObject, WKApplicationDelegate {
    let workoutManager = WorkoutManager()
    let settingsStore = WatchSettingsStore()

    override init() {
        super.init()
        settingsStore.onStartRequest = { [weak self] request in
            guard let self else { return }
            self.workoutManager.adopt(request, settings: self.settingsStore.settings)
        }
        workoutManager.onTreadmillLog = { [weak self] lines in
            self?.settingsStore.sendTreadmillLog(lines)
        }
    }

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task {
            await workoutManager.startFromPhone(
                configuration: workoutConfiguration,
                settings: settingsStore.settings,
                request: settingsStore.startRequest
            )
            // La scelta dell'iPhone può essere arrivata mentre la sessione partiva.
            if let request = settingsStore.startRequest {
                workoutManager.adopt(request, settings: settingsStore.settings)
            }
        }
    }
}

struct RootView: View {
    @Environment(WorkoutManager.self) private var workoutManager

    var body: some View {
        if let summary = workoutManager.summary {
            SummaryView(summary: summary)
        } else if workoutManager.workout != nil {
            WorkoutView()
        } else {
            StartView()
        }
    }
}
