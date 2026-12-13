import AVFoundation
import Foundation
import os
import WatcherCore

/// Activation and deactivation of the shared audio session, one at a time. A generation number makes sure
/// the "done" of alert N can never switch audio off after alert N+1 switched it on.
actor AudioSessionGate {
    private var generation = 0

    /// Turns the session on for one alert; returns its generation, or nil if iOS refused.
    func activate() -> Int? {
        generation += 1
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try s.setActive(true)
            return generation
        } catch {
            return nil
        }
    }

    /// Returns false only when deactivation was attempted and failed.
    @discardableResult
    func deactivate(_ g: Int) -> Bool {
        guard g == generation else { return true }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return true
        } catch {
            return false
        }
    }
}

/// Plays an alert: a short tone, then (if allowed) a few spoken words, with other audio ducked meanwhile.
/// Works through CarPlay and Bluetooth car audio without any CarPlay entitlement.
@MainActor
final class AlertSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    struct Settings {
        var voice = true
        var minimumLevel: AlertLevel = .info
        var cameraChime = true
        /// nil = the iPhone's default voice. Voices from apps (Piper TTS…) work too once they're set up in that app.
        var voiceID: String?
        /// Which of the 3 tones each kind of alert plays, and how loud (Settings → Sound → Alert sounds).
        var sounds = AlertSounds()
    }

    /// The voice to speak with: the chosen one if it's still on the phone, else the iPhone default.
    var chosenVoice: AVSpeechSynthesisVoice? { settings.voiceID.flatMap { AVSpeechSynthesisVoice(identifier: $0) } }

    /// Settings → Voice: say a sample with a voice, without the tone.
    func preview(_ voiceID: String?, text: String = "Flock camera ahead. Possible police vehicle, nearby.") {
        Task {
            var s = settings
            s.voiceID = voiceID
            let saved = settings
            settings = s
            await perform(.other, speech: text, notes: [])
            settings = saved
        }
    }

    var settings = Settings()
    /// What happened at the last alert (route, prompt style), for the debug line and the export.
    private(set) var lastRouteNote = ""

    private let gate = AudioSessionGate()
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var generation: Int?
    private var finish: Task<Void, Never>?
    private let log = Log("Alerts")

    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }

    func play(_ d: AlertDecision, isCamera: Bool) {
        guard d.level >= settings.minimumLevel else { return }
        if isCamera && !settings.cameraChime { return }
        let kind = isCamera ? AlertSoundKind.camera : AlertSoundKind(level: d.level)
        Task { await self.perform(kind, speech: settings.voice ? d.speech : nil) }
    }

    /// Settings → Alert sounds: play one tone at one volume, no words.
    func previewSound(_ kind: AlertSoundKind, _ choice: AlertSoundChoice) {
        Task {
            let saved = settings
            settings.sounds[kind] = choice
            await perform(kind, speech: nil)
            settings = saved
        }
    }

    /// A known camera ahead (from the map, not the dongle): its own falling two-note tone, then the words.
    func playCameraAhead(_ speech: String) {
        Task {
            // Never cut off a police alert: wait for it (up to 6 s).
            for _ in 0..<12 where synth.isSpeaking || player?.isPlaying == true { try? await Task.sleep(for: .milliseconds(500)) }
            await self.perform(.camera, speech: settings.voice ? speech : nil)
        }
    }

    /// A police spot ahead: the caution tone and the words, after any alert that's playing.
    func playPoliceSpot(_ speech: String) {
        Task {
            for _ in 0..<12 where synth.isSpeaking || player?.isPlaying == true { try? await Task.sleep(for: .milliseconds(500)) }
            await self.perform(.policeCaution, speech: settings.voice ? speech : nil)
        }
    }

    func test() {
        Task { await self.perform(.policeAlert, speech: settings.voice ? "Watcher test. Possible police vehicle, nearby." : nil) }
    }

    /// A short notice about Watcher itself (dongle lost or back): the caution tone, then the words.
    func say(_ text: String) {
        Task {
            for _ in 0..<12 where synth.isSpeaking || player?.isPlaying == true { try? await Task.sleep(for: .milliseconds(500)) }
            await self.perform(.policeCaution, speech: settings.voice ? text : nil)
        }
    }

    /// Which audio-session generation each queued utterance belongs to.
    private var utteranceGeneration: [ObjectIdentifier: Int] = [:]
    private var safety: Task<Void, Never>?

    private func perform(_ kind: AlertSoundKind, speech: String?, notes: [(freq: Double, secs: Double)]? = nil) async {
        finish?.cancel()
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        guard let g = await gate.activate() else { log.error("audio session refused"); return }
        generation = g
        let session = AVAudioSession.sharedInstance()
        let style = session.promptStyle
        let route = session.currentRoute.outputs.map { "\($0.portType.rawValue)" }.joined(separator: ",")
        lastRouteNote = "route=\(route) prompt=\(style == .normal ? "normal" : style == .short ? "short" : style == .none ? "none" : "?") silenceHint=\(session.secondaryAudioShouldBeSilencedHint)"
        log.notice("alert \(kind.rawValue) \(self.lastRouteNote) voice=\(self.chosenVoice?.name ?? "default")")
        if style == .none { release(g, after: 0); return }   // a call or Siri: stay quiet

        // Whatever happens, give the audio back within 10 s so the driver's music never stays ducked.
        safety?.cancel()
        safety = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.release(g, after: 0)
        }

        let choice = settings.sounds[kind]
        let notes = notes ?? ToneMaker.notes(kind, tone: choice.tone)
        if choice.volume > 0 {
            player = try? AVAudioPlayer(data: ToneMaker.wav(notes: notes, volume: Double(choice.volume) / 100))
            player?.play()
        }
        let toneSeconds = choice.volume > 0 ? ToneMaker.duration(of: notes) : 0
        if let speech, style == .normal {
            try? await Task.sleep(for: .seconds(toneSeconds))
            // A newer alert took over while the tone played: it speaks, not this one.
            guard generation == g else { return }
            let u = AVSpeechUtterance(string: speech)
            if let v = chosenVoice { u.voice = v }
            u.rate = 0.52
            u.volume = 1
            utteranceGeneration[ObjectIdentifier(u)] = g
            synth.speak(u)   // didFinish releases the session
        } else {
            release(g, after: toneSeconds + 0.2)
        }
    }

    /// Switch audio off for generation `g` (if it is still the current one), a little after the sound ends:
    /// deactivating while the engine is still running fails and would leave other audio ducked. Retries once.
    private func release(_ g: Int, after seconds: Double) {
        finish?.cancel()
        finish = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.5))
            guard let self, !Task.isCancelled, self.generation == g else { return }
            if await !self.gate.deactivate(g) {
                try? await Task.sleep(for: .seconds(1))
                if await !self.gate.deactivate(g) { self.log.error("audio session would not deactivate") }
            }
            if self.generation == g { self.safety?.cancel() }
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in
            if let g = self.utteranceGeneration.removeValue(forKey: id) { self.release(g, after: 0) }
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in self.utteranceGeneration.removeValue(forKey: id) }
    }
}

/// What an alert sound is for. Each kind has its own choice of 3 tones and its own volume.
enum AlertSoundKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case policeAlert, policeCaution, camera, other

    var id: String { rawValue }

    init(level: AlertLevel) {
        switch level {
        case .alert: self = .policeAlert
        case .caution: self = .policeCaution
        case .info, .none: self = .other
        }
    }

    var title: String {
        switch self {
        case .policeAlert: "Police alert"
        case .policeCaution: "Possible police (caution)"
        case .camera: "Camera ahead"
        case .other: "Other hits"
        }
    }

    /// Close to the levels before sounds could be chosen (10 Dec: police tones at 75%, the rest at about 53%).
    var defaultVolume: Int {
        switch self {
        case .policeAlert, .policeCaution: 70
        case .camera, .other: 50
        }
    }
}

/// One kind's sound: which of its 3 tones (0...2) and how loud (0...100 %, in steps of 10; 0 = no tone, words only).
struct AlertSoundChoice: Codable, Equatable, Sendable {
    var tone = 0
    var volume: Int

    init(tone: Int = 0, volume: Int) {
        self.tone = min(max(tone, 0), ToneMaker.toneCount - 1)
        self.volume = min(max((volume + 5) / 10 * 10, 0), 100)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(tone: try c.decodeIfPresent(Int.self, forKey: .tone) ?? 0, volume: try c.decodeIfPresent(Int.self, forKey: .volume) ?? 50)
    }
}

/// The sound for every kind of alert; a kind never set uses its first tone at its default volume.
struct AlertSounds: Codable, Equatable, Sendable {
    private var choices: [String: AlertSoundChoice] = [:]

    init() {}

    subscript(kind: AlertSoundKind) -> AlertSoundChoice {
        get { choices[kind.rawValue] ?? AlertSoundChoice(volume: kind.defaultVolume) }
        set { choices[kind.rawValue] = newValue }
    }

    init(from decoder: Decoder) throws {
        choices = (try? decoder.singleValueContainer().decode([String: AlertSoundChoice].self)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(choices)
    }
}

/// Alert tones made in code as small WAV files (no audio assets). 300 ms of silence first, because
/// Bluetooth and CarPlay audio routes clip the start of a sound. A note of frequency 0 is a rest.
/// Near full scale with a few overtones (5 Dec: the plain half-volume sine was too quiet in the car).
enum ToneMaker {
    typealias Notes = [(freq: Double, secs: Double)]

    static let toneCount = 3

    /// The 3 tones of each kind, first is the default. Police tones rise or pulse; camera tones fall.
    static func tones(_ kind: AlertSoundKind) -> [(name: String, notes: Notes)] {
        switch kind {
        case .policeAlert:
            let siren: Notes = Array(repeating: [(960.0, 0.11), (1280.0, 0.11)], count: 4).flatMap { $0 }
            let beep: Notes = [(1400, 0.1), (0, 0.07), (1400, 0.1), (0, 0.07), (1400, 0.1)]
            return [
                ("Rising", [(880, 0.12), (1175, 0.12), (1568, 0.24), (0, 0.15), (880, 0.12), (1175, 0.12), (1568, 0.34)]),
                ("Siren", siren),
                ("Triple beep", beep + [(0, 0.2)] + beep),
            ]
        case .policeCaution:
            return [
                ("Two-note", [(988, 0.14), (1319, 0.22), (0, 0.12), (988, 0.14), (1319, 0.26)]),
                ("Double ping", [(1175, 0.12), (0, 0.1), (1175, 0.18)]),
                ("Low rise", [(660, 0.16), (880, 0.26)]),
            ]
        case .camera:
            return [
                ("Falling two-note", [(1319, 0.12), (880, 0.2)]),
                ("Falling three-note", [(1568, 0.1), (1175, 0.1), (880, 0.2)]),
                ("Low double", [(740, 0.1), (0, 0.08), (740, 0.14)]),
            ]
        case .other:
            return [
                ("Soft chime", [(1047, 0.25)]),
                ("Bell", [(1319, 0.1), (1568, 0.22)]),
                ("Tick", [(2093, 0.05)]),
            ]
        }
    }

    static func notes(_ kind: AlertSoundKind, tone: Int) -> Notes {
        let all = tones(kind)
        return all[min(max(tone, 0), all.count - 1)].notes
    }

    static func duration(of notes: Notes) -> Double { 0.3 + notes.map(\.secs).reduce(0, +) + 0.05 }

    static func wav(notes: [(freq: Double, secs: Double)], volume: Double) -> Data {
        let rate = 44_100.0
        var samples: [Int16] = Array(repeating: 0, count: Int(rate * 0.3))
        for (f, secs) in notes {
            let n = Int(rate * secs)
            for i in 0..<n {
                let t = Double(i) / rate
                let env = min(1, Double(i) / 400) * min(1, Double(n - i) / 1200)   // soft attack and release
                let x = 2 * .pi * f * t
                // Fundamental plus 2nd and 3rd overtones: much louder to the ear at the same peak, and cuts through road noise.
                let wave = f > 0 ? (sin(x) + 0.35 * sin(2 * x) + 0.2 * sin(3 * x)) / 1.22 : 0
                let v = max(-1, min(1, wave * 0.92 * env * volume))
                samples.append(Int16(v * Double(Int16.max)))
            }
            samples += Array(repeating: 0, count: Int(rate * 0.02))
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: s)) }
        return d
    }
}
