import Foundation
import Observation
import WatchConnectivity
import RitmoCore

/// Riceve dall'iPhone profilo, preferenze e richieste di avvio, e conserva le impostazioni sul Watch.
@MainActor
@Observable
final class WatchSettingsStore: NSObject {
    private(set) var settings: AppSettings
    /// Ultimo allenamento chiesto dall'iPhone.
    private(set) var startRequest: StartRequest?

    /// Chiamato quando arriva una nuova richiesta di avvio dall'iPhone.
    @ObservationIgnored var onStartRequest: ((StartRequest) -> Void)?

    override init() {
        settings = AppSettings.load()
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Diagnostica del tapis roulant: arriva all'iPhone anche se l'app lì è chiusa.
    func sendTreadmillLog(_ lines: [String]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        WCSession.default.transferUserInfo([Self.treadmillLogKey: lines, Self.treadmillLogDateKey: Date()])
    }

    static let treadmillLogKey = "treadmillLog"
    static let treadmillLogDateKey = "treadmillLogDate"

    fileprivate func receive(settings settingsData: Data?, start startData: Data?) {
        if let settingsData,
           let received = try? AppSettings.decoded(from: settingsData),
           received != settings {
            settings = received
            received.save()
        }
        if let startData,
           let request = try? StartRequest.decoded(from: startData),
           request != startRequest {
            startRequest = request
            onStartRequest?(request)
        }
    }
}

extension WatchSettingsStore: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        let settingsData = context[AppSettings.contextKey] as? Data
        let startData = context[StartRequest.contextKey] as? Data
        Task { @MainActor in
            self.receive(settings: settingsData, start: startData)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let settingsData = applicationContext[AppSettings.contextKey] as? Data
        let startData = applicationContext[StartRequest.contextKey] as? Data
        Task { @MainActor in
            self.receive(settings: settingsData, start: startData)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let startData = message[StartRequest.contextKey] as? Data
        Task { @MainActor in
            self.receive(settings: nil, start: startData)
        }
    }
}
