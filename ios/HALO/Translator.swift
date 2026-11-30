// Translator.swift — translates text the glasses read, on the iPhone.
// 1. Apple's Translate languages (free, offline once downloaded in Settings).
// 2. If that language isn't downloaded yet: Apple's on-device AI model.

import Foundation
import NaturalLanguage
import Translation

@MainActor
enum Translator {
    /// The language answers are translated into (the phone's language unless changed in Settings).
    static var target: Locale.Language {
        if let id = UserDefaults.standard.string(forKey: "translateTo") { return Locale.Language(identifier: id) }
        return Locale.current.language
    }

    static func name(_ lang: Locale.Language) -> String {
        let code = lang.languageCode?.identifier ?? lang.maximalIdentifier
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    static func detect(_ text: String) -> Locale.Language? {
        guard let l = NLLanguageRecognizer.dominantLanguage(for: text), l != .undetermined else { return nil }
        return Locale.Language(identifier: l.rawValue)
    }

    struct Result { let from: String; let text: String; let viaAI: Bool }

    /// nil when the text is already in the target language or can't be translated.
    static func translate(_ text: String, brain: Brain, into language: Locale.Language? = nil) async -> (result: Result?, note: String?) {
        guard let source = detect(text) else { return (nil, "I can't tell which language that is.") }
        let to = language ?? target
        if source.languageCode == to.languageCode { return (nil, "That's already in \(name(to)): \(text)") }

        let status = await LanguageAvailability().status(from: source, to: to)
        if status == .installed {
            do {
                let session = TranslationSession(installedSource: source, target: to)
                let r = try await session.translate(text)
                return (Result(from: name(source), text: r.targetText, viaAI: false), nil)
            } catch { /* fall through to the AI model */ }
        }
        if let t = await brain.translate(text, into: name(to)) {
            let tip = status == .supported ? "Tip: download \(name(source)) in Settings → Translation for better offline translations." : nil
            return (Result(from: name(source), text: t, viaAI: true), tip)
        }
        if status == .supported {
            return (nil, "\(name(source)) isn't downloaded yet. Add it in Settings → Translation.")
        }
        return (nil, "I can't translate \(name(source)) on this iPhone.")
    }
}
