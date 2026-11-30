// HaloModel.swift — ties the glasses, vision, voice and answers together.

import Foundation
import SwiftUI
import UIKit

struct Message: Identifiable {
    enum Who { case you, halo, system }
    let id = UUID()
    let who: Who
    let text: String
    let time = Date()
}

@MainActor
final class HaloModel: ObservableObject {
    let link = GlassesLink()
    let voice = Voice()
    let brain = Brain()

    @Published private(set) var frame: UIImage?
    @Published private(set) var detections: [Detection] = []
    @Published private(set) var display = "HALO\nready"         // mirror of the glasses display
    @Published private(set) var messages: [Message] = []
    @Published private(set) var memory: [String: (count: Int, last: Date)] = [:]
    @Published private(set) var thinking = false
    @Published private(set) var listening = false
    @Published var alert: String?
    @Published var watch: Set<String> { didSet { UserDefaults.standard.set(Array(watch), forKey: "watch") } }
    @Published var speakOnGlasses: Bool { didSet { UserDefaults.standard.set(speakOnGlasses, forKey: "speakGlasses") } }
    @Published var speakOnPhone: Bool { didSet { UserDefaults.standard.set(speakOnPhone, forKey: "speakPhone") } }

    static let watchable = ["person", "dog", "cat", "car", "bicycle", "bus", "motorcycle", "truck", "traffic light",
                            "backpack", "laptop", "cup", "bottle", "book", "keyboard", "chair"]

    private var answerUntil = Date.distantPast
    private var lastAnswer = ""
    private var lastAlert: [String: Date] = [:]
    private var recent: [(q: String, a: String)] = []

    init() {
        let d = UserDefaults.standard
        watch = Set(d.stringArray(forKey: "watch") ?? [])
        speakOnGlasses = d.object(forKey: "speakGlasses") as? Bool ?? true
        speakOnPhone = d.object(forKey: "speakPhone") as? Bool ?? false

        link.onFrame = { [weak self] img in self?.process(img) }
        link.onTap = { [weak self] in self?.ask("What am I looking at?") }
        link.onHold = { [weak self] in self?.repeatLast() }
        link.onTalkStart = { [weak self] in
            self?.listening = true
            self?.answerUntil = Date().addingTimeInterval(10)
            self?.display = "Listening..."
        }
        link.onTalkEnd = { [weak self] samples in
            guard let self else { return }
            Task {
                self.listening = false
                self.showOnGlasses("Thinking...", hold: 10)
                let q = await self.voice.transcribe(samples)
                if q.isEmpty { self.answer("Didn't catch that.") } else { self.ask(q) }
            }
        }
        link.onHudChange = { [weak self] on in
            guard let self else { return }
            if on {
                display = "HALO\non"
            } else {                     // plain glasses: drop the last frame and what's in view
                frame = nil; detections = []; listening = false; thinking = false
                display = ""
            }
        }
        Task { await voice.authorize() }
    }

    var connected: Bool { link.state == .live && link.hudOn }

    // MARK: - Vision

    private func process(_ img: UIImage) {
        guard link.hudOn else { return }
        frame = img
        if let cg = img.cgImage {
            detections = SceneReader.analyze(cg)
        }
        remember(detections)
        checkWatch(detections)
        if Date() > answerUntil {
            let top = detections.prefix(3).map { "\($0.label) \(Int($0.confidence * 100))%" }
            let t = top.isEmpty ? "HALO\nlooking..." : top.joined(separator: "\n")
            if t != display { showOnGlasses(t, hold: 0) }
        }
        link.requestFrame()
    }

    private func remember(_ dets: [Detection]) {
        let now = Date()
        for label in Set(dets.map(\.label)) {
            if let m = memory[label] {
                memory[label] = (now.timeIntervalSince(m.last) > 10 ? m.count + 1 : m.count, now)
            } else {
                memory[label] = (1, now)
            }
        }
    }

    private func checkWatch(_ dets: [Detection]) {
        let now = Date()
        for d in dets {
            guard let hit = watch.first(where: { d.label.contains($0) }) else { continue }
            defer { lastAlert[hit] = now }
            if let t = lastAlert[hit], now.timeIntervalSince(t) < 20 { continue }   // alert again only after 20 s out of view
            alert = hit
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showOnGlasses("! \(hit.uppercased())\nin view", hold: 4)
        }
    }

    func clearMemory() { memory = [:] }

    struct SeenRow: Identifiable { let id: String; let count: Int; let last: Date }
    var seenRows: [SeenRow] {
        memory.map { SeenRow(id: $0.key, count: $0.value.count, last: $0.value.last) }.sorted { $0.last > $1.last }
    }

    // MARK: - Glasses display

    func showOnGlasses(_ text: String, hold seconds: TimeInterval) {
        display = text
        answerUntil = Date().addingTimeInterval(seconds)
        link.show(text)
    }

    func sendNote(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lastAnswer = t
        showOnGlasses(t, hold: 15)
    }

    // MARK: - Questions

    private func answer(_ text: String) {
        lastAnswer = text
        messages.append(Message(who: .halo, text: text))
        showOnGlasses(text, hold: 9)
        if speakOnGlasses && link.hasVoice { link.say(text) }
        if speakOnPhone { voice.speak(text) }
    }

    func repeatLast() { if !lastAnswer.isEmpty { answer(lastAnswer) } }

    func ask(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        messages.append(Message(who: .you, text: q))
        if q.lowercased().hasPrefix("repeat") { repeatLast(); return }

        let mem = memory.mapValues { $0.last }
        if let instant = Brain.builtIn(q, seen: detections, memory: mem, connected: connected) {
            recent.append((q, instant)); recent = Array(recent.suffix(3))
            answer(instant)
            return
        }
        guard brain.aiReady else {
            answer("I can tell you what I see, the time, or what you saw earlier. Apple Intelligence isn't available for other questions.")
            return
        }
        thinking = true
        showOnGlasses("Thinking...", hold: 15)
        let context = """
        Time: \(Date().formatted(date: .complete, time: .shortened)).
        The glasses camera currently sees: \(detections.isEmpty ? "nothing recognized" : SceneReader.describe(detections)).
        Seen earlier: \(mem.isEmpty ? "nothing" : mem.map { "\($0.key) (\(Brain.ago($0.value)))" }.joined(separator: ", ")).
        """
        Task {
            let reply = await brain.answer(q, context: context, recent: recent) ?? "Sorry, I couldn't answer that."
            thinking = false
            recent.append((q, reply)); recent = Array(recent.suffix(3))
            answer(reply)
        }
    }

    // MARK: - Phone mic (hold to talk)

    func startTalking() {
        guard !voice.micActive else { return }
        listening = true
        showOnGlasses("Listening...", hold: 15)
        voice.startMic()
    }

    func stopTalking() {
        guard voice.micActive else { listening = false; return }
        Task {
            let q = await voice.stopMic()
            listening = false
            if q.isEmpty { answer("Didn't catch that.") } else { ask(q) }
        }
    }

    func clearConversation() { messages = []; recent = [] }
}
