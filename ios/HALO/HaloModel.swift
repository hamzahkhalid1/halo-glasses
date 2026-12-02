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

/// Things HALO can look for on request (voice, quick buttons or hand signs).
enum Look {
    case read, translate, colour, food, plant, landmark, breed, identify, allergens

    /// Text needs the sharper 800x600 frame.
    var wantsSharp: Bool { self == .read || self == .translate || self == .allergens }
    var busy: String {
        switch self {
        case .read: "Reading..."
        case .translate: "Translating..."
        case .colour: "Colour..."
        case .food: "Checking\nfood..."
        case .plant: "Which\nplant..."
        case .landmark: "Which\nplace..."
        case .breed: "Which\nbreed..."
        case .identify: "Looking..."
        case .allergens: "Checking\nlabel..."
        }
    }
}

@MainActor
final class HaloModel: ObservableObject {
    let link = GlassesLink()
    let voice = Voice()
    let brain = Brain()
    let packs = ModelPacks()
    let nav = Navigator()
    let prompter = Prompter()
    let fall = FallGuard()
    let allergy = AllergyGuard()
    let notes = MeetingNotes()
    let capture = Capture()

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
    @Published var handSigns: Bool { didSet { UserDefaults.standard.set(handSigns, forKey: "handSigns") } }
    @Published var trafficWarnings: Bool { didSet { UserDefaults.standard.set(trafficWarnings, forKey: "traffic") } }
    @Published var showNotifications: Bool { didSet { UserDefaults.standard.set(showNotifications, forKey: "notifications"); link.notificationsOn = showNotifications } }
    @Published private(set) var lastNotification: String?
    @Published var autoSleep: Bool { didSet { UserDefaults.standard.set(autoSleep, forKey: "autoSleep"); link.autoSleepOn = autoSleep } }
    @Published private(set) var lastSign: HandSign?

    private var pendingLook: Look?
    private var pendingFrames = 0
    private var wantSharp = false
    private var signSeen: HandSign?
    private var signStreak = 0
    private var signAt = Date.distantPast
    private var breedAt = Date.distantPast
    private var lastBreed: String?
    private var traffic = TrafficWatch()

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
        handSigns = d.object(forKey: "handSigns") as? Bool ?? true
        trafficWarnings = d.object(forKey: "traffic") as? Bool ?? true
        showNotifications = d.object(forKey: "notifications") as? Bool ?? true
        autoSleep = d.object(forKey: "autoSleep") as? Bool ?? true
        link.notificationsOn = showNotifications
        link.fallDetectionOn = fall.enabled
        link.autoSleepOn = autoSleep
        link.onFrame = { [weak self] img in self?.process(img) }
        link.onTap = { [weak self] in
            guard let self else { return }
            if fall.active { fall.cancel(); showOnGlasses("OK, glad\nyou're fine", hold: 2); return }
            if prompter.running { prompter.tap() } else { ask("What am I looking at?") }
        }
        link.onHold = { [weak self] in
            guard let self else { return }
            if prompter.running { prompter.back() } else { repeatLast() }
        }
        link.onNotification = { [weak self] app, title, message in
            guard let self else { return }
            let line = "\(app): \(title)" + (message.isEmpty ? "" : "\n\(message)")
            display = line                                   // the glasses are already showing it
            answerUntil = Date().addingTimeInterval(6)
            lastNotification = line
        }
        nav.onUpdate = { [weak self] glasses, speech, important in
            guard let self else { return }
            if important || Date() > answerUntil { display = glasses; link.show(glasses) }
            if let speech { speakOut(speech) }
        }
        fall.onEnabledChange = { [weak self] on in self?.link.fallDetectionOn = on }
        fall.onSpeak = { [weak self] text in self?.voice.speak(text) }       // on the phone: loud enough for people nearby
        fall.location = { [weak self] in self?.nav.lastLocation }
        link.onFall = { [weak self] in
            guard let self else { return }
            messages.append(Message(who: .system, text: "Fall detected"))
            fall.trigger()
        }
        link.onFallCancel = { [weak self] in
            guard let self else { return }
            fall.cancel()
            messages.append(Message(who: .system, text: "You tapped I'm OK. Fall alert cancelled."))
        }
        prompter.onShow = { [weak self] chunk, seconds in self?.showOnGlasses(chunk, hold: seconds) }
        prompter.onFinish = { [weak self] in self?.showOnGlasses("End of notes", hold: 3) }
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
        link.onSleepChange = { [weak self] sleeping in
            guard let self else { return }
            if sleeping {                    // taken off: drop the last frame and what was in view
                frame = nil; detections = []; pendingLook = nil; wantSharp = false; thinking = false
                display = ""
                if prompter.running { prompter.pause() }
            } else {
                display = "HALO\nawake"
            }
        }
        link.onHudChange = { [weak self] on in
            guard let self else { return }
            if on {
                display = "HALO\non"
            } else {                     // plain glasses: drop the last frame and what's in view
                frame = nil; detections = []; listening = false; thinking = false
                pendingLook = nil; wantSharp = false
                display = ""
            }
        }
        Task { await voice.authorize() }
    }

    var connected: Bool { link.state == .live && link.hudOn && !link.asleep }

    // MARK: - Vision

    private func process(_ img: UIImage) {
        guard link.hudOn, !link.asleep else { return }
        frame = img
        if let cg = img.cgImage {
            var dets = SceneReader.analyze(cg)
            if packs.objectsReady {                          // boxes for cars, bikes, buses and 80 everyday things
                let hasPeople = dets.contains { $0.label == "person" }
                let objs = packs.objects(cg).filter { $0.label != "person" || !hasPeople }
                let boxed = Set(objs.map(\.label))
                dets = dets.filter { $0.box != nil || !boxed.contains($0.label) } + objs
            }
            addBreed(&dets, cg)
            detections = dets
            if trafficWarnings, let warning = traffic.check(dets) { warnTraffic(warning) }
            if handSigns && !prompter.running && pendingLook == nil && !thinking, let sign = Lens.handSign(cg) { seeSign(sign) } else { signStreak = 0 }
        }
        remember(detections)
        checkWatch(detections)
        if Date() > answerUntil && !nav.active && !prompter.running {
            let top = detections.prefix(3).map { "\($0.detail ?? $0.label) \(Int($0.confidence * 100))%" }
            let t = top.isEmpty ? "HALO\nlooking..." : top.joined(separator: "\n")
            if t != display { showOnGlasses(t, hold: 0) }
        }
        if let kind = pendingLook {
            pendingFrames += 1
            // text waits for the sharp frame, which comes 2 frames later because the next frame is always
            // already on its way (older firmware never sends one, so give up after 4 frames)
            if !kind.wantsSharp || img.size.width > 400 || pendingFrames >= 4 {
                pendingLook = nil
                Task { await run(kind, on: img) }
            }
        }
        // the link already asked for the next frame when this one arrived; a sharp one comes with the request after
        if wantSharp { link.sharpNext = true }
        wantSharp = false
    }

    /// With the dog breeds pack: label dogs with their breed (checked every 3 s while a dog is in view).
    private func addBreed(_ dets: inout [Detection], _ cg: CGImage) {
        guard packs.dogsReady, dets.contains(where: { $0.label == "dog" }) else { lastBreed = nil; return }
        if Date().timeIntervalSince(breedAt) > 3 {
            breedAt = Date()
            lastBreed = packs.breed(cg)?.name
        }
        if let b = lastBreed { for i in dets.indices where dets[i].label == "dog" { dets[i].detail = b } }
    }

    // MARK: - Traffic warning

    private func warnTraffic(_ warning: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        alert = warning
        showOnGlasses("!! " + warning.uppercased(), hold: 3)
        speakOut(warning)
    }

    /// Speaks short prompts (directions, warnings) wherever answers are spoken.
    private func speakOut(_ text: String) {
        if speakOnGlasses && link.hasVoice { link.say(text) }
        if speakOnPhone { voice.speak(text) }
    }

    // MARK: - Directions

    func navigate(to place: String) async {
        answer("Looking for \(place)...")
        let found = await nav.search(place)
        guard let first = found.first else { answer("I couldn't find \(place)."); return }
        answer(await nav.start(to: first))
    }

    func stopDirections() { nav.stop(); answer("Directions stopped.") }

    static func navIntent(_ q: String) -> String? {
        let s = q.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in [#"^(?:take me|navigate|directions|get me|guide me|walk me|drive me)\s+(?:to|towards)\s+(.+)$"#,
                  #"^how (?:do|can) i get to\s+(.+)$"#, #"^directions\s+(.+)$"#, #"^(?:go|navigate) to\s+(.+)$"#] {
            if let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
               let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
               let r = Range(m.range(at: 1), in: s) {
                return String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
            }
        }
        return nil
    }

    // MARK: - Hand signs

    /// A sign must be seen in 2 frames in a row, and signs are ignored for 4 s after one is used.
    private func seeSign(_ s: HandSign) {
        if s == signSeen { signStreak += 1 } else { signSeen = s; signStreak = 1 }
        guard signStreak >= 2, Date().timeIntervalSince(signAt) > 4 else { return }
        signAt = Date(); signStreak = 0; lastSign = s
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        messages.append(Message(who: .system, text: "\(s.symbol) \(s.rawValue.capitalized): \(s.action)"))
        switch s {
        case .thumbsUp: look(.read)
        case .peace: look(.translate)
        case .point: look(.identify)
        case .openPalm: stop()
        }
    }

    /// Open hand: stop talking and clear the display.
    func stop() {
        voice.stopSpeaking()
        pendingLook = nil; thinking = false
        showOnGlasses("HALO\nready", hold: 2)
    }

    // MARK: - Looking for something specific

    func look(_ kind: Look) {
        switch kind {
        case .allergens where !allergy.isSet:
            answer("Choose your allergies in Settings → Allergies first."); return
        case .plant where !packs.plantsReady:
            answer("To recognise plants, download Plants & flowers in Settings → Recognition packs."); return
        case .landmark where !packs.landmarksReady:
            answer("To recognise landmarks, download a Landmarks pack in Settings → Recognition packs."); return
        case .breed where !packs.dogsReady:
            answer("To recognise dog breeds, download Dog breeds in Settings → Recognition packs."); return
        default: break
        }
        if connected {
            pendingLook = kind; pendingFrames = 0; wantSharp = kind.wantsSharp
            thinking = true
            showOnGlasses(kind.busy, hold: 12)
        } else if let f = frame {
            thinking = true
            Task { await run(kind, on: f) }
        } else {
            answer("The glasses aren't connected yet.")
        }
    }

    private func run(_ kind: Look, on img: UIImage) async {
        await Task.yield()                    // let the screen show "Thinking" first
        defer { thinking = false }
        guard let cg = img.cgImage else { answer("I couldn't see that."); return }
        switch kind {
        case .read:
            let t = Lens.readText(cg)
            answer(t.isEmpty ? "I can't find any text. Move a little closer and hold still." : "It says: \(t)")

        case .translate:
            let t = Lens.readText(cg)
            guard !t.isEmpty else { answer("I can't find any text to translate. Move a little closer."); return }
            let (r, note) = await Translator.translate(t, brain: brain)
            if let r {
                answer("\(r.from): \(r.text)")
                if let note { messages.append(Message(who: .system, text: note)) }
            } else {
                answer(note ?? "I couldn't translate that.")
            }

        case .colour:
            answer(Lens.colour(cg))

        case .food:
            await food(cg)

        case .plant:
            if let f = packs.features(cg), let r = packs.classify("plants", features: f), r.confidence >= 0.2 {
                answer("Looks like \(ModelPacks.plantName(r.label)), \(Int(r.confidence * 100))% sure.")
            } else {
                answer("I'm not sure which plant that is. Get closer to a flower or leaf.")
            }

        case .landmark:
            if let f = packs.features(cg), let r = packs.landmark(f), r.confidence >= 0.2 {
                answer("That looks like \(r.label), \(Int(r.confidence * 100))% sure.")
            } else {
                answer("I don't recognise this place. Make sure its region's Landmarks pack is downloaded.")
            }

        case .breed:
            if let b = packs.breed(cg) {
                answer("Looks like a \(b.name), \(Int(b.confidence * 100))% sure.")
            } else {
                answer("I don't see a dog I can recognise.")
            }

        case .identify:
            await identify(cg)

        case .allergens:
            await checkAllergens(cg)
        }
    }

    /// Calories and macros: built-in table first, then Apple's on-device model for other foods.
    private func food(_ cg: CGImage) async {
        var labels = SceneReader.analyze(cg, minConfidence: 0.15).filter { $0.box == nil }.map(\.label)
        if packs.dogsReady { labels += packs.imagenet(cg).filter { $0.confidence > 0.1 }.map(\.label) }
        if let f = Nutrition.lookup(labels) {
            answer(f.sentence, glasses: f.glasses)
        } else if let f = await brain.estimateFood(labels) {
            answer(f.sentence + " (AI estimate)", glasses: f.glasses)
        } else {
            answer(labels.isEmpty ? "I can't see any food." : "I can't tell what food that is. Try getting closer.")
        }
    }

    /// Reads an ingredients label and looks for your allergens (translating the label to English first if needed).
    private func checkAllergens(_ cg: CGImage) async {
        var text = Lens.readText(cg)
        guard text.count > 8 else { answer("I can't read an ingredients list. Hold it closer, flat and still."); return }
        if let lang = Translator.detect(text), lang.languageCode?.identifier != "en" {
            let (r, _) = await Translator.translate(text, brain: brain, into: Locale.Language(identifier: "en"))
            if let r { text = r.text }
        }
        let res = allergy.check(text)
        if !res.contains.isEmpty {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            let names = res.contains.map { $0.allergen }
            let detail = res.contains.map { $0.allergen.hasPrefix($0.word) ? $0.allergen : "\($0.allergen) (\($0.word))" }
            alert = "Contains " + Self.list(names)
            answer("Warning: this contains \(Self.list(detail)).", glasses: "!! CONTAINS\n" + names.joined(separator: ", ").uppercased())
        } else if !res.mayContain.isEmpty {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            answer("None of your allergens are listed, but it may contain traces of \(Self.list(res.mayContain)).",
                   glasses: "MAY CONTAIN\n" + res.mayContain.joined(separator: ", ").uppercased())
        } else {
            answer("I didn't find \(allergy.summary) in the text I could read. Labels can be hard to read, so check it yourself too.",
                   glasses: "None found\n(check the\nlabel too)")
        }
    }

    /// "a, b and c"
    static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    // MARK: - Meeting notes

    func startNotes() {
        let msg = notes.start()
        answer(msg, glasses: notes.listening ? "* NOTES\nlistening" : nil)
    }

    func stopNotes() {
        guard notes.listening else { answer("Meeting notes aren't running."); return }
        showOnGlasses("Writing\nsummary...", hold: 20)
        Task {
            let title = await notes.stop(brain: brain)
            answer("Meeting notes saved: \(title). They're in the Ask tab.", glasses: "Notes saved:\n\(title)")
        }
    }

    /// Pointing / "what's that?": the most specific answer HALO can give.
    private func identify(_ cg: CGImage) async {
        let dets = SceneReader.analyze(cg, minConfidence: 0.2)
        let labels = dets.map(\.label)
        func any(_ words: [String]) -> Bool { labels.contains { l in words.contains { l.contains($0) } } }

        if packs.dogsReady, labels.contains("dog"), let b = packs.breed(cg) {
            answer("That's a dog, probably a \(b.name)."); return
        }
        let plantish = packs.plantsReady && any(["plant", "flower", "tree", "leaf", "foliage", "garden", "blossom", "shrub", "grass"])
        let placeish = packs.landmarksReady && any(["building", "architecture", "tower", "bridge", "monument", "church", "castle",
                                                   "statue", "cathedral", "temple", "palace", "mosque", "skyscraper", "mountain",
                                                   "waterfall", "fountain", "arch", "ruins", "landmark"])
        if plantish || placeish, let f = packs.features(cg) {
            if plantish, let r = packs.classify("plants", features: f), r.confidence >= 0.25 {
                answer("That's \(ModelPacks.plantName(r.label))."); return
            }
            if placeish, let r = packs.landmark(f), r.confidence >= 0.25 {
                answer("That looks like \(r.label)."); return
            }
        }
        if let f = Nutrition.lookup(labels) { answer(f.sentence, glasses: f.glasses); return }
        let text = Lens.readText(cg, fast: true)
        if text.count >= 3 { answer("It says: \(text)"); return }
        answer(dets.isEmpty ? "I don't recognize anything right now." : "I see \(SceneReader.describe(dets)).")
    }

    /// Questions that need a specific kind of look.
    static func intent(_ q: String) -> Look? {
        let s = q.lowercased()
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has(#"\btranslat|\bin english\b|what does (this|that|it) mean"#) { return .translate }
        if has(#"^read\b|\bread (this|that|it|the)\b|what does (this|that|it|the \w+) say|what's written|what is written"#) { return .read }
        if has(#"\bcolou?rs?\b"#) { return .colour }
        if has(#"\b(allerg\w*|safe for me|safe to eat|can i eat|ingredients?|check (the )?label)\b"#) { return .allergens }
        if has(#"\b(calorie|calories|kcal|macros?|protein|carbs?|nutrition|how healthy)\b"#) { return .food }
        if has(#"\b(breed|what (kind|type|sort) of dog|what dog)\b"#) { return .breed }
        if has(#"\b(plant|flower|tree|leaf|weed|bush)\b"#) { return .plant }
        if has(#"\b(landmark|monument|what building|which building|what place|where am i|famous)\b"#) { return .landmark }
        if has(#"^(what's that|what is that|identify)"#) { return .identify }
        return nil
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
            alert = "Watch: \(hit) in view"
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

    /// glasses: a shorter version for the tiny display (optional).
    private func answer(_ text: String, glasses: String? = nil) {
        lastAnswer = text
        messages.append(Message(who: .halo, text: text))
        showOnGlasses(glasses ?? text, hold: 9)
        if speakOnGlasses && link.hasVoice { link.say(text) }
        if speakOnPhone { voice.speak(text) }
    }

    func repeatLast() { if !lastAnswer.isEmpty { answer(lastAnswer) } }

    func ask(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        messages.append(Message(who: .you, text: q))
        if q.lowercased().hasPrefix("repeat") { repeatLast(); return }
        let lower = q.lowercased()
        if lower.range(of: #"\b(start|begin|take) (the )?(meeting )?notes\b"#, options: .regularExpression) != nil { startNotes(); return }
        if lower.range(of: #"\b(stop|end|finish) (the )?(meeting )?notes\b"#, options: .regularExpression) != nil { stopNotes(); return }
        if let kind = Capture.parse(q) { Task { answer(await capture.save(kind)) }; return }
        if lower.range(of: #"\b(stop|cancel|end|quit) (the )?(navigation|directions|route)\b"#, options: .regularExpression) != nil {
            stopDirections(); return
        }
        if let place = Self.navIntent(q) { Task { await navigate(to: place) }; return }
        if lower.range(of: #"\b(start|open|begin) (the )?(teleprompter|prompter|my notes)\b"#, options: .regularExpression) != nil {
            prompter.start(); answer("Teleprompter started. Tap the glasses to pause."); return
        }
        if lower.range(of: #"\b(stop|close|end) (the )?(teleprompter|prompter)\b"#, options: .regularExpression) != nil {
            prompter.stop(); answer("Teleprompter stopped."); return
        }
        if let kind = Self.intent(q) { look(kind); return }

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
        if notes.listening { answer("The phone mic is taking meeting notes. Stop them first, or hold the glasses touch pad to talk."); return }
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
