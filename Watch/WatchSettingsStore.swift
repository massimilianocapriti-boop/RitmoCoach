import Foundation
import Observation
import WatchConnectivity
import RitmoCore

/// Riceve dall'iPhone profilo e preferenze, e li conserva sul Watch.
@MainActor
@Observable
final class WatchSettingsStore: NSObject {
    private(set) var settings: AppSettings

    override init() {
        settings = AppSettings.load()
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    fileprivate func apply(_ data: Data) {
        guard let received = try? AppSettings.decoded(from: data), received != settings else { return }
        settings = received
        received.save()
    }
}

extension WatchSettingsStore: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard let data = session.receivedApplicationContext[AppSettings.contextKey] as? Data else { return }
        Task { @MainActor in
            self.apply(data)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[AppSettings.contextKey] as? Data else { return }
        Task { @MainActor in
            self.apply(data)
        }
    }
}
