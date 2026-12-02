import AVFoundation
import Foundation
import NaturalLanguage

/// A unit of speech: one paragraph, or part of a long one.
struct SpeechSegment: Sendable, Equatable {
    let paragraph: Int
    let text: String
    let isHeading: Bool

    /// Splits paragraphs at sentence boundaries into segments of at most `limit` characters.
    static func make(from paragraphs: [(index: Int, text: String, isHeading: Bool)], limit: Int = 1200) -> [SpeechSegment] {
        var out: [SpeechSegment] = []
        for p in paragraphs {
            guard p.text.count > limit else {
                out.append(SpeechSegment(paragraph: p.index, text: p.text, isHeading: p.isHeading))
                continue
            }
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = p.text
            var chunk = ""
            tokenizer.enumerateTokens(in: p.text.startIndex..<p.text.endIndex) { range, _ in
                let sentence = String(p.text[range])
                if !chunk.isEmpty && chunk.count + sentence.count > limit {
                    out.append(SpeechSegment(paragraph: p.index, text: chunk.trimmingCharacters(in: .whitespaces), isHeading: false))
                    chunk = ""
                }
                chunk += sentence
                return true
            }
            if !chunk.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append(SpeechSegment(paragraph: p.index, text: chunk.trimmingCharacters(in: .whitespaces), isHeading: false))
            }
        }
        return out
    }
}

@MainActor
protocol SpeechEngine: AnyObject {
    var onSegmentStart: ((Int) -> Void)? { get set }
    var onFinished: (() -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func play(_ segments: [SpeechSegment], from index: Int, rate: Double)
    func pause()
    func resume()
    func stop()
}

// MARK: - On device (AVSpeechSynthesizer)

/// Apple's on-device voices. With a Premium or Enhanced English voice installed this
/// sounds natural, works offline and sends nothing anywhere.
@MainActor
final class OnDeviceEngine: NSObject, SpeechEngine, AVSpeechSynthesizerDelegate {
    var onSegmentStart: ((Int) -> Void)?
    var onFinished: (() -> Void)?
    var onError: ((String) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var indexFor: [ObjectIdentifier: Int] = [:]
    private var lastUtterance: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
    }

    func play(_ segments: [SpeechSegment], from index: Int, rate: Double) {
        stop()
        guard let voice = OnDeviceVoices.selected() else {
            onError?("No English voice is installed on this device.")
            return
        }
        let base = AVSpeechUtteranceDefaultSpeechRate
        let speechRate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, base * Float(rate)))
        for i in index..<segments.count {
            let seg = segments[i]
            let u = AVSpeechUtterance(string: seg.text)
            u.voice = voice
            u.rate = speechRate
            u.prefersAssistiveTechnologySettings = false
            if seg.isHeading {
                u.preUtteranceDelay = 0.2
                u.postUtteranceDelay = 0.45
            } else {
                u.postUtteranceDelay = 0.12
            }
            let id = ObjectIdentifier(u)
            indexFor[id] = i
            lastUtterance = id
            synthesizer.speak(u)
        }
        Log.speech.debug("On-device: queued \(segments.count - index, privacy: .public) segments, voice quality \(voice.quality.rawValue, privacy: .public)")
    }

    func pause() { synthesizer.pauseSpeaking(at: .word) }
    func resume() { synthesizer.continueSpeaking() }

    func stop() {
        indexFor.removeAll()
        lastUtterance = nil
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let i = self.indexFor[id] { self.onSegmentStart?(i) }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if id == self.lastUtterance, self.indexFor[id] != nil { self.onFinished?() }
        }
    }
}

// MARK: - Cloud (ElevenLabs)

/// Neural cloud voice. Each segment is synthesized once, cached on device and
/// played with AVAudioPlayer; the next segment is fetched while the current plays.
@MainActor
final class CloudEngine: NSObject, SpeechEngine, AVAudioPlayerDelegate {
    var onSegmentStart: ((Int) -> Void)?
    var onFinished: (() -> Void)?
    var onError: ((String) -> Void)?
    var onBuffering: ((Bool) -> Void)?

    private var segments: [SpeechSegment] = []
    private var index = 0
    private var rate = 1.0
    private var player: AVAudioPlayer?
    private var loadTask: Task<Void, Never>?
    private var fetches: [Int: Task<URL, Error>] = [:]
    private var isPaused = false

    func play(_ segments: [SpeechSegment], from index: Int, rate: Double) {
        stop()
        self.segments = segments
        self.rate = rate
        guard ElevenLabs.hasKey else { onError?(ElevenLabs.Failure.missingKey.localizedDescription); return }
        guard voiceID != nil else { onError?(ElevenLabs.Failure.missingVoice.localizedDescription); return }
        start(at: index)
    }

    func pause() {
        isPaused = true
        player?.pause()
    }

    func resume() {
        isPaused = false
        if let player { player.play() } else { start(at: index) }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        fetches.values.forEach { $0.cancel() }
        fetches.removeAll()
        player?.stop()
        player = nil
        isPaused = false
    }

    private var voiceID: String? {
        let v = UserDefaults.standard.string(forKey: SpeechPrefs.cloudVoiceID)
        return (v?.isEmpty == false) ? v : nil
    }

    private var model: String {
        let m = UserDefaults.standard.string(forKey: SpeechPrefs.cloudModel) ?? ""
        return m.isEmpty ? SpeechPrefs.defaultCloudModel : m
    }

    private func start(at i: Int) {
        guard i < segments.count else { onFinished?(); return }
        index = i
        player = nil
        loadTask?.cancel()
        onBuffering?(true)
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await self.fetch(i).value
                guard !Task.isCancelled, self.index == i else { return }
                let p = try AVAudioPlayer(contentsOf: url)
                p.delegate = self
                p.enableRate = true
                p.rate = Float(self.rate)
                p.prepareToPlay()
                self.player = p
                self.onBuffering?(false)
                self.onSegmentStart?(i)
                if !self.isPaused { p.play() }
                if i + 1 < self.segments.count { _ = self.fetch(i + 1) }   // prefetch
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.onBuffering?(false)
                Log.speech.error("Cloud segment failed: \(error.localizedDescription, privacy: .public)")
                self.onError?(error.localizedDescription)
            }
        }
    }

    private func fetch(_ i: Int) -> Task<URL, Error> {
        if let existing = fetches[i] { return existing }
        let seg = segments[i]
        let previous = i > 0 ? segments[i - 1].text : nil
        let next = i + 1 < segments.count ? segments[i + 1].text : nil
        let voice = voiceID ?? ""
        let model = self.model
        let task = Task {
            try await ElevenLabs.audio(for: seg.text, previous: previous, next: next, voiceID: voice, model: model)
        }
        fetches[i] = task
        return task
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == id else { return }
            self.fetches[self.index] = nil
            self.start(at: self.index + 1)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.onError?("Could not play the cloud audio.") }
    }
}
