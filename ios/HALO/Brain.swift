// Brain.swift — answers questions.
// 1. Built-in answers: instant, for everyday questions (time, what's in view, counting, memory, maths).
// 2. Apple's on-device model (Foundation Models, iOS 26 + Apple Intelligence): free, private, no download.

import Foundation
import FoundationModels

@Generable
struct FoodGuess {
    @Guide(description: "Whether the things seen include a food or drink")
    var isFood: Bool
    @Guide(description: "Short name of the food, for example 'pad thai'")
    var food: String
    @Guide(description: "Typical serving, for example '1 plate' or '1 slice'")
    var serving: String
    @Guide(description: "Calories in that serving")
    var calories: Int
    @Guide(description: "Grams of protein")
    var protein: Int
    @Guide(description: "Grams of carbohydrate")
    var carbs: Int
    @Guide(description: "Grams of fat")
    var fat: Int
}

@MainActor
final class Brain: ObservableObject {
    @Published private(set) var status = ""
    @Published private(set) var aiReady = false

    init() { refresh() }

    func refresh() {
        let availability = SystemLanguageModel.default.availability
        if case .available = availability {
            aiReady = true
            status = "Apple Intelligence · on-device · ready"
        } else {
            aiReady = false
            status = "Apple Intelligence not available (\(String(describing: availability))). Built-in answers still work."
        }
    }

    /// Ask Apple's on-device model. Returns nil when it isn't available.
    func answer(_ question: String, context: String, recent: [(q: String, a: String)]) async -> String? {
        guard aiReady else { return nil }
        let instructions = """
        You are HALO, an assistant running on a pair of smart glasses with a tiny monochrome display. \
        Answer in one short sentence, under 110 characters, plain text, no markdown, no emoji. \
        If you are not sure, say so briefly.
        """
        var prompt = context + "\n"
        if !recent.isEmpty {
            prompt += "Recent conversation:\n" + recent.map { "Q: \($0.q)\nA: \($0.a)" }.joined(separator: "\n") + "\n"
        }
        prompt += "Question: \(question)"
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return Self.trim(response.content)
        } catch {
            return "Sorry, I couldn't answer that."
        }
    }

    /// Rough nutrition for a food the built-in table doesn't know, from the labels the camera saw.
    func estimateFood(_ labels: [String]) async -> Food? {
        guard aiReady, !labels.isEmpty else { return nil }
        let session = LanguageModelSession(instructions: "You estimate nutrition for one typical serving of a food. Use realistic average values.")
        do {
            let r = try await session.respond(to: "The camera sees: \(labels.joined(separator: ", ")). Which food is it, and what is its nutrition?",
                                              generating: FoodGuess.self)
            let g = r.content
            guard g.isFood, g.calories > 0 else { return nil }
            return Food(name: g.food, serving: g.serving, kcal: g.calories, protein: g.protein, carbs: g.carbs, fat: g.fat)
        } catch { return nil }
    }

    /// Fallback translation when Apple's Translate languages aren't downloaded.
    func translate(_ text: String, into language: String) async -> String? {
        guard aiReady else { return nil }
        let session = LanguageModelSession(instructions: "Translate the user's text into \(language). Reply with only the translation, nothing else.")
        guard let r = try? await session.respond(to: text) else { return nil }
        return r.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func trim(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 140 { s = String(s.prefix(137)) + "..." }
        return s
    }

    // MARK: - Built-in answers

    private static let alias: [String: String] = [
        "people": "person", "men": "person", "man": "person", "women": "person", "woman": "person", "kids": "person",
        "kid": "person", "children": "person", "child": "person", "guys": "person", "bike": "bicycle", "bikes": "bicycle",
        "motorbike": "motorcycle", "puppy": "dog", "kitten": "cat", "phone": "cellphone", "mobile": "cellphone", "sofa": "couch"
    ]
    static func singular(_ w: String) -> String {
        if let a = alias[w] { return a }
        var s = w
        if s.hasSuffix("ies") { s = String(s.dropLast(3)) + "y" }
        else if s.hasSuffix("ches") || s.hasSuffix("shes") || s.hasSuffix("xes") { s = String(s.dropLast(2)) }
        else if s.hasSuffix("s") && !s.hasSuffix("ss") { s = String(s.dropLast()) }
        return alias[s] ?? s
    }

    private static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
    private static func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    static func ago(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 5 { return "just now" }
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }

    /// Simple "a op b" maths without evaluating arbitrary text.
    static func maths(_ s: String) -> String? {
        let t = s.replacingOccurrences(of: "plus", with: "+").replacingOccurrences(of: "minus", with: "-")
            .replacingOccurrences(of: "multiplied by", with: "*").replacingOccurrences(of: "times", with: "*")
            .replacingOccurrences(of: "divided by", with: "/").replacingOccurrences(of: " x ", with: " * ")
        guard let m = match(t, #"(-?\d+(?:\.\d+)?)\s*([+\-*/])\s*(-?\d+(?:\.\d+)?)"#),
              let a = Double(m[1]), let b = Double(m[3]) else { return nil }
        let r: Double
        switch m[2] {
        case "+": r = a + b
        case "-": r = a - b
        case "*": r = a * b
        default: guard b != 0 else { return "Can't divide by zero." }; r = a / b
        }
        let fmt = { (x: Double) -> String in (x == x.rounded() && abs(x) < 1e15) ? String(Int(x)) : String(format: "%g", x) }
        let op = ["+": "+", "-": "-", "*": "×", "/": "÷"][m[2]] ?? m[2]
        return "\(fmt(a)) \(op) \(fmt(b)) = \(fmt(r))"
    }

    /// Returns an instant answer, or nil when the question needs the AI.
    static func builtIn(_ q: String, seen: [Detection], memory: [String: Date], connected: Bool) -> String? {
        let s = q.lowercased().trimmingCharacters(in: .punctuationCharacters).trimmingCharacters(in: .whitespaces)
        let now = Date()
        if has(s, #"\b(what time|the time|time is it)\b"#) {
            return "It's \(now.formatted(date: .omitted, time: .shortened))."
        }
        if has(s, #"\b(what day|the date|today's date|which day)\b"#) {
            return "Today is \(now.formatted(.dateTime.weekday(.wide).month(.wide).day()))."
        }
        if let m = match(s, #"how many (\w+)"#) {
            let c = singular(m[1])
            let n = seen.filter { $0.label == c }.count
            let name = c == "person" ? (n == 1 ? "person" : "people") : (n == 1 ? c : c + "s")
            return n > 0 ? "I can see \(n) \(name)." : "I don't see any \(c == "person" ? "people" : c + "s") right now."
        }
        if has(s, #"\b(what did i see|what have i seen|seen (earlier|before|today)|see earlier)\b"#) {
            let rows = memory.sorted { $0.value > $1.value }.prefix(4)
            return rows.isEmpty ? "I haven't seen anything yet." : "Earlier: " + rows.map { "\($0.key) (\(ago($0.value)))" }.joined(separator: ", ") + "."
        }
        if let m = match(s, #"(?:did|have) i (?:see|seen|pass|passed) (?:a |an |any |my |the )?(\w+)"#) {
            let c = singular(m[1])
            let article = "aeiou".contains(c.first ?? "x") ? "an" : "a"
            if let t = memory[c] { return "Yes, I saw \(article) \(c) \(ago(t))." }
            return "No, I haven't seen \(article) \(c) this session."
        }
        if let r = maths(s) { return r }
        if has(s, #"^(hi|hello|hey)( halo)?$"#) { return "Hi! Ask me what I see, or anything else." }
        if has(s, #"^(thanks|thank you)"#) { return "You're welcome." }
        if has(s, #"\b(what am i looking at|what do you see|what can you see|what is this|what's this|describe|in front of me)\b"#) {
            if !connected && seen.isEmpty { return "The glasses aren't connected yet." }
            return seen.isEmpty ? "I don't recognize anything right now." : "I see \(SceneReader.describe(seen))."
        }
        return nil
    }
}
