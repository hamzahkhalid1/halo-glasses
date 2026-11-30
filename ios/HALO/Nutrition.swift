// Nutrition.swift — rough calories and macros for one typical serving of common foods.
// Values are typical figures (USDA-style averages). Real portions vary, so HALO always says "about".

import Foundation

struct Food {
    let name: String
    let serving: String
    let kcal: Int
    let protein: Int, carbs: Int, fat: Int     // grams

    /// For the phone: "Pizza (1 slice): about 285 kcal · protein 12 g · carbs 36 g · fat 10 g."
    var sentence: String {
        "\(name.capitalized) (\(serving)): about \(kcal) kcal · protein \(protein) g · carbs \(carbs) g · fat \(fat) g."
    }
    /// For the tiny glasses display.
    var glasses: String { "\(name.uppercased())\n~\(kcal) kcal\nP\(protein) C\(carbs) F\(fat)" }
}

@MainActor
enum Nutrition {
    // name: (serving, kcal, protein, carbs, fat)
    private static let table: [String: (String, Int, Int, Int, Int)] = [
        "pizza": ("1 slice", 285, 12, 36, 10),
        "hamburger": ("1 burger", 540, 34, 40, 27),
        "cheeseburger": ("1 burger", 600, 30, 42, 33),
        "hot dog": ("1 in a bun", 290, 10, 24, 17),
        "sandwich": ("1 sandwich", 350, 18, 38, 13),
        "burrito": ("1 burrito", 430, 18, 55, 15),
        "taco": ("1 taco", 170, 8, 13, 9),
        "french fries": ("medium portion", 365, 4, 48, 17),
        "fried chicken": ("2 pieces", 490, 38, 16, 30),
        "chicken": ("1 breast, cooked", 280, 53, 0, 6),
        "steak": ("1 steak, 220 g", 540, 58, 0, 34),
        "salmon": ("1 fillet, 150 g", 310, 33, 0, 19),
        "fish": ("1 fillet, 150 g", 200, 34, 0, 6),
        "sushi": ("6 pieces", 300, 12, 54, 4),
        "pasta": ("1 plate", 450, 16, 80, 8),
        "spaghetti": ("1 plate", 450, 16, 80, 8),
        "carbonara": ("1 plate", 650, 25, 75, 28),
        "lasagna": ("1 portion", 410, 22, 38, 19),
        "rice": ("1 cup, cooked", 205, 4, 45, 0),
        "fried rice": ("1 plate", 520, 12, 70, 20),
        "noodles": ("1 bowl", 380, 12, 70, 6),
        "ramen": ("1 bowl", 450, 18, 60, 15),
        "curry": ("1 bowl with rice", 600, 25, 70, 24),
        "soup": ("1 bowl", 150, 7, 18, 5),
        "salad": ("1 bowl", 150, 4, 10, 11),
        "caesar salad": ("1 bowl", 360, 10, 14, 30),
        "egg": ("1 large egg", 72, 6, 0, 5),
        "omelette": ("2-egg omelette", 190, 13, 1, 15),
        "bacon": ("3 slices", 130, 9, 0, 10),
        "pancake": ("3 pancakes", 520, 14, 82, 15),
        "waffle": ("1 waffle", 290, 8, 33, 14),
        "bread": ("1 slice", 80, 3, 14, 1),
        "toast": ("1 slice with butter", 120, 3, 14, 6),
        "bagel": ("1 bagel", 270, 10, 53, 2),
        "croissant": ("1 croissant", 230, 5, 26, 12),
        "muffin": ("1 muffin", 420, 6, 55, 20),
        "donut": ("1 donut", 260, 3, 31, 14),
        "doughnut": ("1 doughnut", 260, 3, 31, 14),
        "pretzel": ("1 large pretzel", 390, 9, 80, 4),
        "cake": ("1 slice", 350, 4, 50, 15),
        "cupcake": ("1 cupcake", 300, 3, 42, 14),
        "cookie": ("1 large cookie", 220, 2, 30, 11),
        "brownie": ("1 brownie", 230, 3, 30, 12),
        "ice cream": ("1 scoop", 140, 2, 16, 7),
        "chocolate": ("1 bar, 45 g", 235, 3, 26, 13),
        "cheese": ("30 g", 115, 7, 0, 9),
        "yogurt": ("1 pot, 150 g", 140, 8, 18, 4),
        "granola": ("1/2 cup", 300, 7, 32, 15),
        "oatmeal": ("1 bowl", 160, 6, 27, 3),
        "cereal": ("1 bowl with milk", 230, 7, 40, 4),
        "apple": ("1 medium", 95, 0, 25, 0),
        "banana": ("1 medium", 105, 1, 27, 0),
        "orange": ("1 medium", 62, 1, 15, 0),
        "lemon": ("1 lemon", 17, 1, 5, 0),
        "strawberry": ("1 cup", 50, 1, 12, 0),
        "grape": ("1 cup", 104, 1, 27, 0),
        "watermelon": ("1 wedge", 85, 2, 21, 0),
        "pineapple": ("1 cup", 82, 1, 22, 0),
        "mango": ("1 mango", 200, 3, 50, 1),
        "pear": ("1 medium", 100, 1, 27, 0),
        "peach": ("1 medium", 60, 1, 15, 0),
        "cherry": ("1 cup", 90, 2, 22, 0),
        "blueberry": ("1 cup", 85, 1, 21, 0),
        "avocado": ("1 avocado", 240, 3, 13, 22),
        "guacamole": ("1/2 cup", 180, 2, 10, 16),
        "fig": ("2 figs", 75, 1, 19, 0),
        "pomegranate": ("1 cup of seeds", 145, 3, 33, 2),
        "broccoli": ("1 cup", 30, 3, 6, 0),
        "cauliflower": ("1 cup", 27, 2, 5, 0),
        "carrot": ("1 medium", 25, 1, 6, 0),
        "corn": ("1 ear", 90, 3, 19, 1),
        "potato": ("1 medium, baked", 160, 4, 37, 0),
        "mashed potato": ("1 cup", 210, 4, 35, 7),
        "tomato": ("1 medium", 22, 1, 5, 0),
        "cucumber": ("1 cup", 16, 1, 4, 0),
        "mushroom": ("1 cup", 15, 2, 2, 0),
        "bell pepper": ("1 pepper", 30, 1, 7, 0),
        "zucchini": ("1 medium", 33, 2, 6, 0),
        "nuts": ("30 g", 175, 6, 6, 15),
        "peanut": ("30 g", 165, 7, 5, 14),
        "popcorn": ("3 cups", 95, 3, 19, 1),
        "chips": ("1 bag, 28 g", 150, 2, 15, 10),
        "falafel": ("4 pieces", 330, 13, 32, 18),
        "kebab": ("1 wrap", 650, 35, 55, 30),
        "shawarma": ("1 wrap", 600, 32, 50, 28),
        "biryani": ("1 plate", 600, 25, 75, 20),
        "samosa": ("2 samosas", 310, 6, 32, 18),
        "dumpling": ("6 dumplings", 280, 12, 33, 10),
        "spring roll": ("2 rolls", 200, 4, 22, 10),
        "pie": ("1 slice", 410, 4, 58, 19),
        "potpie": ("1 pie", 600, 18, 50, 36),
        "meat loaf": ("1 slice", 250, 18, 10, 15),
        "coffee": ("1 cup, black", 2, 0, 0, 0),
        "latte": ("1 medium", 190, 10, 18, 7),
        "espresso": ("1 shot", 3, 0, 0, 0),
        "cappuccino": ("1 medium", 120, 6, 10, 4),
        "tea": ("1 cup, no sugar", 2, 0, 0, 0),
        "milk": ("1 glass", 150, 8, 12, 8),
        "juice": ("1 glass", 110, 1, 26, 0),
        "smoothie": ("1 medium", 250, 4, 55, 2),
        "soda": ("1 can", 140, 0, 39, 0),
        "beer": ("1 bottle", 150, 2, 13, 0),
        "wine": ("1 glass", 125, 0, 4, 0)
    ]

    private static let alias: [String: String] = [
        "burger": "hamburger", "hotdog": "hot dog", "fries": "french fries", "french loaf": "bread",
        "granny smith": "apple", "banana bunch": "banana", "strawberries": "strawberry", "grapes": "grape",
        "chocolate sauce": "chocolate", "trifle": "cake", "consomme": "soup", "hot pot": "soup",
        "ice lolly": "ice cream", "frozen dessert": "ice cream", "head cabbage": "salad", "lettuce": "salad",
        "artichoke": "broccoli", "acorn squash": "potato", "butternut squash": "potato", "spaghetti squash": "zucchini",
        "custard apple": "mango", "jackfruit": "mango", "baked goods": "muffin", "pastry": "croissant",
        "dessert": "cake", "steak dinner": "steak", "seafood": "fish", "eggs": "egg", "noodle": "noodles"
    ]

    /// First label that is a known food, as a nutrition card.
    static func lookup(_ labels: [String]) -> Food? {
        for raw in labels {
            let l = raw.lowercased().replacingOccurrences(of: "_", with: " ")
            for key in [l, alias[l] ?? "", Brain.singular(l)] where !key.isEmpty {
                if let v = table[key] { return Food(name: key, serving: v.0, kcal: v.1, protein: v.2, carbs: v.3, fat: v.4) }
            }
        }
        return nil
    }
}
