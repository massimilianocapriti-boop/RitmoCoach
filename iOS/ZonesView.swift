import SwiftUI
import RitmoCore

struct ZonesView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        let profile = store.settings.profile

        NavigationStack {
            List {
                Section {
                    ForEach(profile.zones) { zone in
                        HStack {
                            Text("Z\(zone.number)")
                                .font(.headline)
                                .foregroundStyle(color(forZone: zone.number))
                                .frame(width: 36, alignment: .leading)
                            Text(zone.name)
                            Spacer()
                            Text("\(Int(zone.range.lowerBound))–\(Int(zone.range.upperBound)) bpm")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Le tue zone")
                } footer: {
                    Text("FC massima \(profile.maxHeartRate) bpm · a riposo \(profile.restingHeartRate) bpm · metodo Karvonen (riserva cardiaca).")
                }

                Section("Allenamenti sul Watch") {
                    ForEach(WorkoutGoal.allCases) { goal in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(goal.title, systemImage: goal.symbolName)
                                .font(.headline)
                            Text(goal.detail)
                                .font(.subheadline)
                            Text(goal.targetDescription(for: profile))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Come funziona il coach") {
                    Text("Il Watch legge il battito ogni pochi secondi e lo confronta con l'obiettivo. Se sei sopra ti dice di rallentare, se sei sotto di aumentare il ritmo. Il cuore reagisce con 30–60 secondi di ritardo, quindi dopo un'indicazione il coach aspetta prima di darne un'altra, e resta zitto se il battito sta già tornando in zona.")
                    Text("RitmoCoach non è un dispositivo medico. Se hai patologie cardiache chiedi al medico i tuoi limiti e impostali nel profilo.")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
            .navigationTitle("Zone cardiache")
        }
    }

    private func color(forZone number: Int) -> Color {
        switch number {
        case 1: return .gray
        case 2: return .blue
        case 3: return .green
        case 4: return .orange
        default: return .red
        }
    }
}
