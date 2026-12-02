import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

/// App-wide "listen to article" player. Keeps playing when you leave the reader or
/// lock the phone (background audio, lock-screen controls). English only.
@MainActor
@Observable
final class SpeechController {
    enum Status: Equatable {
        case idle, buffering, playing, paused, finished
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var articleKey: String?
    private(set) var title = ""
    private(set) var subtitle = ""
    private(set) var segments: [SpeechSegment] = []
    private(set) var currentSegment = 0
    private(set) var engineKind: SpeechEngineKind = .onDevice
    private(set) var rate: Double = 1.0

    /// Reader follow-along: called with the paragraph index being read (nil = clear).
    @ObservationIgnored var onParagraph: ((Int?) -> Void)?
    @ObservationIgnored private var engine: SpeechEngine?
    @ObservationIgnored private var remoteConfigured = false
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?

    var isActive: Bool { articleKey != nil && status != .idle }
    var isPlaying: Bool { status == .playing || status == .buffering }
    var currentParagraph: Int? { segments.indices.contains(currentSegment) ? segments[currentSegment].paragraph : nil }
    var fractionComplete: Double { segments.isEmpty ? 0 : Double(currentSegment) / Double(segments.count) }

    func isPlaying(articleKey key: String) -> Bool { articleKey == key && isActive }

    // MARK: Start

    /// - Parameters:
    ///   - paragraphs: from `Margin.speechParagraphs()` in reading order.
    ///   - paragraph: paragraph index to start at.
    func start(articleKey: String, title: String, subtitle: String,
               paragraphs: [(index: Int, text: String, isHeading: Bool)], from paragraph: Int) {
        stop()
        let fullText = paragraphs.map(\.text).joined(separator: " ")
        guard !paragraphs.isEmpty else {
            status = .failed("There is no article text to read.")
            return
        }
        guard SpeechLanguage.isEnglish(fullText) else {
            status = .failed("Listening is available for English articles only.")
            Log.speech.info("Refused non-English text")
            return
        }
        let prefs = SpeechPrefs.current
        self.articleKey = articleKey
        self.title = title
        self.subtitle = subtitle
        self.rate = prefs.rate
        self.engineKind = prefs.engine
        self.segments = SpeechSegment.make(from: paragraphs)
        let first = segments.firstIndex { $0.paragraph >= paragraph } ?? 0
        currentSegment = first
        configureAudioSession()
        configureRemoteCommands()
        runEngine(from: first)
    }

    private func runEngine(from index: Int) {
        engine?.stop()
        let engine: SpeechEngine
        switch engineKind {
        case .onDevice:
            engine = OnDeviceEngine()
        case .cloud:
            let cloud = CloudEngine()
            cloud.onBuffering = { [weak self] buffering in
                guard let self, self.status != .paused else { return }
                self.status = buffering ? .buffering : .playing
                self.updateNowPlaying()
            }
            engine = cloud
        }
        engine.onSegmentStart = { [weak self] i in
            guard let self else { return }
            self.currentSegment = i
            if self.status != .paused { self.status = .playing }
            self.onParagraph?(self.currentParagraph)
            self.updateNowPlaying()
        }
        engine.onFinished = { [weak self] in
            guard let self else { return }
            self.status = .finished
            self.onParagraph?(nil)
            self.updateNowPlaying()
            self.deactivateAudioSession()
        }
        engine.onError = { [weak self] message in
            self?.status = .failed(message)
            self?.updateNowPlaying()
        }
        self.engine = engine
        status = engineKind == .cloud ? .buffering : .playing
        engine.play(segments, from: index, rate: rate)
        updateNowPlaying()
    }

    // MARK: Transport

    func togglePlayPause() {
        switch status {
        case .playing, .buffering: pause()
        case .paused: resume()
        case .finished: runEngine(from: 0)
        case .failed: runEngine(from: currentSegment)
        case .idle: break
        }
    }

    func pause() {
        guard isPlaying else { return }
        engine?.pause()
        status = .paused
        updateNowPlaying()
    }

    func resume() {
        guard status == .paused else { return }
        configureAudioSession()
        engine?.resume()
        status = .playing
        updateNowPlaying()
    }

    /// Jumps to the previous/next paragraph.
    func skip(_ direction: Int) {
        guard !segments.isEmpty, let para = currentParagraph else { return }
        let target: Int?
        if direction > 0 {
            target = segments.firstIndex { $0.paragraph > para }
        } else {
            let startOfCurrent = segments.firstIndex { $0.paragraph == para } ?? 0
            let prevPara = startOfCurrent > 0 ? segments[startOfCurrent - 1].paragraph : para
            target = segments.firstIndex { $0.paragraph == prevPara }
        }
        guard let target else { return }
        currentSegment = target
        runEngine(from: target)
    }

    /// Starts reading at a given paragraph of the current article.
    func jump(toParagraph paragraph: Int) {
        guard let target = segments.firstIndex(where: { $0.paragraph >= paragraph }) else { return }
        currentSegment = target
        runEngine(from: target)
    }

    func setRate(_ newRate: Double) {
        rate = newRate
        UserDefaults.standard.set(newRate, forKey: SpeechPrefs.rate)
        if isPlaying { runEngine(from: currentSegment) }
    }

    func setEngine(_ kind: SpeechEngineKind) {
        UserDefaults.standard.set(kind.rawValue, forKey: SpeechPrefs.engine)
        guard kind != engineKind else { return }
        engineKind = kind
        if isActive && status != .finished { runEngine(from: currentSegment) }
    }

    func stop() {
        engine?.stop()
        engine = nil
        onParagraph?(nil)
        status = .idle
        articleKey = nil
        segments = []
        currentSegment = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        deactivateAudioSession()
    }

    // MARK: Audio session + lock screen

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            Log.speech.error("Audio session: \(error.localizedDescription, privacy: .public)")
        }
        if interruptionObserver == nil {
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
            ) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.pause() }
            }
        }
    }

    private func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func configureRemoteCommands() {
        guard !remoteConfigured else { return }
        remoteConfigured = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.status == .paused { self.resume() } else if !self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(1) }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(-1) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard articleKey != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: subtitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if !segments.isEmpty {
            info[MPNowPlayingInfoPropertyPlaybackProgress] = fractionComplete
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
