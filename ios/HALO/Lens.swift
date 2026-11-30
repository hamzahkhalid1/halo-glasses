// Lens.swift — extra things HALO can recognize with Apple's built-in Vision framework:
// text, colours and hand signs. No download needed; everything runs on the iPhone.

import Foundation
import CoreGraphics
import Vision

enum HandSign: String {
    case thumbsUp = "thumbs up", peace = "peace sign", point = "pointing", openPalm = "open hand"

    var symbol: String {
        switch self { case .thumbsUp: "👍"; case .peace: "✌️"; case .point: "👉"; case .openPalm: "✋" }
    }
    var action: String {
        switch self { case .thumbsUp: "read text"; case .peace: "translate"; case .point: "what's that?"; case .openPalm: "stop" }
    }
}

enum Lens {

    // MARK: - Text

    /// Reads printed text, top to bottom. Returns "" when there's none.
    static func readText(_ image: CGImage, fast: Bool = false) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = fast ? .fast : .accurate
        req.usesLanguageCorrection = true
        req.automaticallyDetectsLanguage = true
        req.minimumTextHeight = fast ? 0.04 : 0
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        let lines = (req.results ?? [])
            .filter { ($0.topCandidates(1).first?.confidence ?? 0) > 0.3 }
            .sorted { abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.02 ? $0.boundingBox.midY > $1.boundingBox.midY
                                                                           : $0.boundingBox.minX < $1.boundingBox.minX }
            .compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Colour

    /// Names the main colour in the middle of the view, e.g. "dark blue, with some white".
    static func colour(_ image: CGImage) -> String {
        let w = image.width, h = image.height
        let crop = CGRect(x: w * 3 / 10, y: h * 3 / 10, width: w * 4 / 10, height: h * 4 / 10)
        guard let mid = image.cropping(to: crop) else { return "I couldn't see the colour." }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return "I couldn't see the colour." }
        ctx.draw(mid, in: CGRect(x: 0, y: 0, width: n, height: n))

        var counts: [String: Int] = [:]
        for i in stride(from: 0, to: px.count, by: 4) {
            let name = colourName(r: Double(px[i]) / 255, g: Double(px[i + 1]) / 255, b: Double(px[i + 2]) / 255)
            counts[name, default: 0] += 1
        }
        let top = counts.sorted { $0.value > $1.value }
        guard let first = top.first else { return "I couldn't see the colour." }
        if top.count > 1, Double(top[1].value) > Double(n * n) * 0.25, base(top[1].key) != base(first.key) {
            return "It's mostly \(first.key), with some \(top[1].key)."
        }
        return "It's \(first.key)."
    }

    private static func base(_ name: String) -> String { name.components(separatedBy: " ").last ?? name }

    static func colourName(r: Double, g: Double, b: Double) -> String {
        let mx = max(r, g, b), mn = min(r, g, b), v = mx, d = mx - mn
        let s = mx == 0 ? 0 : d / mx
        if v < 0.16 { return "black" }
        if s < 0.14 { return v > 0.85 ? "white" : v > 0.55 ? "light grey" : v > 0.3 ? "grey" : "dark grey" }
        var hue: Double
        if mx == r { hue = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { hue = 60 * ((b - r) / d + 2) }
        else { hue = 60 * ((r - g) / d + 4) }
        if hue < 0 { hue += 360 }

        let name: String
        switch hue {
        case ..<14, 345...: name = v < 0.45 ? "maroon" : (s < 0.45 && v > 0.75 ? "pink" : "red")
        case ..<40: name = v < 0.6 ? "brown" : (s < 0.45 ? "beige" : "orange")
        case ..<68: name = v < 0.5 ? "olive" : (s < 0.4 ? "cream" : "yellow")
        case ..<160: name = "green"
        case ..<195: name = "teal"
        case ..<255: name = v < 0.45 ? "navy blue" : "blue"
        case ..<290: name = "purple"
        default: name = "pink"
        }
        if ["maroon", "brown", "olive", "navy blue", "beige", "cream", "pink"].contains(name) { return name }
        if v < 0.4 { return "dark " + name }
        if s < 0.45 && v > 0.8 { return "light " + name }
        return name
    }

    // MARK: - Hand signs

    /// Looks for one clear hand sign in front of the glasses.
    static func handSign(_ image: CGImage) -> HandSign? {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        guard let hand = req.results?.first, hand.confidence > 0.5,
              let pts = try? hand.recognizedPoints(.all) else { return nil }
        func p(_ j: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let q = pts[j], q.confidence > 0.3 else { return nil }
            return q.location
        }
        func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        guard let wrist = p(.wrist) else { return nil }

        // a finger is straight when its tip is clearly further from the wrist than its middle joint
        func straight(_ tip: VNHumanHandPoseObservation.JointName, _ pip: VNHumanHandPoseObservation.JointName) -> Bool? {
            guard let t = p(tip), let m = p(pip) else { return nil }
            return dist(t, wrist) > dist(m, wrist) * 1.2
        }
        guard let index = straight(.indexTip, .indexPIP), let middle = straight(.middleTip, .middlePIP),
              let ring = straight(.ringTip, .ringPIP), let little = straight(.littleTip, .littlePIP) else { return nil }
        var thumb = false
        if let tt = p(.thumbTip), let ti = p(.thumbIP), let lm = p(.littleMCP) ?? p(.ringMCP) {
            thumb = dist(tt, lm) > dist(ti, lm) * 1.15
        }

        switch (index, middle, ring, little) {
        case (true, true, true, true) where thumb: return .openPalm
        case (true, true, false, false): return .peace
        case (true, false, false, false): return .point
        case (false, false, false, false) where thumb:
            // thumbs up: the thumb tip is the highest point of the hand (Vision's y grows upwards)
            if let tt = p(.thumbTip), let im = p(.indexMCP), tt.y > im.y + 0.05 { return .thumbsUp }
            return nil
        default: return nil
        }
    }
}
