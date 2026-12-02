import AVFoundation
import NaturalLanguage
import SwiftUI

enum SpeechEngineKind: String, CaseIterable, Identifiable {
    case onDevice, cloud
    var id: String { rawValue }
    var label: String { self == .onDevice ? "On device" : "Cloud (ElevenLabs)" }
    var shortLabel: String { self == .onDevice ? "On device" : "Cloud" }
}

/// Listening preferences (UserDefaults). Secrets live in the Keychain, never here.
enum SpeechPrefs {
    static let engine = "tts.engine"
    static let voiceID = "tts.voiceID"
    static let rate = "tts.rate"
    static let cloudVoiceID = "tts.cloud.voiceID"
    static let cloudVoiceName = "tts.cloud.voiceName"
    static let cloudModel = "tts.cloud.model"

    static let defaultCloudModel = "eleven_multilingual_v2"
    static let rates: [Double] = [0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6]

    static var current: (engine: SpeechEngineKind, rate: Double) {
        let d = UserDefaults.standard
        let engine = SpeechEngineKind(rawValue: d.string(forKey: engine) ?? "") ?? .onDevice
        let r = d.double(forKey: rate)
        return (engine, r == 0 ? 1.0 : r)
    }
}

/// English-only guard: speech is offered for English text only.
enum SpeechLanguage {
    static func isEnglish(_ text: String) -> Bool {
        let sample = String(text.prefix(3000))
        guard sample.count > 40 else { return true }   // too short to judge; titles etc.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        return recognizer.dominantLanguage == .english
    }
}

/// English system voices, most natural first (Premium > Enhanced > Default).
enum OnDeviceVoices {
    static func english() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                let pa = preferredLanguageRank(a.language), pb = preferredLanguageRank(b.language)
                if pa != pb { return pa < pb }
                return a.name < b.name
            }
    }

    /// The saved voice if it still exists and is English, otherwise the best available.
    static func selected() -> AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: SpeechPrefs.voiceID),
           let v = AVSpeechSynthesisVoice(identifier: id), v.language.hasPrefix("en") {
            return v
        }
        return english().first ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    static var hasNaturalVoice: Bool {
        english().contains { $0.quality == .premium || $0.quality == .enhanced }
    }

    static func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: "Premium"
        case .enhanced: "Enhanced"
        default: "Standard"
        }
    }

    static func regionLabel(_ v: AVSpeechSynthesisVoice) -> String {
        Locale.current.localizedString(forIdentifier: v.language) ?? v.language
    }

    /// Prefer the user's own English (e.g. en-GB in the UK), then US English, then the rest.
    private static func preferredLanguageRank(_ language: String) -> Int {
        let exact = Locale.preferredLanguages
            .map { $0.replacingOccurrences(of: "_", with: "-") }
            .filter { $0.hasPrefix("en-") }
        if let i = exact.firstIndex(of: language) { return i }
        if let region = Locale.current.region?.identifier, language == "en-\(region)" { return 10 }
        return language == "en-US" ? 20 : 100
    }
}
