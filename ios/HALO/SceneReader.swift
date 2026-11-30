// SceneReader.swift — recognizes what the glasses camera sees, using Apple's Vision framework.
// Runs fully on the iPhone. Frames are analysed in memory and not kept.

import Foundation
import CoreGraphics
import Vision

struct Detection: Identifiable, Hashable {
    let id = UUID()
    let label: String
    let confidence: Float
    /// Extra detail from a pack, e.g. the dog breed.
    var detail: String? = nil
    /// Normalized box with the origin at the top-left (nil for whole-image labels).
    let box: CGRect?

    init(label: String, confidence: Float, box: CGRect?, detail: String? = nil) {
        self.label = label; self.confidence = confidence; self.box = box; self.detail = detail
    }
    var shown: String { detail.map { "\(label) · \($0)" } ?? label }
}

enum SceneReader {
    /// Generic labels that don't help the wearer.
    private static let skip: Set<String> = ["people", "adult", "person", "structure", "indoor", "outdoor", "material",
                                           "textile", "wood_processed", "wood_natural", "consumer_electronics",
                                           "machine", "interior_room", "room", "liquid", "sky", "blue_sky", "land", "games"]

    static func analyze(_ image: CGImage, minConfidence: Float = 0.35) -> [Detection] {
        let classify = VNClassifyImageRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        let animals = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([classify, humans, animals])

        var out: [Detection] = []
        for h in humans.results ?? [] where h.confidence > 0.5 {
            out.append(Detection(label: "person", confidence: h.confidence, box: topLeft(h.boundingBox)))
        }
        for a in animals.results ?? [] {
            if let l = a.labels.first, l.confidence > 0.5 {
                out.append(Detection(label: l.identifier.lowercased(), confidence: l.confidence, box: topLeft(a.boundingBox)))
            }
        }
        let boxed = Set(out.map(\.label))
        for c in (classify.results ?? []).prefix(10) where c.confidence >= minConfidence && !skip.contains(c.identifier) {
            let label = c.identifier.replacingOccurrences(of: "_", with: " ")
            if !boxed.contains(label) { out.append(Detection(label: label, confidence: c.confidence, box: nil)) }
        }
        return out
    }

    /// Vision boxes have their origin at the bottom-left; SwiftUI draws from the top-left.
    private static func topLeft(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    /// "2 people, a cup and an apple"
    static func describe(_ dets: [Detection]) -> String {
        var counts: [(String, Int)] = []
        for d in dets {
            if let i = counts.firstIndex(where: { $0.0 == d.label }) { counts[i].1 += 1 } else { counts.append((d.label, 1)) }
        }
        let parts = counts.map { label, n -> String in
            if n > 1 { return "\(n) \(label == "person" ? "people" : label + "s")" }
            return "\("aeiou".contains(label.first ?? "x") ? "an" : "a") \(label)"
        }
        switch parts.count {
        case 0: return "nothing I recognize"
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        }
    }
}
