// Prompter.swift — teleprompter: your notes or speech scroll on the glasses display, a few words at a time.
// Auto mode moves on at your speaking speed. Tap the glasses touch pad to pause / resume,
// or in manual mode, to go to the next part.

import Foundation

@MainActor
final class Prompter: ObservableObject {
    @Published var text: String { didSet { UserDefaults.standard.set(text, forKey: "prompterText"); if !running { rebuild() } } }
    @Published var wordsPerMinute: Double { didSet { UserDefaults.standard.set(wordsPerMinute, forKey: "prompterWPM") } }
    @Published var manual: Bool { didSet { UserDefaults.standard.set(manual, forKey: "prompterManual") } }
    @Published private(set) var running = false
    @Published private(set) var paused = false
    @Published private(set) var index = 0
    @Published private(set) var chunks: [String] = []

    /// shows a chunk on the glasses for the given number of seconds
    var onShow: ((_ chunk: String, _ seconds: Double) -> Void)?
    var onFinish: (() -> Void)?

    /// Characters per screen. The 0.49" display fits about 4 lines of 12.
    static let chunkChars = 36

    private var timer: Timer?

    init() {
        let d = UserDefaults.standard
        text = d.string(forKey: "prompterText") ?? "Paste your notes or speech here. HALO shows them on the glasses a few words at a time, at your speaking speed."
        wordsPerMinute = d.object(forKey: "prompterWPM") as? Double ?? 140
        manual = d.object(forKey: "prompterManual") as? Bool ?? false
        rebuild()
    }

    var current: String { chunks.indices.contains(index) ? chunks[index] : "" }
    var progress: Double { chunks.isEmpty ? 0 : Double(index + 1) / Double(chunks.count) }

    /// Splits the text into screens that end at a word, and at sentence ends where possible.
    private func rebuild() {
        var out: [String] = [], cur = ""
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            if !cur.isEmpty && cur.count + 1 + word.count > Self.chunkChars { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : " ") + word
            if let last = word.last, ".!?".contains(last), cur.count > Self.chunkChars / 2 { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        chunks = out
        if index >= chunks.count { index = 0 }
    }

    func start() {
        rebuild()
        guard !chunks.isEmpty else { return }
        running = true; paused = false; index = 0
        show()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        running = false; paused = false
    }

    /// Touch pad tap while the prompter runs.
    func tap() {
        guard running else { return }
        if manual { next() } else { paused ? resume() : pause() }
    }

    func pause() { guard running else { return }; paused = true; timer?.invalidate() }
    func resume() { guard running else { return }; paused = false; show() }

    func next() {
        guard running else { return }
        if index + 1 >= chunks.count { finish(); return }
        index += 1; show()
    }

    func back() {
        guard running, index > 0 else { return }
        index -= 1; show()
    }

    private func finish() { stop(); onFinish?() }

    private func show() {
        timer?.invalidate()
        let words = Double(current.split(separator: " ").count)
        let seconds = max(1.2, words / wordsPerMinute * 60 + 0.4)
        onShow?(current, manual ? 600 : seconds + 1)
        guard !manual, !paused else { return }
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.next() }
        }
    }
}
