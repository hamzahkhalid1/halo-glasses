// Voice.swift — speech to text (on-device when the iPhone supports it) and spoken answers.

import Foundation
@preconcurrency import Speech
@preconcurrency import AVFoundation

/// Makes sure a callback-based API resumes its continuation only once.
final class Once: @unchecked Sendable {
    private var fired = false
    private let lock = NSLock()
    func run(_ f: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        if !fired { fired = true; f() }
    }
}

@MainActor
final class Voice: ObservableObject {
    @Published private(set) var micActive = false
    @Published private(set) var authorized = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let synth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private var micRequest: SFSpeechAudioBufferRecognitionRequest?

    func authorize() async {
        let speech = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        authorized = speech && mic
    }

    private func makeRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = false
        if recognizer?.supportsOnDeviceRecognition == true { req.requiresOnDeviceRecognition = true }   // voice stays on the phone
        return req
    }

    private func recognize(_ req: SFSpeechAudioBufferRecognitionRequest) async -> String {
        guard let rec = recognizer, rec.isAvailable else { return "" }
        let once = Once()
        return await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            rec.recognitionTask(with: req) { result, error in
                if let result, result.isFinal {
                    let text = result.bestTranscription.formattedString
                    once.run { cont.resume(returning: text) }
                } else if error != nil {
                    once.run { cont.resume(returning: "") }
                }
            }
        }
    }

    /// Voice recorded by the glasses mic (16 kHz mono floats).
    func transcribe(_ samples: [Float]) async -> String {
        guard samples.count > 16000 * 3 / 10,
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let dst = buf.floatChannelData?[0] else { return "" }
        buf.frameLength = buf.frameCapacity
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { dst.update(from: base, count: samples.count) }
        }
        let req = makeRequest()
        req.append(buf)
        req.endAudio()
        return await recognize(req)
    }

    /// Hold-to-talk with the iPhone's own mic.
    func startMic() {
        guard !micActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = makeRequest()
            micRequest = req
            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                req.append(buffer)
            }
            engine.prepare()
            try engine.start()
            micActive = true
        } catch {
            micActive = false
        }
    }

    func stopMic() async -> String {
        guard micActive, let req = micRequest else { return "" }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        micActive = false
        micRequest = nil
        req.endAudio()
        return await recognize(req)
    }

    /// Natural voice through the iPhone speaker or connected earbuds.
    func speak(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.speak(u)
    }

    func stopSpeaking() { synth.stopSpeaking(at: .immediate) }
}
