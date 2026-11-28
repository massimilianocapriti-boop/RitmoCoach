import SwiftUI

/// Diagnostica dell'ultimo collegamento con il tapis roulant, mandata dal Watch a fine
/// allenamento (o con "Invia all'iPhone" nella pagina Diagnostica sul Watch).
struct TreadmillLogView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        List {
            if store.treadmillLog.isEmpty {
                ContentUnavailableView(
                    "Nessuna diagnostica",
                    systemImage: "antenna.radiowaves.left.and.right",
                    description: Text("Fai un allenamento sul tapis roulant: alla fine il Watch manda qui cosa è successo nel collegamento.")
                )
            } else {
                Section {
                    ForEach(Array(store.treadmillLog.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    if let date = store.treadmillLogDate {
                        Text(date, format: .dateTime.day().month().hour().minute())
                    }
                } footer: {
                    Text("Fai uno screenshot di questa pagina (anche più di uno, scorrendo) e mandalo a chi ti aiuta con l'app.")
                }
            }
        }
        .navigationTitle("Diagnostica")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.treadmillLog.isEmpty {
                ShareLink(item: store.treadmillLog.joined(separator: "\n"))
            }
        }
    }
}
