// GlassesLink.swift — Bluetooth connection to the HALO glasses (Stage 1 / 1b firmware).
// The protocol matches firmware/halo_stage1b and link.html.

import Foundation
import UIKit
@preconcurrency import CoreBluetooth

@MainActor
final class GlassesLink: NSObject, ObservableObject {
    enum State: String { case bluetoothOff = "Bluetooth off", offline = "Offline", searching = "Searching", linking = "Linking", live = "Live" }

    @Published private(set) var state: State = .offline
    @Published private(set) var fps: Double = 0
    @Published private(set) var frameKB: Double = 0
    @Published private(set) var hasVoice = false
    @Published private(set) var hudOn = true       // right arm button: off = plain glasses
    @Published private(set) var shadeOn = false    // left arm button: sun shade
    @Published private(set) var asleep = false     // auto sleep: the glasses were taken off and put down

    // Events for the app
    var onFrame: ((UIImage) -> Void)?
    var onTap: (() -> Void)?
    var onHold: (() -> Void)?                 // Stage 1 firmware: hold = repeat
    var onTalkStart: (() -> Void)?            // Stage 1b firmware: hold-to-talk
    var onTalkEnd: (([Float]) -> Void)?       // voice as 16 kHz samples
    var onHudChange: ((Bool) -> Void)?
    var onNotification: ((_ app: String, _ title: String, _ message: String) -> Void)?   // iPhone notification shown on the glasses
    /// Show iPhone notifications on the glasses (sent to the firmware when linked).
    var notificationsOn = true { didSet { sendNotificationSetting() } }
    var onFall: (() -> Void)?                 // the glasses' motion sensor detected a fall
    var onFallCancel: (() -> Void)?           // the wearer tapped "I'm OK" on the glasses
    var fallDetectionOn = true { didSet { sendNotificationSetting() } }
    var autoSleepOn = true { didSet { sendNotificationSetting() } }
    var onSleepChange: ((Bool) -> Void)?
    /// Ask for one sharp 800x600 frame (for reading text) with the next request.
    var sharpNext = false

    // Must match the firmware. Computed and nonisolated so the Bluetooth callbacks can read them.
    nonisolated static var svc:   CBUUID { CBUUID(string: "7a1f0001-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var frame: CBUUID { CBUUID(string: "7a1f0002-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var ctrl:  CBUUID { CBUUID(string: "7a1f0003-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var text:  CBUUID { CBUUID(string: "7a1f0004-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var event: CBUUID { CBUUID(string: "7a1f0005-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var audio: CBUUID { CBUUID(string: "7a1f0006-3c2b-4d8e-9a10-48414c4f0000") }
    nonisolated static var say:   CBUUID { CBUUID(string: "7a1f0007-3c2b-4d8e-9a10-48414c4f0000") }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var chars: [String: CBCharacteristic] = [:]
    private var wantLink = false
    private var expect = 0
    private var frameBuf = Data()
    private var voiceBuf = Data()
    private var frameTimes: [Date] = []
    private var retryTimer: Timer?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)   // callbacks arrive on the main queue
    }

    // MARK: - Commands

    func connect() {
        wantLink = true
        if central.state == .poweredOn { startScan() }
    }

    func disconnect() {
        wantLink = false
        central.stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        state = .offline
    }

    /// sharp = one 800x600 frame for reading text ('H'). Older firmware ignores it and the next frame is normal.
    func requestFrame(sharp: Bool = false) {
        guard hudOn, !asleep, let p = peripheral, let c = chars[Self.ctrl.uuidString] else { return }
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: sharp ? 8 : 3, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.requestFrame() }          // retry if a frame got lost
        }
        p.writeValue(Data([sharp ? 72 : 70]), for: c, type: .withResponse)    // 'H' or 'F'
    }

    /// Show text on the glasses display.
    func show(_ text: String) { write(text, to: Self.text) }

    /// Speak text through the glasses speaker (Stage 1b).
    func say(_ text: String) { write(text, to: Self.say) }

    private func write(_ text: String, to uuid: CBUUID) {
        guard let p = peripheral, let c = chars[uuid.uuidString] else { return }
        p.writeValue(Data(Self.ascii(text).utf8.prefix(180)), for: c, type: .withResponse)
    }

    /// The glasses font only has plain ASCII characters.
    static func ascii(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2014}", with: "-").replacingOccurrences(of: "\u{2013}", with: "-")
        return String(folded.unicodeScalars.filter { $0.isASCII }.map(Character.init))
    }

    private func startScan() {
        state = .searching
        central.scanForPeripherals(withServices: [Self.svc])
    }

    // MARK: - Incoming data

    fileprivate func handle(_ data: Data, from uuid: String) {
        switch uuid {
        case Self.frame.uuidString: handleFrameChunk(data)
        case Self.event.uuidString:
            if data.count > 1, data.first == 78 { handleNotification(data.dropFirst()) } else { handleEvent(data.first ?? 0) }
        case Self.audio.uuidString: handleAudio(data)
        default: break
        }
    }

    private func handleFrameChunk(_ v: Data) {
        let bytes = [UInt8](v)
        if expect == 0 {
            if bytes.count == 5 && bytes[0] == 83 {   // 'S' + 4-byte length
                expect = Int(bytes[1]) | Int(bytes[2]) << 8 | Int(bytes[3]) << 16 | Int(bytes[4]) << 24
                frameBuf = Data(capacity: expect)
            }
            return
        }
        frameBuf.append(v.prefix(expect - frameBuf.count))
        guard frameBuf.count >= expect else { return }
        let jpeg = frameBuf
        expect = 0; frameBuf = Data()
        retryTimer?.invalidate()
        // Ask for the next frame right away: the glasses compress and send it while this one is analysed.
        // Only one request is ever in flight, so frames can't pile up.
        requestFrame(sharp: sharpNext); sharpNext = false
        frameKB = Double(jpeg.count) / 1024
        let now = Date()
        frameTimes = frameTimes.filter { now.timeIntervalSince($0) < 3 } + [now]
        fps = Double(frameTimes.count) / 3
        if let img = UIImage(data: jpeg) { onFrame?(img) }
        // the JPEG is not kept anywhere: it is dropped once analysed
    }

    private func handleEvent(_ c: UInt8) {
        switch c {
        case 84: onTap?()                              // 'T'
        case 72: onHold?()                             // 'H'
        case 68: voiceBuf = Data(); onTalkStart?()     // 'D'
        case 85: onTalkEnd?(Self.decodeVoice(voiceBuf)); voiceBuf = Data()   // 'U'
        case 90, 87:                                   // 'Z' HUD off (plain glasses), 'W' HUD on
            let on = c == 87
            guard on != hudOn else { return }
            hudOn = on
            if on { requestFrame() } else { retryTimer?.invalidate(); fps = 0; expect = 0; frameBuf = Data() }
            onHudChange?(on)
        case 75: shadeOn = true                        // 'K'
        case 107: shadeOn = false                      // 'k'
        case 83, 82:                                   // 'S' asleep (taken off), 'R' awake
            let sleeping = c == 83
            guard sleeping != asleep else { return }
            asleep = sleeping
            if sleeping { retryTimer?.invalidate(); fps = 0; expect = 0; frameBuf = Data() } else { requestFrame() }
            onSleepChange?(sleeping)
        case 88: onFall?()                             // 'X' fall detected
        case 120: onFallCancel?()                      // 'x' wearer is OK
        default: break
        }
    }

    /// 'N' + app 0x1F title 0x1F message: the glasses are showing an iPhone notification.
    private func handleNotification(_ d: Data) {
        let parts = String(decoding: d, as: UTF8.self).components(separatedBy: "\u{1F}")
        onNotification?(parts[0], parts.count > 1 ? parts[1] : "", parts.count > 2 ? parts[2] : "")
    }

    private func sendNotificationSetting() {
        guard let p = peripheral, let c = chars[Self.ctrl.uuidString] else { return }
        p.writeValue(Data([notificationsOn ? 78 : 110]), for: c, type: .withResponse)   // 'N' / 'n'
        p.writeValue(Data([fallDetectionOn ? 76 : 108]), for: c, type: .withResponse)   // 'L' / 'l'
        p.writeValue(Data([autoSleepOn ? 65 : 97]), for: c, type: .withResponse)        // 'A' / 'a'
    }

    private func handleAudio(_ v: Data) {
        if v.count == 1 && v.first == 65 { voiceBuf = Data(); return }   // 'A' start
        if v.count == 1 && v.first == 69 { return }                       // 'E' end (handled on 'U')
        voiceBuf.append(v)
    }

    /// G.711 mu-law, 8 kHz -> Float 16 kHz
    private static let muTable: [Float] = (0..<256).map { i in
        let u = ~UInt8(i)
        let sign = u & 0x80, exp = Int((u >> 4) & 7), man = Int(u & 15)
        let mag = (((man << 3) + 0x84) << exp) - 0x84
        return Float(sign != 0 ? -mag : mag) / 32768
    }
    static func decodeVoice(_ d: Data) -> [Float] {
        let s8 = d.map { muTable[Int($0)] }
        guard !s8.isEmpty else { return [] }
        var out = [Float](repeating: 0, count: s8.count * 2)
        for i in 0..<s8.count {
            out[2 * i] = s8[i]
            out[2 * i + 1] = i + 1 < s8.count ? (s8[i] + s8[i + 1]) / 2 : s8[i]
        }
        return out
    }

    fileprivate func linked(_ p: CBPeripheral, characteristics: [CBCharacteristic]) {
        for c in characteristics { chars[c.uuid.uuidString] = c }
        for id in [Self.frame, Self.event, Self.audio] {
            if let c = chars[id.uuidString] { p.setNotifyValue(true, for: c) }
        }
        hasVoice = chars[Self.audio.uuidString] != nil
        state = .live
        hudOn = true; shadeOn = false; asleep = false
        if let c = chars[Self.ctrl.uuidString] { p.writeValue(Data([81]), for: c, type: .withResponse) }   // 'Q': ask for button state
        sendNotificationSetting()
        show("HALO\nconnected")
        requestFrame()
    }

    fileprivate func lost() {
        chars = [:]; expect = 0; frameBuf = Data(); retryTimer?.invalidate(); fps = 0
        state = .offline
        if wantLink, let p = peripheral { state = .linking; central.connect(p) }   // reconnect automatically
    }
}

// MARK: - CoreBluetooth delegates (called on the main queue)

extension GlassesLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let on = central.state == .poweredOn
        MainActor.assumeIsolated {
            if on { if wantLink { startScan() } else if state == .bluetoothOff { state = .offline } }
            else { state = .bluetoothOff }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            central.stopScan()
            self.peripheral = peripheral
            peripheral.delegate = self
            state = .linking
            central.connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([GlassesLink.svc])
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost() }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = peripheral.services?.first(where: { $0.uuid == GlassesLink.svc }) else { return }
        peripheral.discoverCharacteristics(nil, for: svc)
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let found = service.characteristics ?? []
        MainActor.assumeIsolated { linked(peripheral, characteristics: found) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        let id = characteristic.uuid.uuidString
        MainActor.assumeIsolated { handle(value, from: id) }
    }
}
