// Traffic.swift — warns when a car, bike, motorbike, bus or truck is coming towards you.
//
// How it works: a vehicle that is heading for you gets bigger in the camera view, fast.
// HALO compares each vehicle's box with the same vehicle about a second earlier. If its size
// grows faster than walking towards a parked car would explain, HALO warns you.
//
// Limits (shown in the app): it only sees what's in front of you, at the camera's slow frame
// rate, and it can't always tell a parked car you're walking right up to from a moving one.
// It is an extra pair of eyes, not a safety device.

import Foundation
import CoreGraphics

struct TrafficWatch {
    static let vehicles: Set<String> = ["car", "bicycle", "motorcycle", "bus", "truck"]

    private var history: [(time: Date, boxes: [(label: String, box: CGRect)])] = []
    private var lastWarning: [String: Date] = [:]

    /// Returns a short warning ("Car coming ahead") or nil.
    mutating func check(_ detections: [Detection], now: Date = Date()) -> String? {
        let boxes = detections.compactMap { d -> (label: String, box: CGRect)? in
            guard Self.vehicles.contains(d.label), let b = d.box else { return nil }
            return (d.label, b)
        }
        history.append((now, boxes))
        history.removeAll { now.timeIntervalSince($0.time) > 2.5 }

        // compare with the oldest frame that is at least 0.6 s old
        guard let old = history.first(where: { now.timeIntervalSince($0.time) >= 0.6 }) else { return nil }
        let dt = now.timeIntervalSince(old.time)

        for (label, box) in boxes {
            let area = box.width * box.height
            // big enough to be within ~15 m, and roughly in front of you
            guard area > 0.008, box.midX > 0.12, box.midX < 0.88 else { continue }
            guard let earlier = old.boxes.filter({ $0.label == label }).max(by: { overlap($0.box, box) < overlap($1.box, box) }),
                  overlap(earlier.box, box) > 0.15 else { continue }
            let growth = area / max(earlier.box.width * earlier.box.height, 0.0005)
            let perSecond = pow(Double(growth), 1 / dt)
            guard perSecond > 1.8 else { continue }
            if let t = lastWarning[label], now.timeIntervalSince(t) < 6 { continue }
            lastWarning[label] = now
            let side = box.midX < 0.38 ? "on the left" : box.midX > 0.62 ? "on the right" : "ahead"
            let name = ["bicycle": "Bike", "motorcycle": "Motorbike"][label] ?? label.capitalized
            return "\(name) coming \(side)"
        }
        return nil
    }

    mutating func reset() { history = []; lastWarning = [:] }

    /// Intersection over union of two boxes.
    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let inter = i.width * i.height
        return inter / (a.width * a.height + b.width * b.height - inter)
    }
}
