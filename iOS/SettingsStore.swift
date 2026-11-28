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
    func sendStartRequest(for goal: WorkoutGoal) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let requestData = try? StartRequest(goal: goal).encoded(),
              let settingsData = try? settings.encoded() else { return }
        try? session.updateApplicationContext([
            AppSettings.contextKey: settingsData,
            StartRequest.contextKey: requestData,
        ])
        if session.isReachable {
            session.sendMessage([StartRequest.contextKey: requestData], replyHandler: nil, errorHandler: nil)
        }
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

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.sendToWatch()
        }
    }
}
