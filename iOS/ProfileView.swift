import SwiftUI
import RitmoCore

struct ProfileView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(HealthService.self) private var health
    @State private var importMessage: String?

    var body: some View {
        @Bindable var store = store
        let profile = store.settings.profile

        NavigationStack {
            Form {
                Section {
                    Stepper(value: $store.settings.profile.age, in: 14...90) {
                        LabeledContent("Età", value: "\(profile.age) anni")
                    }
                    Stepper(value: $store.settings.profile.restingHeartRate, in: 35...100) {
                        LabeledContent("FC a riposo", value: "\(profile.restingHeartRate) bpm")
                    }
                    Toggle("Ho misurato la FC massima", isOn: measuredMaxEnabled)
                    if let measured = profile.measuredMaxHeartRate {
                        Stepper(value: measuredMax, in: 120...220) {
                            LabeledContent("FC massima", value: "\(measured) bpm")
                        }
                    } else {
                        LabeledContent("FC massima stimata", value: "\(profile.maxHeartRate) bpm")
                    }
                    Button("Importa da Salute") {
                        Task { await importFromHealth() }
                    }
                } header: {
                    Text("Profilo cardiaco")
                } footer: {
                    Text("La FC a riposo la misura Apple Watch: importala da Salute. Se non hai fatto un test da sforzo, la FC massima viene stimata dall'età.")
                }

                Section {
                    Toggle("Limite indicato dal medico", isOn: safetyOverrideEnabled)
                    if let limit = profile.safetyLimitOverride {
                        Stepper(value: safetyLimit, in: 100...210) {
                            LabeledContent("Limite", value: "\(limit) bpm")
                        }
                    } else {
                        LabeledContent("Limite di sicurezza", value: "\(Int(profile.safetyLimit)) bpm")
                    }
                } header: {
                    Text("Sicurezza")
                } footer: {
                    Text("Sopra questo valore il Watch vibra con insistenza e ti dice di fermarti e camminare.")
                }

                Section("Coach") {
                    Toggle("Indicazioni vocali", isOn: $store.settings.preferences.voiceEnabled)
                    Toggle("Annuncia il battito", isOn: $store.settings.preferences.announceHeartRate)
                        .disabled(!store.settings.preferences.voiceEnabled)
                    Toggle("Vibrazioni", isOn: $store.settings.preferences.hapticsEnabled)
                    Stepper(value: $store.settings.preferences.warmUpMinutes, in: 0...15) {
                        LabeledContent("Riscaldamento", value: "\(store.settings.preferences.warmUpMinutes) min")
                    }
                }

                Section {
                    Toggle("Velocità automatica", isOn: $store.settings.treadmill.autoSpeed)
                    Stepper(value: $store.settings.treadmill.maxSpeed, in: TreadmillPreferences.maxSpeedRange, step: 0.5) {
                        LabeledContent("Velocità massima", value: RitmoFormat.speed(store.settings.treadmill.maxSpeed))
                    }
                    .disabled(!store.settings.treadmill.autoSpeed)
                    Stepper(value: $store.settings.treadmill.safeSpeed, in: TreadmillPreferences.safeSpeedRange, step: 0.5) {
                        LabeledContent("Se il battito è troppo alto", value: RitmoFormat.speed(store.settings.treadmill.safeSpeed))
                    }
                    .disabled(!store.settings.treadmill.autoSpeed)
                    NavigationLink("Diagnostica") {
                        TreadmillLogView()
                    }
                } header: {
                    Text("Tapis roulant")
                } footer: {
                    Text("Per i tapis roulant Kingsmith, come l'X21. In base al battito il Watch cambia la velocità di 0,5 km/h alla volta, al massimo ogni 45 secondi, senza superare la velocità massima; al cambio di fase va subito alla velocità nuova. Se il battito supera il limite di sicurezza scende subito alla velocità indicata. Non avvia e non ferma mai il nastro. Se cambi velocità con i tasti o il telecomando, si ferma per 2 minuti. Negli allenamenti personalizzati puoi scegliere la velocità minima e massima di ogni fase. Chiudi KS Fit prima di iniziare: il tapis roulant accetta una sola app alla volta.")
                }

                Section {
                    LabeledContent("Apple Watch", value: store.watchStatus)
                }
            }
            .navigationTitle("Profilo")
            .alert("Salute", isPresented: importAlertBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
        }
    }

    // MARK: - Binding per i valori opzionali

    private var measuredMaxEnabled: Binding<Bool> {
        Binding(
            get: { store.settings.profile.measuredMaxHeartRate != nil },
            set: { enabled in
                store.settings.profile.measuredMaxHeartRate = enabled ? store.settings.profile.maxHeartRate : nil
            }
        )
    }

    private var measuredMax: Binding<Int> {
        Binding(
            get: { store.settings.profile.measuredMaxHeartRate ?? store.settings.profile.maxHeartRate },
            set: { store.settings.profile.measuredMaxHeartRate = $0 }
        )
    }

    private var safetyOverrideEnabled: Binding<Bool> {
        Binding(
            get: { store.settings.profile.safetyLimitOverride != nil },
            set: { enabled in
                store.settings.profile.safetyLimitOverride = enabled ? Int(store.settings.profile.safetyLimit) : nil
            }
        )
    }

    private var safetyLimit: Binding<Int> {
        Binding(
            get: { store.settings.profile.safetyLimitOverride ?? Int(store.settings.profile.safetyLimit) },
            set: { store.settings.profile.safetyLimitOverride = $0 }
        )
    }

    private var importAlertBinding: Binding<Bool> {
        Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )
    }

    private func importFromHealth() async {
        let values = await health.importProfileValues()
        var imported: [String] = []
        if let age = values.age {
            store.settings.profile.age = min(max(age, 14), 90)
            imported.append("età \(age) anni")
        }
        if let resting = values.restingHeartRate {
            store.settings.profile.restingHeartRate = min(max(resting, 35), 100)
            imported.append("FC a riposo \(resting) bpm")
        }
        importMessage = imported.isEmpty
            ? "Nessun dato trovato. Controlla i permessi in Salute → Condivisione → App."
            : "Importati: " + imported.joined(separator: ", ") + "."
    }
}
