// FallGuard.swift — what happens after the glasses detect a fall.
//
// 1. "Did you fall?" on the glasses and the phone, with a 30-second countdown. Tap the glasses
//    (or "I'm OK" on the phone) to cancel.
// 2. If nobody cancels: a loud alarm, a notification, and one-tap buttons to call or text your
//    emergency contact (the text includes a map link to where you are).
//
// iPhones don't let apps place calls or send texts by themselves, so the last step needs one tap,
// from you or someone nearby. For fully automatic emergency calls, use the iPhone's Emergency SOS
// or an Apple Watch with fall detection.

import Foundation
import UIKit
@preconcurrency import AVFoundation
import UserNotifications
import CoreLocation

@MainActor
final class FallGuard: ObservableObject {
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "fallOn"); onEnabledChange?(enabled) } }
    @Published var contactName: String { didSet { UserDefaults.standard.set(contactName, forKey: "sosName") } }
    @Published var contactNumber: String { didSet { UserDefaults.standard.set(contactNumber, forKey: "sosNumber") } }
    @Published private(set) var countdown: Int?          // seconds left, nil = no alert
    @Published private(set) var escalated = false        // countdown ran out

    var onEnabledChange: ((Bool) -> Void)?
    var onSpeak: ((String) -> Void)?
    var location: (() -> CLLocation?)?

    static let seconds = 30
    private var timer: Timer?
    private var alarm: AVAudioPlayer?

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "fallOn") as? Bool ?? true
        contactName = d.string(forKey: "sosName") ?? ""
        contactNumber = d.string(forKey: "sosNumber") ?? ""
    }

    var active: Bool { countdown != nil || escalated }
    var who: String { contactName.isEmpty ? "your emergency contact" : contactName }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// The glasses reported a fall (or the Test button was pressed).
    func trigger() {
        guard enabled, !active else { return }
        countdown = Self.seconds
        escalated = false
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        onSpeak?("Did you fall? Tap the glasses if you're OK.")
        notify("Did you fall?", "If you're OK, tap the glasses or open HALO. Otherwise HALO will help you call \(who).")
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let c = countdown else { return }
        if c <= 1 { escalate(); return }
        countdown = c - 1
        if c % 5 == 0 { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    private func escalate() {
        timer?.invalidate()
        countdown = nil
        escalated = true
        startAlarm()
        onSpeak?("Fall detected. Call for help from the phone.")
        notify("Fall detected", "Tap to open HALO and call \(who).")
    }

    /// "I'm OK" (tap on the glasses, or the button on the phone).
    func cancel() {
        timer?.invalidate()
        countdown = nil
        escalated = false
        alarm?.stop(); alarm = nil
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    // MARK: - Call / text

    private var digits: String { contactNumber.filter { "+0123456789".contains($0) } }
    var callURL: URL? { digits.isEmpty ? nil : URL(string: "tel://\(digits)") }
    var textURL: URL? {
        guard !digits.isEmpty else { return nil }
        var body = "HALO: I may have fallen and need help."
        if let c = location?()?.coordinate {
            body += String(format: " I'm here: https://maps.apple.com/?ll=%.5f,%.5f", c.latitude, c.longitude)
        }
        let enc = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? body
        return URL(string: "sms:\(digits)&body=\(enc)")
    }

    // MARK: - Alarm and notification

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default; c.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// A loud repeating beep, generated in code (no sound file needed). Plays even with the silent switch on.
    private func startAlarm() {
        let rate = 22_050.0
        var pcm = [Int16]()
        for i in 0..<Int(rate * 0.6) {
            let t = Double(i) / rate
            let on = t < 0.4
            let v = on ? sin(2 * .pi * (t < 0.2 ? 880 : 1175) * t) : 0
            pcm.append(Int16(v * 30_000))
        }
        var data = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + pcm.count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(pcm.count * 2))
        pcm.forEach { put($0) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        alarm = try? AVAudioPlayer(data: data)
        alarm?.numberOfLoops = -1
        alarm?.volume = 1
        alarm?.play()
    }
}
