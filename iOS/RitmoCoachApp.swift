import SwiftUI

@main
struct RitmoCoachApp: App {
    @State private var settingsStore = SettingsStore()
    @State private var health = HealthService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settingsStore)
                .environment(health)
        }
    }
}

struct ContentView: View {
    @Environment(HealthService.self) private var health

    var body: some View {
        TabView {
            StartWorkoutView()
                .tabItem { Label("Allenamento", systemImage: "figure.run") }
            ProfileView()
                .tabItem { Label("Profilo", systemImage: "person.crop.circle") }
            ZonesView()
                .tabItem { Label("Zone", systemImage: "heart.text.square") }
            HistoryView()
                .tabItem { Label("Storico", systemImage: "list.bullet.rectangle") }
        }
        .task {
            await health.requestAuthorization()
        }
    }
}
