import Foundation
import Observation
import WatchConnectivity
import RitmoCore

/// Conserva profilo e preferenze sull'iPhone e li invia al Watch a ogni modifica.
@MainActor
@Observable
final class SettingsStore: NSObject {
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            sendToWatch()
        }
    }

    private(set) var watchStatus = "In attesa…"
    /// Ultima diagnostica del tapis roulant mandata dal Watch.
    private(set) var treadmillLog: [String] = UserDefaults.standard.stringArray(forKey: SettingsStore.treadmillLogKey) ?? []
    private(set) var treadmillLogDate: Date? = UserDefaults.standard.object(forKey: SettingsStore.treadmillLogDateKey) as? Date

    static let treadmillLogKey = "ritmocoach.treadmillLog"
    static let treadmillLogDateKey = "ritmocoach.treadmillLogDate"

    override init() {
        settings = AppSettings.load()
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        } else {
            watchStatus = "Non supportato"
        }
    }

    func sendToWatch() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard session.isPaired else {
            watchStatus = "Nessun Apple Watch abbinato"
            return
        }
        guard session.isWatchAppInstalled else {
            watchStatus = "App non installata sul Watch"
            return
        }
        do {
            try session.updateApplicationContext([AppSettings.contextKey: settings.encoded()])
            watchStatus = "Sincronizzato"
        } catch {
            watchStatus = "Errore di sincronizzazione"
        }
    }

    /// Dice al Watch quale allenamento avviare. Va nel contesto, che arriva anche se
    /// l'app sul Watch è chiusa, e se il Watch è raggiungibile anche in un messaggio immediato.
    func sendStartRequest(for workout: WorkoutChoice) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let requestData = try? StartRequest(workout: workout).encoded(),
              let settingsData = try? settings.encoded() else { return }
        try? session.updateApplicationContext([
            AppSettings.contextKey: settingsData,
            StartRequest.contextKey: requestData,
        ])
        if session.isReachable {
            session.sendMessage([StartRequest.contextKey: requestData], replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: - Allenamenti personalizzati

    var canCreateCustomWorkout: Bool {
        settings.customWorkouts.count < AppSettings.maxCustomWorkouts
    }

    /// Aggiunge un allenamento nuovo o sostituisce quello con lo stesso identificativo.
    /// Come ogni modifica alle impostazioni, viene salvato e mandato al Watch.
    func saveCustomWorkout(_ workout: CustomWorkout) {
        if let index = settings.customWorkouts.firstIndex(where: { $0.id == workout.id }) {
            settings.customWorkouts[index] = workout
        } else {
            settings.customWorkouts.append(workout)
        }
    }

    func deleteCustomWorkout(id: UUID) {
        settings.customWorkouts.removeAll { $0.id == id }
    }

    fileprivate func receiveTreadmillLog(_ lines: [String], date: Date) {
        treadmillLog = lines
        treadmillLogDate = date
        UserDefaults.standard.set(lines, forKey: Self.treadmillLogKey)
        UserDefaults.standard.set(date, forKey: Self.treadmillLogDateKey)
    }
}

extension SettingsStore: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in
            self.sendToWatch()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Succede quando si cambia Watch: riattiva per quello nuovo.
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let lines = userInfo["treadmillLog"] as? [String] else { return }
        let date = userInfo["treadmillLogDate"] as? Date ?? Date()
        Task { @MainActor in
            self.receiveTreadmillLog(lines, date: date)
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.sendToWatch()
        }
    }
}
