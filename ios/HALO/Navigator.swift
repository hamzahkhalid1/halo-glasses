// Navigator.swift — turn-by-turn directions on the glasses, using Apple Maps (free, no API key).
// Your location is only used on this iPhone to follow the route.

import Foundation
import MapKit
import CoreLocation

@MainActor
final class Navigator: NSObject, ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case walking = "Walk", driving = "Drive"
        var id: String { rawValue }
        var transport: MKDirectionsTransportType { self == .walking ? .walking : .automobile }
    }

    @Published private(set) var active = false
    @Published private(set) var route: MKRoute?
    @Published private(set) var destination = ""
    @Published private(set) var arrow = "^"            // for the glasses: ^  <-  ->  U  O  *
    @Published private(set) var instruction = ""        // "Turn right onto High St"
    @Published private(set) var distance = ""           // to the next turn, "80 m"
    @Published private(set) var remaining = ""          // "1.2 km · 14 min"
    @Published private(set) var status = ""
    @Published var mode: Mode = .walking

    /// glasses text, and a sentence to speak (or nil)
    var onUpdate: ((_ glasses: String, _ speak: String?, _ important: Bool) -> Void)?

    private let lm = CLLocationManager()
    private var target: MKMapItem?
    private var step = 0                 // the route step we're travelling along
    private var saidSoon = false, saidNow = false
    private var offRoute = 0
    private var rerouting = false

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.activityType = .fitness
        // keeps directions going with the screen locked, if the Location background mode is on (see README)
        if let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String], modes.contains("location") {
            lm.allowsBackgroundLocationUpdates = true
            lm.showsBackgroundLocationIndicator = true
        }
    }

    // MARK: - Search and start

    func requestPermission() { lm.requestWhenInUseAuthorization() }

    /// Last known position (used for the fall alert's map link).
    var lastLocation: CLLocation? { lm.location }

    func search(_ text: String) async -> [MKMapItem] {
        requestPermission()
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        if let here = lm.location {
            r.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        return (try? await MKLocalSearch(request: r).start().mapItems) ?? []
    }

    func distanceTo(_ item: MKMapItem) -> String? {
        guard let here = lm.location, let there = item.placemark.location else { return nil }
        return Self.format(here.distance(from: there))
    }

    /// Returns a short sentence for the wearer.
    @discardableResult
    func start(to item: MKMapItem) async -> String {
        requestPermission()
        target = item
        destination = item.name ?? "destination"
        status = "Finding a route..."
        let req = MKDirections.Request()
        req.source = .forCurrentLocation()
        req.destination = item
        req.transportType = mode.transport
        do {
            let resp = try await MKDirections(request: req).calculate()
            guard let r = resp.routes.first else { status = "No route found."; return "I couldn't find a route." }
            route = r
            step = 0; saidSoon = false; saidNow = false; offRoute = 0
            active = true
            status = ""
            lm.startUpdatingLocation()
            refresh(lm.location)
            let mins = Int((r.expectedTravelTime / 60).rounded())
            return "Directions to \(destination): \(Self.format(r.distance)), about \(mins) min."
        } catch {
            status = "Couldn't get directions. Check the internet connection."
            return "I couldn't get directions right now."
        }
    }

    func stop() {
        active = false; route = nil; target = nil
        lm.stopUpdatingLocation()
        instruction = ""; distance = ""; remaining = ""; arrow = "^"
    }

    // MARK: - Following the route

    private func end(of s: MKRoute.Step) -> CLLocation {
        let n = s.polyline.pointCount
        let c = n > 0 ? s.polyline.points()[n - 1].coordinate : s.polyline.coordinate
        return CLLocation(latitude: c.latitude, longitude: c.longitude)
    }

    fileprivate func refresh(_ loc: CLLocation?) {
        guard active, let route, let loc else { return }
        let steps = route.steps
        let arriveRadius: Double = mode == .walking ? 15 : 35

        // move on once we reach the end of the current step
        while step < steps.count - 1, loc.distance(from: end(of: steps[step])) < arriveRadius {
            step += 1; saidSoon = false; saidNow = false
        }
        let toTurn = loc.distance(from: end(of: steps[step]))
        if step == steps.count - 1 && toTurn < arriveRadius {
            onUpdate?("*  Arrived\n\(Self.short(destination))", "You have arrived at \(destination).", true)
            stop()
            return
        }

        // the next manoeuvre is the start of the following step
        let next = step + 1 < steps.count ? steps[step + 1].instructions : "Arrive at \(destination)"
        let text = next.isEmpty ? "Continue" : next
        instruction = text
        arrow = Self.arrow(for: text)
        distance = Self.format(toTurn)
        var rest = toTurn
        if step + 1 < steps.count { rest += steps[(step + 1)...].reduce(0) { $0 + $1.distance } }
        let speed = route.distance > 0 ? route.expectedTravelTime / route.distance : 1
        remaining = "\(Self.format(rest)) · \(max(1, Int((rest * speed / 60).rounded()))) min"

        // spoken prompts: once when the turn is coming up, once when it's here
        let soon: Double = mode == .walking ? 60 : 300, now: Double = mode == .walking ? 20 : 60
        var speak: String? = nil, important = false
        if toTurn < now && !saidNow { saidNow = true; saidSoon = true; speak = text; important = true }
        else if toTurn < soon && !saidSoon { saidSoon = true; speak = "In \(distance), \(text.prefix(1).lowercased() + text.dropFirst())" }
        onUpdate?("\(arrow) \(distance)\n\(Self.short(text))", speak, important)

        checkOffRoute(loc)
    }

    private func checkOffRoute(_ loc: CLLocation) {
        guard let route, !rerouting, let target else { return }
        let pts = route.polyline.points()
        var best = Double.greatestFiniteMagnitude
        for i in 0..<route.polyline.pointCount where i % 2 == 0 || i == route.polyline.pointCount - 1 {
            let c = pts[i].coordinate
            best = min(best, loc.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)))
        }
        offRoute = best > (mode == .walking ? 50 : 120) ? offRoute + 1 : 0
        if offRoute >= 3 {
            rerouting = true
            onUpdate?("Rerouting...", "Rerouting.", true)
            Task { await start(to: target); rerouting = false }
        }
    }

    // MARK: - Formatting for a tiny ASCII display

    static func format(_ meters: Double) -> String {
        let metric = Locale.current.measurementSystem == .metric     // US and UK roads use miles
        if metric {
            if meters < 1000 { return "\(Int((meters / 10).rounded()) * 10) m" }
            return String(format: "%.1f km", meters / 1000)
        }
        let feet = meters * 3.28084
        if feet < 1000 { return "\(Int((feet / 50).rounded()) * 50) ft" }
        return String(format: "%.1f mi", meters / 1609.34)
    }

    static func arrow(for s: String) -> String {
        let t = s.lowercased()
        if t.contains("u-turn") || t.contains("make a u") { return "U" }
        if t.contains("roundabout") { return "O" }
        if t.contains("arrive") || t.contains("destination") { return "*" }
        if t.contains("left") { return "<-" }
        if t.contains("right") { return "->" }
        return "^"
    }

    /// "Turn right onto High Street" -> "Right: High Street"
    static func short(_ s: String) -> String {
        var t = s
        for (a, b) in [("Turn right onto ", "Right: "), ("Turn left onto ", "Left: "), ("Turn right on ", "Right: "),
                       ("Turn left on ", "Left: "), ("Turn right", "Right"), ("Turn left", "Left"),
                       ("Slight right onto ", "Bear R: "), ("Slight left onto ", "Bear L: "), ("Continue onto ", "On: "),
                       ("Keep right", "Keep R"), ("Keep left", "Keep L"), ("Street", "St"), ("Road", "Rd"), ("Avenue", "Ave")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return String(t.prefix(40))
    }
}

extension Navigator: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 80 else { return }
        Task { @MainActor in self.refresh(loc) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
