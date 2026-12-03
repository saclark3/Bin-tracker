import Foundation
import Observation
import Speech
import AVFoundation

/// Live speech-to-text for Easy Add. Uses on-device recognition when the iPhone supports it,
/// so nothing needs an account or API key.
@Observable
@MainActor
final class VoiceTranscriber {
    enum Phase: Equatable {
        case idle
        case listening
        /// Audio stopped; waiting for the recognizer's final text.
        case finishing
    }

    private(set) var phase: Phase = .idle
    /// Everything heard so far, including earlier recordings in this session.
    var transcript = ""
    private(set) var problem: String?

    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: .current)
        ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// Text from earlier recordings, kept when the user taps the mic again to add more.
    @ObservationIgnored private var earlierText = ""
    @ObservationIgnored private var recordingID = 0

    /// Longest single recording. Apple's recognizer works best under about a minute.
    static let maxSeconds: Double = 55

    /// Starts listening. `hints` are words to favour, such as the household's bin IDs.
    func start(hints: [String] = []) async {
        guard phase == .idle else { return }
        problem = nil
        if let denial = await Self.authorize() {
            problem = denial
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now. You can type the list instead."
            return
        }

        earlierText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        recordingID += 1
        let id = recordingID

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.contextualStrings = hints
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

            Self.installTap(on: engine.inputNode, feeding: request)
            engine.prepare()
            try engine.start()

            self.request = request
            phase = .listening
            task = Self.recognize(with: recognizer, request: request) { [weak self] text, done in
                Task { @MainActor in self?.receive(text, done: done, recording: id) }
            }
        } catch {
            stopAudio()
            problem = "Couldn't start the microphone (\(error.localizedDescription))."
            return
        }

        // Stop automatically before the recognizer's own limit.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.maxSeconds))
            guard let self, self.recordingID == id, self.phase == .listening else { return }
            self.stop()
        }
    }

    /// Stops listening. The final text arrives shortly after; `phase` returns to `.idle` then.
    func stop() {
        guard phase == .listening else { return }
        phase = .finishing
        stopAudio()
        request?.endAudio()
        let id = recordingID
        // Don't wait forever if the recognizer never sends a final result.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, self.recordingID == id, self.phase == .finishing else { return }
            self.finish()
        }
    }

    /// Stops without waiting (e.g. the sheet was closed).
    func cancel() {
        recordingID += 1
        stopAudio()
        task?.cancel()
        finish()
    }

    private func receive(_ text: String?, done: Bool, recording id: Int) {
        guard id == recordingID else { return }
        if let text, !text.isEmpty {
            transcript = earlierText.isEmpty ? text : earlierText + "\n" + text
        }
        if done {
            stopAudio()
            finish()
        }
    }

    private func finish() {
        task = nil
        request = nil
        phase = .idle
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // These run their closures on audio / recognizer threads, so they must not be main-actor isolated.

    nonisolated private static func installTap(on input: AVAudioInputNode,
                                               feeding request: SFSpeechAudioBufferRecognitionRequest) {
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func recognize(with recognizer: SFSpeechRecognizer,
                                              request: SFSpeechAudioBufferRecognitionRequest,
                                              update: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            update(text, (result?.isFinal ?? false) || error != nil)
        }
    }

    /// Returns a message to show if the user hasn't allowed speech recognition or the microphone.
    nonisolated private static func authorize() async -> String? {
        let speech = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard speech == .authorized else {
            return "Speech recognition is turned off for Bins. Turn it on in Settings › Privacy & Security › Speech Recognition, or type the list instead."
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            return "Bins can't use the microphone. Turn it on in Settings › Privacy & Security › Microphone, or type the list instead."
        }
        return nil
    }
}
