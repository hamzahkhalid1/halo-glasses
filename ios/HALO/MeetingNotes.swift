// MeetingNotes.swift — turns a meeting into a short summary, on the iPhone.
//
// While it runs, the iPhone mic is turned into text on the phone (never uploaded). No audio is
// recorded or saved. When you stop, Apple's on-device AI writes the summary (key points,
// decisions, action items) and the word-for-word text is thrown away. Only the summary is kept.
//
// Always tell people you're taking notes: in many places it's the law, and it's polite.

import Foundation
@preconcurrency import Speech
@preconcurrency import AVFoundation
import FoundationModels

struct MeetingNote: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let minutes: Int
    let title: String
    let summary: String
}

@Generable
struct NoteSummary {
    @Guide(description: "A short title for the meeting, 2 to 6 words")
    var title: String
    @Guide(description: "The main points discussed, each one short sentence")
    var keyPoints: [String]
    @Guide(description: "Decisions that were made, if any")
    var decisions: [String]
    @Guide(description: "Action items, with who will do them if that was said")
    var actions: [String]
}

/// Holds the live speech request so the audio thread can reach it.
final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var req: SFSpeechAudioBufferRecognitionRequest?
    func set(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.lock(); req = r; lock.unlock() }
    func append(_ b: AVAudioPCMBuffer) { lock.lock(); req?.append(b); lock.unlock() }
}

@MainActor
final class MeetingNotes: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var summarizing = false
    @Published private(set) var started: Date?
    @Published private(set) var words = 0
    @Published private(set) var status = ""
    @Published private(set) var notes: [MeetingNote] = []

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private let box = RequestBox()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var segments: [Int: String] = [:]     // text of each ~50 s piece, in memory only
    private var segment = 0
    private var rotateTimer: Timer?
    private static let file = URL.documentsDirectory.appending(path: "meeting-notes.json")

    init() {
        if let d = try? Data(contentsOf: Self.file), let n = try? JSONDecoder().decode([MeetingNote].self, from: d) { notes = n }
    }

    private func save() { try? JSONEncoder().encode(notes).write(to: Self.file, options: .completeFileProtection) }

    // MARK: - Listening

    @discardableResult
    func start() -> String {
        guard !listening, !summarizing else { return "Meeting notes are already running." }
        guard let rec = recognizer, rec.isAvailable, rec.supportsOnDeviceRecognition else {
            status = "This iPhone can't turn speech into text offline, so meeting notes are off (nothing is sent online)."
            return "Meeting notes need on-device speech recognition, which this iPhone doesn't have."
        }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try s.setActive(true)
            let input = engine.inputNode
            let box = self.box
            input.installTap(onBus: 0, bufferSize: 2048, format: input.outputFormat(forBus: 0)) { buf, _ in box.append(buf) }
            engine.prepare()
            try engine.start()
        } catch {
            status = "Couldn't start the microphone."
            return "I couldn't start the microphone."
        }
        segments = [:]; segment = 0; words = 0; status = ""
        started = Date(); listening = true
        newSegment()
        // speech requests work best in shorter pieces, so start a fresh one every 50 seconds
        rotateTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.newSegment() }
        }
        return "Taking meeting notes. Make sure everyone knows."
    }

    private func newSegment() {
        request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        request = req
        box.set(req)
        segment += 1
        let id = segment
        task = recognizer?.recognitionTask(with: req) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            Task { @MainActor in
                guard let self else { return }
                self.segments[id] = text
                self.words = self.segments.values.reduce(0) { $0 + $1.split(separator: " ").count }
            }
        }
    }

    /// Stops listening and writes the summary. Returns the title.
    func stop(brain: Brain) async -> String {
        guard listening else { return "" }
        rotateTimer?.invalidate()
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); box.set(nil)
        listening = false
        summarizing = true
        try? await Task.sleep(for: .seconds(1.5))          // let the last words finish
        task = nil; request = nil
        let text = segments.keys.sorted().compactMap { segments[$0] }.joined(separator: " ")
        segments = [:]                                     // the word-for-word text is dropped here
        let minutes = max(1, Int(Date().timeIntervalSince(started ?? Date()) / 60))

        let note: MeetingNote
        if text.split(separator: " ").count < 15 {
            note = MeetingNote(date: Date(), minutes: minutes, title: "Short meeting", summary: "Not enough was said to summarise.")
        } else if brain.aiReady, let s = await summarize(text) {
            note = MeetingNote(date: Date(), minutes: minutes, title: s.title, summary: Self.format(s))
        } else {
            note = MeetingNote(date: Date(), minutes: minutes, title: "Meeting notes", summary: Self.simpleSummary(text))
        }
        notes.insert(note, at: 0); save()
        summarizing = false; started = nil; words = 0
        return note.title
    }

    func delete(_ note: MeetingNote) { notes.removeAll { $0.id == note.id }; save() }

    // MARK: - Summaries

    /// Long meetings don't fit in the model at once: summarise in parts, then summarise the parts.
    private func summarize(_ text: String) async -> NoteSummary? {
        var parts: [String] = [], cur = ""
        for sentence in text.components(separatedBy: ". ") {
            if cur.count + sentence.count > 3000 { parts.append(cur); cur = "" }
            cur += sentence + ". "
        }
        if !cur.isEmpty { parts.append(cur) }
        do {
            var notesText = text
            if parts.count > 1 {
                var bullets: [String] = []
                for p in parts {
                    let s = LanguageModelSession(instructions: "You take meeting notes. Reply with short bullet points only.")
                    bullets.append(try await s.respond(to: "Notes for this part of a meeting (key points, decisions, action items with owners):\n\n\(p)").content)
                }
                notesText = bullets.joined(separator: "\n")
            }
            let s = LanguageModelSession(instructions: "You write clear, short meeting summaries. Only include what was actually said.")
            return try await s.respond(to: "Summarise this meeting:\n\n\(notesText)", generating: NoteSummary.self).content
        } catch {
            return nil
        }
    }

    private static func format(_ s: NoteSummary) -> String {
        var out: [String] = []
        if !s.keyPoints.isEmpty { out.append("Key points\n" + s.keyPoints.map { "• " + $0 }.joined(separator: "\n")) }
        if !s.decisions.isEmpty { out.append("Decisions\n" + s.decisions.map { "• " + $0 }.joined(separator: "\n")) }
        if !s.actions.isEmpty { out.append("Action items\n" + s.actions.map { "• " + $0 }.joined(separator: "\n")) }
        return out.joined(separator: "\n\n")
    }

    /// Without Apple Intelligence: keep the sentences that sound like decisions or tasks.
    private static func simpleSummary(_ text: String) -> String {
        let keys = ["decide", "decided", "agree", "agreed", "will ", "need to", "should", "deadline", "by monday", "by friday", "next week", "action", "follow up"]
        let picks = text.components(separatedBy: ". ").filter { s in keys.contains { s.lowercased().contains($0) } }.prefix(8)
        if picks.isEmpty { return "Apple Intelligence wasn't available, and no clear decisions or tasks were found." }
        return "Possible decisions and tasks (Apple Intelligence wasn't available, so this is a simple pick of sentences)\n" + picks.map { "• " + $0 }.joined(separator: "\n")
    }
}
