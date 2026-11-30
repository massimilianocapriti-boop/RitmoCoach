import AVFoundation
import WatchKit
import RitmoCore

/// Comunica le indicazioni del coach: vibrazione sul polso e voce
/// (dall'altoparlante del Watch o dagli AirPods collegati al Watch).
@MainActor
final class CoachFeedback {
    private let synthesizer = AVSpeechSynthesizer()
    private var preferences = CoachPreferences()

    func configure(_ preferences: CoachPreferences) {
        self.preferences = preferences
    }

    /// Prepara l'audio: abbassa la musica mentre parla invece di interromperla.
    func prepare() {
        guard preferences.voiceEnabled else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("Audio non disponibile: \(error)")
        }
    }

    /// - Parameter spokenOverride: testo da dire al posto di quello dell'indicazione.
    func deliver(_ cue: CoachCue, activity: ActivityKind, spokenOverride: String? = nil) {
        if preferences.hapticsEnabled {
            playHaptic(for: cue.advice)
        }
        if preferences.voiceEnabled {
            speak(spokenOverride ?? cue.spokenText(for: activity, includeHeartRate: preferences.announceHeartRate))
        }
    }

    /// Il Watch ha cambiato la velocità del tapis roulant.
    func announceSpeed(_ text: String, faster: Bool) {
        announce(text, haptic: faster ? .directionUp : .directionDown)
    }

    /// Inizio di una fase di un allenamento personalizzato: si annuncia sempre,
    /// anche se l'annuncio del battito è spento.
    /// - Parameter asking: il testo contiene una domanda a cui rispondere sul Watch;
    ///   la vibrazione è diversa, così si capisce anche senza voce.
    func announceStep(_ text: String, asking: Bool = false) {
        announce(text, haptic: asking ? .notification : .start)
    }

    /// Conferma di una risposta data sul Watch.
    func confirm(_ text: String) {
        announce(text, haptic: .click)
    }

    /// Fine di tutte le fasi di un allenamento personalizzato.
    func announceCompletion(_ text: String) {
        announce(text, haptic: .success)
    }

    private func announce(_ text: String, haptic: WKHapticType) {
        if preferences.hapticsEnabled {
            WKInterfaceDevice.current().play(haptic)
        }
        if preferences.voiceEnabled {
            speak(text)
        }
    }

    func finish() {
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Vibrazioni diverse per ogni indicazione, riconoscibili senza guardare lo schermo.
    private func playHaptic(for advice: CoachAdvice) {
        let device = WKInterfaceDevice.current()
        switch advice {
        case .speedUp:
            device.play(.directionUp)
        case .slowDown:
            device.play(.directionDown)
        case .keep:
            device.play(.success)
        case .switchToWalk, .switchToRun:
            device.play(.notification)
        case .stop:
            device.play(.failure)
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    private func speak(_ text: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "it-IT")
        synthesizer.speak(utterance)
    }
}
