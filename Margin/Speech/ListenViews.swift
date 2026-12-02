import AVFoundation
import SwiftUI

/// Floating glass player shown in the reader while an article is being read aloud.
/// One glass surface; controls inside are plain (no glass on glass).
struct ListenBar: View {
    @Environment(SpeechController.self) private var speech
    var onReadFromHere: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if case .failed(let message) = speech.status {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(red: 0.98, green: 0.8, blue: 0.08))
                        .accessibilityHidden(true)
                    Text(message).font(.footnote).foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Button("Retry") { speech.togglePlayPause() }.font(.footnote.weight(.semibold))
                    closeButton
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                ProgressView(value: speech.fractionComplete)
                    .progressViewStyle(.linear)
                    .tint(Color.primary)
                    .opacity(0.5)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .accessibilityLabel("Listening progress")
                HStack(spacing: 4) {
                    Menu {
                        ForEach(SpeechPrefs.rates, id: \.self) { r in
                            Button { speech.setRate(r) } label: {
                                if r == speech.rate { Label(rateLabel(r), systemImage: "checkmark") } else { Text(rateLabel(r)) }
                            }
                        }
                    } label: {
                        Text(rateLabel(speech.rate))
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .frame(width: 48, height: 44)
                    }
                    .accessibilityLabel("Speed \(rateLabel(speech.rate))")

                    Spacer(minLength: 0)
                    control("backward.fill", "Previous paragraph") { speech.skip(-1) }
                    Button { speech.togglePlayPause() } label: {
                        Group {
                            if speech.status == .buffering {
                                ProgressView()
                            } else {
                                Image(systemName: speech.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.title2)
                            }
                        }
                        .frame(width: 52, height: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(speech.isPlaying ? "Pause" : "Play")
                    control("forward.fill", "Next paragraph") { speech.skip(1) }
                    Spacer(minLength: 0)

                    Menu {
                        Button("Read from top of screen", systemImage: "text.line.first.and.arrowtriangle.forward") { onReadFromHere() }
                        Picker("Voice", selection: Binding(get: { speech.engineKind }, set: { speech.setEngine($0) })) {
                            ForEach(SpeechEngineKind.allCases) { Text($0.label).tag($0) }
                        }
                        Divider()
                        Button("Stop", systemImage: "stop.fill", role: .destructive) { speech.stop() }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Listening options")
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
                HStack(spacing: 6) {
                    Image(systemName: speech.engineKind == .onDevice ? "iphone" : "cloud")
                        .accessibilityHidden(true)
                    Text(statusLine)
                }
                .font(.caption2)
                .foregroundStyle(.primary)
                .opacity(0.8)
                .padding(.bottom, 10)
            }
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }

    private var closeButton: some View {
        Button { speech.stop() } label: {
            Image(systemName: "xmark").frame(width: 32, height: 32)
        }
        .accessibilityLabel("Close player")
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var statusLine: String {
        let engine = speech.engineKind.shortLabel
        switch speech.status {
        case .buffering: return "\(engine) · Preparing audio…"
        case .paused: return "\(engine) · Paused"
        case .finished: return "\(engine) · Finished"
        default:
            let n = speech.segments.count
            return n == 0 ? engine : "\(engine) · \(min(speech.currentSegment + 1, n)) of \(n)"
        }
    }

    private func rateLabel(_ r: Double) -> String { String(format: "%g×", r) }
}

/// Small dismissible notice, e.g. "English articles only".
struct SpeechNotice: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill").accessibilityHidden(true)
            Text(message).font(.footnote)
            Spacer(minLength: 0)
            Button("OK", action: onDismiss).font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// Account › Listening: engine, on-device voice, ElevenLabs key/voice, speed, cache.
struct ListenSettingsView: View {
    @Environment(SpeechController.self) private var speech
    @AppStorage(SpeechPrefs.engine) private var engine: SpeechEngineKind = .onDevice
    @AppStorage(SpeechPrefs.voiceID) private var voiceID = ""
    @AppStorage(SpeechPrefs.rate) private var rate = 1.0
    @AppStorage(SpeechPrefs.cloudVoiceID) private var cloudVoiceID = ""
    @AppStorage(SpeechPrefs.cloudVoiceName) private var cloudVoiceName = ""
    @AppStorage(SpeechPrefs.cloudModel) private var cloudModel = SpeechPrefs.defaultCloudModel

    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sampler = AVSpeechSynthesizer()
    @State private var hasKey = ElevenLabs.hasKey
    @State private var keyDraft = ""
    @State private var cloudVoices: [ElevenLabs.Voice] = []
    @State private var cloudError: String?
    @State private var loadingVoices = false
    @State private var cacheBytes: Int64 = 0

    var body: some View {
        Form {
            Section {
                Picker("Voice engine", selection: $engine) {
                    ForEach(SpeechEngineKind.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: engine) { _, new in speech.setEngine(new) }
                LabeledContent("Speed") {
                    Picker("Speed", selection: $rate) {
                        ForEach(SpeechPrefs.rates, id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
                    }
                    .labelsHidden()
                }
            } footer: {
                Text("Articles are read in English only. On device works offline and sends nothing anywhere.")
            }

            Section {
                if !OnDeviceVoices.hasNaturalVoice {
                    Label {
                        Text("For a natural voice, open the Settings app, search for “Voices”, and download an English **Premium** or **Enhanced** voice (for example Ava, Zoe or Evan). Then come back here.")
                    } icon: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .font(.footnote)
                }
                ForEach(voices, id: \.identifier) { v in
                    Button {
                        voiceID = v.identifier
                        sample(v)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.name).foregroundStyle(.primary)
                                Text("\(OnDeviceVoices.regionLabel(v)) · \(OnDeviceVoices.qualityLabel(v))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if v.identifier == (OnDeviceVoices.selected()?.identifier ?? "") {
                                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
            } header: {
                Text("On-device voice")
            } footer: {
                Text("Tap a voice to select it and hear a sample. Premium voices sound the most natural.")
            }

            Section {
                if hasKey {
                    LabeledContent("API key", value: "Saved in Keychain")
                    Button("Remove API key", role: .destructive) {
                        ElevenLabs.removeKey()
                        hasKey = false
                        cloudVoices = []
                    }
                } else {
                    SecureField("ElevenLabs API key", text: $keyDraft)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Save key") {
                        do {
                            try ElevenLabs.saveKey(keyDraft)
                            keyDraft = ""
                            hasKey = true
                            Task { await loadCloudVoices() }
                        } catch {
                            cloudError = "Could not save the key to the Keychain."
                        }
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces).count < 10)
                }
                if hasKey {
                    if loadingVoices {
                        ProgressView()
                    } else if cloudVoices.isEmpty {
                        Button("Load voices") { Task { await loadCloudVoices() } }
                    } else {
                        Picker("Voice", selection: $cloudVoiceID) {
                            ForEach(cloudVoices) { v in
                                Text(v.detail.isEmpty ? v.name : "\(v.name) (\(v.detail))").tag(v.id)
                            }
                        }
                        .onChange(of: cloudVoiceID) { _, id in
                            cloudVoiceName = cloudVoices.first { $0.id == id }?.name ?? ""
                        }
                    }
                    if !cloudVoiceName.isEmpty && cloudVoices.isEmpty {
                        LabeledContent("Voice", value: cloudVoiceName)
                    }
                    TextField("Model", text: $cloudModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.body.monospaced())
                }
                if let cloudError {
                    Label(cloudError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }
            } header: {
                Text("Cloud voice (ElevenLabs)")
            } footer: {
                Text("Optional. When you use the cloud voice, the article text is sent to ElevenLabs to generate audio, billed to your ElevenLabs account. Audio is cached on this device so each paragraph is generated only once. Your key is stored in the iOS Keychain on this device only.")
            }

            Section {
                LabeledContent("Cached cloud audio", value: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                Button("Clear audio cache", role: .destructive) {
                    ElevenLabs.clearCache()
                    cacheBytes = 0
                }
                .disabled(cacheBytes == 0)
            }
        }
        .navigationTitle("Listening")
        .onAppear {
            voices = OnDeviceVoices.english()
            cacheBytes = ElevenLabs.cacheSize()
            if hasKey && cloudVoices.isEmpty { Task { await loadCloudVoices() } }
        }
        .onChange(of: rate) { _, new in speech.setRate(new) }
        .onDisappear { sampler.stopSpeaking(at: .immediate) }
    }

    private func sample(_ voice: AVSpeechSynthesisVoice) {
        sampler.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: "Here is how this voice reads a research article from Nature.")
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        sampler.speak(u)
    }

    private func loadCloudVoices() async {
        loadingVoices = true
        defer { loadingVoices = false }
        do {
            cloudVoices = try await ElevenLabs.voices()
            cloudError = nil
            if cloudVoiceID.isEmpty, let first = cloudVoices.first {
                cloudVoiceID = first.id
                cloudVoiceName = first.name
            }
        } catch {
            cloudError = error.localizedDescription
        }
    }
}
