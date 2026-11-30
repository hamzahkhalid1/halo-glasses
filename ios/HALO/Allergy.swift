// Allergy.swift — checks an ingredients label for the things you're allergic to.
// HALO reads the label (one sharp frame), translates it to English if needed, and looks for each
// allergen and its other names (for example milk: whey, casein, lactose, butter).
// Labels can be small, curved or blurry, so a "nothing found" answer always says to check yourself.

import Foundation

@MainActor
final class AllergyGuard: ObservableObject {
    /// The 14 major allergens (UK/EU list) and their common other names on labels.
    static let allergens: [(name: String, words: [String])] = [
        ("peanuts", ["peanut", "groundnut", "arachis"]),
        ("tree nuts", ["almond", "hazelnut", "walnut", "cashew", "pecan", "pistachio", "macadamia", "brazil nut", "praline", "marzipan", "nut"]),
        ("milk", ["milk", "whey", "casein", "caseinate", "lactose", "butter", "cream", "cheese", "yoghurt", "yogurt", "ghee", "lactalbumin"]),
        ("eggs", ["egg", "albumen", "albumin", "ovalbumin", "lysozyme", "mayonnaise", "meringue"]),
        ("gluten", ["wheat", "gluten", "barley", "rye", "spelt", "kamut", "malt", "semolina", "couscous", "bulgur", "oats"]),
        ("soy", ["soy", "soya", "soybean", "edamame", "tofu", "miso", "tempeh"]),
        ("fish", ["fish", "anchovy", "cod", "salmon", "tuna", "haddock", "pollock", "sardine", "mackerel"]),
        ("shellfish", ["shrimp", "prawn", "crab", "lobster", "crayfish", "crustacean", "langoustine", "scampi"]),
        ("molluscs", ["mussel", "oyster", "clam", "scallop", "squid", "octopus", "mollusc", "mollusk", "snail"]),
        ("sesame", ["sesame", "tahini", "benne"]),
        ("mustard", ["mustard"]),
        ("celery", ["celery", "celeriac"]),
        ("sulphites", ["sulphite", "sulfite", "sulphur dioxide", "sulfur dioxide", "metabisulphite", "metabisulfite"]),
        ("lupin", ["lupin", "lupine"])
    ]

    @Published var selected: Set<String> { didSet { UserDefaults.standard.set(Array(selected), forKey: "allergies") } }
    @Published var custom: String { didSet { UserDefaults.standard.set(custom, forKey: "allergiesCustom") } }

    init() {
        selected = Set(UserDefaults.standard.stringArray(forKey: "allergies") ?? [])
        custom = UserDefaults.standard.string(forKey: "allergiesCustom") ?? ""
    }

    var isSet: Bool { !selected.isEmpty || !customWords.isEmpty }
    var customWords: [String] {
        custom.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }
    var summary: String { (Self.allergens.map(\.name).filter(selected.contains) + customWords).joined(separator: ", ") }

    struct Result {
        var contains: [(allergen: String, word: String)] = []
        var mayContain: [String] = []
        var isEmpty: Bool { contains.isEmpty && mayContain.isEmpty }
    }

    func check(_ text: String) -> Result {
        let t = " " + text.lowercased().replacingOccurrences(of: "\n", with: " ") + " "
        // the "may contain ..." part only counts as a warning about traces
        var main = t, traces = ""
        if let r = t.range(of: #"(may contain|may also contain|traces of|made in a (factory|facility)|produced in a)"#, options: .regularExpression) {
            let tail = t[r.lowerBound...]
            let end = tail.firstIndex(of: ".") ?? tail.endIndex
            traces = String(tail[..<end]); main = t.replacingCharacters(in: r.lowerBound..<end, with: " ")
        }
        var list = Self.allergens.filter { selected.contains($0.name) }
        list += customWords.map { (name: $0, words: [$0]) }

        var out = Result()
        for (name, words) in list {
            if let w = words.first(where: { Self.has($0, in: main) }) { out.contains.append((name, w)) }
            else if words.contains(where: { Self.has($0, in: traces) }) { out.mayContain.append(name) }
        }
        return out
    }

    /// whole word, allowing plurals ("peanuts", "eggs")
    private static func has(_ word: String, in text: String) -> Bool {
        let w = NSRegularExpression.escapedPattern(for: word)
        return text.range(of: #"\b\#(w)(s|es)?\b"#, options: .regularExpression) != nil
    }
}
