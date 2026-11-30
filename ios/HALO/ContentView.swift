// ContentView.swift — the HALO app interface.

import SwiftUI
import Translation
import MapKit

// MARK: - Theme

extension Color {
    static let hud   = Color(red: 0.37, green: 0.90, blue: 1.00)
    static let hud2  = Color(red: 0.65, green: 0.96, blue: 1.00)
    static let bg    = Color(red: 0.02, green: 0.03, blue: 0.045)
    static let panel = Color(red: 0.055, green: 0.086, blue: 0.11)
    static let mute  = Color(red: 0.50, green: 0.60, blue: 0.64)
    static let warn  = Color(red: 1.00, green: 0.54, blue: 0.42)
    static let ok    = Color(red: 0.43, green: 1.00, blue: 0.70)
}

extension Font {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hud.opacity(0.15)))
            .overlay(alignment: .topLeading) { Corner().stroke(Color.hud.opacity(0.6), lineWidth: 1.5).frame(width: 14, height: 14) }
            .overlay(alignment: .bottomTrailing) { Corner().stroke(Color.hud.opacity(0.6), lineWidth: 1.5).frame(width: 14, height: 14).rotationEffect(.degrees(180)) }
    }
}
struct Corner: Shape {
    func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: 0, y: r.maxY)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: r.maxX, y: 0)) } }
}
extension View { func panel() -> some View { modifier(Panel()) } }

struct Label2: View {
    let text: String; var trailing: String = ""
    var body: some View {
        HStack {
            Text(text.uppercased()).font(.mono(10.5)).tracking(2).foregroundStyle(Color.mute)
            Spacer()
            Text(trailing.uppercased()).font(.mono(10.5)).tracking(1.5).foregroundStyle(Color.hud)
        }
    }
}

struct Background: View {
    var body: some View {
        ZStack {
            Color.bg
            RadialGradient(colors: [Color.hud.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 500)
            Canvas { ctx, size in
                var p = Path()
                stride(from: 0, through: size.width, by: 28).forEach { x in p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
                stride(from: 0, through: size.height, by: 28).forEach { y in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
                ctx.stroke(p, with: .color(Color.hud.opacity(0.035)), lineWidth: 1)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Root

struct ContentView: View {
    @StateObject private var model = HaloModel()

    var body: some View {
        TabView {
            LiveView(model: model, link: model.link)
                .tabItem { Label("Live", systemImage: "eye") }
            AskView(model: model, voice: model.voice, brain: model.brain)
                .tabItem { Label("Ask", systemImage: "mic") }
            GoView(model: model, nav: model.nav)
                .tabItem { Label("Go", systemImage: "location.north.line") }
            WatchView(model: model)
                .tabItem { Label("Watch", systemImage: "bell") }
            SettingsView(model: model, brain: model.brain)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(.hud)
        .preferredColorScheme(.dark)
        .overlay(alignment: .top) { AlertBanner(model: model) }
        .overlay { FallOverlay(fall: model.fall) }
    }
}

struct AlertBanner: View {
    @ObservedObject var model: HaloModel
    var body: some View {
        if let a = model.alert {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warn)
                Text(a).bold().foregroundStyle(Color.warn)
            }
            .font(.subheadline)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color(red: 0.08, green: 0.04, blue: 0.03).opacity(0.95), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.warn))
            .shadow(color: Color.warn.opacity(0.35), radius: 16)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: a) {
                try? await Task.sleep(for: .seconds(3))
                withAnimation { model.alert = nil }
            }
        }
    }
}

struct Header: View {
    @ObservedObject var link: GlassesLink
    var body: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Text("HAL").foregroundStyle(.white))\(Text("O").foregroundStyle(Color.hud))")
                    .font(.system(size: 20, weight: .light)).tracking(8)
                Text("LINK").font(.mono(10)).tracking(3).foregroundStyle(Color.mute)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(dotColor).frame(width: 8, height: 8).shadow(color: dotColor, radius: 5)
                Text(link.state.rawValue.uppercased()).font(.mono(11)).tracking(1.5)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.panel, in: Capsule())
            .overlay(Capsule().stroke(Color.hud.opacity(0.15)))
        }
    }
    var dotColor: Color {
        switch link.state { case .live: .ok; case .linking, .searching: .hud; case .bluetoothOff: .warn; case .offline: .mute }
    }
}

// MARK: - Live

struct LiveView: View {
    @ObservedObject var model: HaloModel
    @ObservedObject var link: GlassesLink
    @State private var note = ""

    var body: some View {
        ZStack {
            Background()
            ScrollView {
                VStack(spacing: 12) {
                    Header(link: link)
                    corePanel
                    visionPanel
                    displayPanel
                    VStack(alignment: .leading, spacing: 10) {
                        Label2(text: "Send to display")
                        HStack {
                            TextField("Show a note on the glasses...", text: $note)
                                .textFieldStyle(.plain).padding(10)
                                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                                .onSubmit { model.sendNote(note); note = "" }
                            HudButton(title: "Send") { model.sendNote(note); note = "" }
                        }
                    }.panel()
                    PrompterPanel(prompter: model.prompter)
                }
                .padding(14)
            }
        }
    }

    var corePanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                LinkRing(state: link.state)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.footnote).foregroundStyle(Color.mute)
                    if link.state == .live || link.state == .linking || link.state == .searching {
                        HudButton(title: "Disconnect", ghost: true) { link.disconnect() }
                    } else {
                        HudButton(title: "Connect glasses") { link.connect() }.disabled(link.state == .bluetoothOff)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Stat(value: String(format: "%.1f", link.fps), label: "fps")
                Stat(value: link.frameKB > 0 ? String(format: "%.1f", link.frameKB) : "–", label: "kb")
                Stat(value: "\(model.detections.count)", label: "objects")
                Stat(value: link.state == .live ? (link.asleep ? "zz" : link.hudOn ? "on" : "off") : "–", label: "hud")
                Stat(value: link.state == .live ? (link.shadeOn ? "on" : "off") : "–", label: "shade")
            }
        }.panel()
    }
    var title: String {
        switch link.state { case .live: link.asleep ? "Glasses asleep" : link.hudOn ? "Glasses linked" : "Plain glasses mode"; case .linking: "Linking..."; case .searching: "Searching for HALO..."; case .bluetoothOff: "Bluetooth is off"; case .offline: "Glasses offline" }
    }
    var subtitle: String {
        switch link.state {
        case .live where link.asleep: "Taken off, so the display and camera are off to save battery. Put them on to wake them."
        case .live where !link.hudOn: "HUD, camera and AI are off. Press the right arm button to turn them back on."
        case .live: link.hasVoice ? "Camera, display, touch, voice, speaker" : "Camera, display, touch"
        case .bluetoothOff: "Turn on Bluetooth in Control Center."
        case .searching: "Make sure the glasses are on and nearby."
        default: "Tap connect. HALO reconnects by itself if the link drops."
        }
    }

    var visionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Vision feed", trailing: link.state == .live ? (link.asleep ? "asleep" : link.hudOn ? String(format: "%.1f fps", link.fps) : "off") : "")
            VisionFeed(frame: model.frame, detections: model.detections, watch: model.watch, live: link.state == .live && link.hudOn && !link.asleep)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if model.detections.isEmpty {
                        Chip(text: link.state == .live ? "scanning..." : "no feed", muted: true)
                    }
                    ForEach(model.detections) { d in
                        Chip(text: "\(d.shown) \(Int(d.confidence * 100))%", warn: model.watch.contains { d.label.contains($0) })
                    }
                }
            }
        }.panel()
    }

    var displayPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Glasses display", trailing: "mirror")
            Text(model.display)
                .font(.mono(13, .regular))
                .foregroundStyle(Color(red: 0.62, green: 0.91, blue: 1))
                .shadow(color: Color.hud.opacity(0.7), radius: 6)
                .lineLimit(6)
                .frame(width: 256, height: 128, alignment: .topLeading)
                .padding(10)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(RadialGradient(colors: [Color.hud.opacity(0.10), .black.opacity(0.6)], center: .top, startRadius: 0, endRadius: 260),
                            in: RoundedRectangle(cornerRadius: 40))
                .overlay(RoundedRectangle(cornerRadius: 40).stroke(Color.hud.opacity(0.3)))
            Text("Touch pad: tap = \"What am I looking at?\" · hold and talk = ask anything").font(.caption).foregroundStyle(Color.mute)
            if model.handSigns {
                Text("Hand signs: 👍 read · ✌️ translate · 👉 what's that? · ✋ stop").font(.caption).foregroundStyle(Color.mute)
            }
        }.panel()
    }
}

struct LinkRing: View {
    let state: GlassesLink.State
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.hud.opacity(0.12), lineWidth: 2)
            Group {
                Circle().trim(from: 0, to: 0.22).stroke(Color.hud, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                Circle().inset(by: 8).stroke(Color.hud.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 8]))
            }
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(.linear(duration: state == .live ? 8 : 1.2).repeatForever(autoreverses: false), value: spin)
            Image(systemName: "eyeglasses").font(.system(size: 26)).foregroundStyle(Color.hud2)
        }
        .frame(width: 88, height: 88)
        .opacity(state == .offline || state == .bluetoothOff ? 0.6 : 1)
        .onAppear { spin = true }
    }
}

struct VisionFeed: View {
    let frame: UIImage?
    let detections: [Detection]
    let watch: Set<String>
    let live: Bool
    @State private var scan: CGFloat = -0.4
    @State private var showScan = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if let frame {
                    Image(uiImage: frame).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    Text("No feed yet.\nConnect the glasses to see what they see.")
                        .font(.footnote).foregroundStyle(Color.mute).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(detections.filter { $0.box != nil }) { d in
                    let r = d.box!
                    let color: Color = watch.contains { d.label.contains($0) } ? .warn : .hud2
                    Brackets().stroke(color, lineWidth: 2).shadow(color: color, radius: 4)
                        .frame(width: r.width * geo.size.width, height: r.height * geo.size.height)
                        .overlay(alignment: .topLeading) {
                            Text("\(d.shown.uppercased()) \(Int(d.confidence * 100))").font(.mono(10)).foregroundStyle(color)
                                .padding(.horizontal, 4).background(Color.black.opacity(0.7)).offset(y: -16)
                        }
                        .offset(x: r.minX * geo.size.width, y: r.minY * geo.size.height)
                }
                if showScan {
                    LinearGradient(colors: [.clear, Color.hud.opacity(0.1), Color.hud.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                        .frame(height: geo.size.height * 0.4)
                        .offset(y: scan * geo.size.height)
                }
                Text(live ? "● LIVE" : "STANDBY").font(.mono(10)).foregroundStyle(Color.hud2).padding(10)
            }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hud.opacity(0.2)))
        .onChange(of: live) { _, isLive in
            guard isLive else { return }      // one boot scan when the feed starts
            scan = -0.4; showScan = true
            withAnimation(.easeInOut(duration: 1.4)) { scan = 1.0 } completion: { showScan = false }
        }
    }
}

struct Brackets: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(16, r.width / 3, r.height / 3)
        var p = Path()
        for (x, y, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
            p.move(to: CGPoint(x: x, y: y + k * sy)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + k * sx, y: y))
        }
        return p
    }
}

struct Stat: View {
    let value: String; let label: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.mono(15)).foregroundStyle(Color.hud2).monospacedDigit()
            Text(label.uppercased()).font(.mono(9)).tracking(1.5).foregroundStyle(Color.mute)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(0.12)))
    }
}

struct Chip: View {
    let text: String; var warn = false; var muted = false
    var body: some View {
        Text(text).font(.mono(12)).padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(warn ? Color.warn : muted ? Color.mute : Color.hud2)
            .background((warn ? Color.warn : Color.hud).opacity(muted ? 0 : 0.08), in: Capsule())
            .overlay(Capsule().stroke(warn ? Color.warn : Color.hud.opacity(muted ? 0.15 : 0.35)))
    }
}

struct HudButton: View {
    let title: String; var ghost = false; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundStyle(ghost ? Color.white : Color.hud2)
                .background(ghost ? AnyShapeStyle(Color.clear) : AnyShapeStyle(LinearGradient(colors: [Color.hud.opacity(0.18), Color.hud.opacity(0.06)], startPoint: .top, endPoint: .bottom)),
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(ghost ? 0.15 : 0.35)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Ask

struct AskView: View {
    @ObservedObject var model: HaloModel
    @ObservedObject var voice: Voice
    @ObservedObject var brain: Brain
    @State private var question = ""
    @State private var pressing = false
    private let quick = ["What am I looking at?", "Is this safe for me?", "Remind me in 10 minutes to stretch", "Note: buy batteries", "Read this", "Translate this", "What colour is this?", "Calories in this?",
                         "What plant is this?", "What landmark is this?", "What dog breed is that?",
                         "What did I see earlier?", "What time is it?", "How many people are here?", "Repeat"]

    var body: some View {
        ZStack {
            Background()
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 14) {
                        orb
                        Text(stateText).font(.mono(11.5)).foregroundStyle(Color.mute).frame(minHeight: 18)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quick, id: \.self) { q in
                                    Button(q) { model.ask(q) }
                                        .font(.footnote).padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(Color.white.opacity(0.04), in: Capsule())
                                        .overlay(Capsule().stroke(Color.hud.opacity(0.15)))
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        HStack {
                            TextField("Type a question...", text: $question)
                                .textFieldStyle(.plain).padding(10)
                                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                                .onSubmit(send)
                            HudButton(title: "Ask", action: send)
                        }
                    }.panel()

                    MeetingNotesPanel(notes: model.notes, model: model)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Label2(text: "Conversation"); Button("Clear") { model.clearConversation() }.font(.mono(11)) }
                        if model.messages.isEmpty {
                            Text("No questions yet").font(.mono(11)).foregroundStyle(Color.mute).frame(maxWidth: .infinity)
                        }
                        ForEach(model.messages.reversed()) { m in Bubble(message: m) }
                    }.panel()
                }
                .padding(14)
            }
        }
    }

    var stateText: String {
        if model.listening { return "Listening... release to send" }
        if model.thinking { return "Thinking on-device..." }
        if !voice.authorized { return "Allow microphone and speech to talk" }
        return brain.aiReady ? "Apple Intelligence ready · on-device" : "Built-in answers"
    }

    var orb: some View {
        ZStack {
            if pressing {
                Circle().stroke(Color.hud, lineWidth: 1).frame(width: 160, height: 160)
                    .scaleEffect(pressing ? 1.15 : 0.9).opacity(pressing ? 0 : 0.9)
                    .animation(.easeOut(duration: 1.2).repeatForever(autoreverses: false), value: pressing)
            }
            Circle()
                .fill(RadialGradient(colors: [Color.hud.opacity(0.30), Color.hud.opacity(0.05), .clear], center: .init(x: 0.5, y: 0.4), startRadius: 0, endRadius: 80))
                .overlay(Circle().stroke(Color.hud.opacity(0.35)))
                .shadow(color: Color.hud.opacity(pressing ? 0.5 : 0.2), radius: pressing ? 36 : 20)
                .frame(width: 132, height: 132)
                .scaleEffect(pressing ? 1.06 : 1)
            Text(pressing ? "LISTENING" : "HOLD\nTO TALK").font(.mono(12, .semibold)).tracking(2).multilineTextAlignment(.center).foregroundStyle(Color.hud2)
        }
        .frame(height: 170)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressing { withAnimation { pressing = true }; model.startTalking() } }
            .onEnded { _ in withAnimation { pressing = false }; model.stopTalking() })
        .accessibilityLabel("Hold to talk")
    }

    func send() { model.ask(question); question = "" }
}

struct Bubble: View {
    let message: Message
    var body: some View {
        HStack {
            if message.who == .you { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(message.text).font(.subheadline)
                Text(message.time.formatted(date: .omitted, time: .shortened)).font(.mono(9.5)).foregroundStyle(Color.mute)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(message.who == .you ? Color(red: 0.89, green: 0.77, blue: 0.55).opacity(0.12) : Color.hud.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(message.who == .you ? Color(red: 0.89, green: 0.77, blue: 0.55).opacity(0.25) : Color.hud.opacity(0.3)))
            if message.who != .you { Spacer(minLength: 40) }
        }
    }
}

// MARK: - Watch

struct WatchView: View {
    @ObservedObject var model: HaloModel
    var body: some View {
        ZStack {
            Background()
            ScrollView {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label2(text: "Alert me when I see", trailing: "\(model.watch.count) on")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                            ForEach(HaloModel.watchable, id: \.self) { item in
                                let on = model.watch.contains(item)
                                Button(item) { if on { model.watch.remove(item) } else { model.watch.insert(item) } }
                                    .font(.mono(12)).frame(maxWidth: .infinity).padding(.vertical, 7)
                                    .foregroundStyle(on ? Color.black : Color.mute)
                                    .background(on ? Color.warn : Color.clear, in: Capsule())
                                    .overlay(Capsule().stroke(on ? Color.warn : Color.hud.opacity(0.15)))
                                    .buttonStyle(.plain)
                            }
                        }
                        Text("When something on this list comes into view, HALO buzzes your phone and shows it on the glasses.")
                            .font(.caption).foregroundStyle(Color.mute)
                    }.panel()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Label2(text: "Seen this session"); Button("Clear") { model.clearMemory() }.font(.mono(11)) }
                        let rows = model.seenRows
                        if rows.isEmpty { Text("Nothing seen yet").font(.mono(11)).foregroundStyle(Color.mute) }
                        ForEach(rows) { row in
                            HStack {
                                Text(row.id.capitalized).fontWeight(.medium)
                                Spacer()
                                Text("×\(row.count)").font(.mono(12)).foregroundStyle(Color.hud2)
                                Text(Brain.ago(row.last)).font(.mono(11)).foregroundStyle(Color.mute).frame(width: 70, alignment: .trailing)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(0.12)))
                        }
                        Text("Kept only while the app is open. Nothing is saved or uploaded.").font(.caption).foregroundStyle(Color.mute)
                    }.panel()
                }
                .padding(14)
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: HaloModel
    @ObservedObject var brain: Brain
    var body: some View {
        ZStack {
            Background()
            ScrollView {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label2(text: "Answers", trailing: brain.aiReady ? "on-device" : "built-in")
                        Text(brain.status).font(.footnote)
                        Text("Everyday questions (time, date, what's in view, counting, what you saw earlier, simple maths) are answered instantly. Everything else goes to Apple's on-device model: free, private, no download.")
                            .font(.caption).foregroundStyle(Color.mute)
                        HudButton(title: "Check again", ghost: true) { brain.refresh() }
                    }.panel()

                    VStack(alignment: .leading, spacing: 12) {
                        Label2(text: "Voice")
                        Toggle(isOn: $model.speakOnGlasses) {
                            VStack(alignment: .leading) { Text("Speak answers on the glasses"); Text("Robot voice, volume capped for privacy").font(.caption).foregroundStyle(Color.mute) }
                        }
                        Toggle(isOn: $model.speakOnPhone) {
                            VStack(alignment: .leading) { Text("Speak answers on the phone"); Text("Natural voice, through the speaker or earbuds").font(.caption).foregroundStyle(Color.mute) }
                        }
                    }.panel()

                    VStack(alignment: .leading, spacing: 12) {
                        Label2(text: "Hand signs", trailing: model.handSigns ? "on" : "off")
                        Toggle(isOn: $model.handSigns) {
                            VStack(alignment: .leading) { Text("Control HALO with hand signs"); Text("Hold your hand in front of the glasses for a moment").font(.caption).foregroundStyle(Color.mute) }
                        }
                        Text("👍 read text   ✌️ translate   👉 what's that?   ✋ stop").font(.footnote)
                    }.panel()

                    VStack(alignment: .leading, spacing: 12) {
                        Label2(text: "Auto sleep", trailing: model.autoSleep ? "on" : "off")
                        Toggle(isOn: $model.autoSleep) {
                            VStack(alignment: .leading) { Text("Sleep when I take them off"); Text("Display and camera off after 45 s lying still").font(.caption).foregroundStyle(Color.mute) }
                        }
                        Text("Uses the motion sensor (the same one as fall detection). On your head the glasses always move a tiny bit; on a table they don't. Pick them up and they wake in a moment. The Bluetooth link stays connected.")
                            .font(.caption).foregroundStyle(Color.mute)
                    }.panel()

                    FallPanel(fall: model.fall)
                    AllergyPanel(allergy: model.allergy)

                    VStack(alignment: .leading, spacing: 12) {
                        Label2(text: "Traffic warnings", trailing: model.packs.objectsReady ? (model.trafficWarnings ? "on" : "off") : "needs pack")
                        Toggle(isOn: $model.trafficWarnings) {
                            VStack(alignment: .leading) { Text("Warn me about cars and bikes"); Text("Buzz, flash and speak when one is coming towards you").font(.caption).foregroundStyle(Color.mute) }
                        }
                        Text("Needs the Traffic & objects pack below. It only sees what's in front of you, a few times a second, and it can't always tell a parked car you walk right up to from a moving one. An extra pair of eyes, not a safety device: always look yourself.")
                            .font(.caption).foregroundStyle(Color.mute)
                    }.panel()

                    VStack(alignment: .leading, spacing: 12) {
                        Label2(text: "iPhone notifications", trailing: model.showNotifications ? "on" : "off")
                        Toggle(isOn: $model.showNotifications) {
                            VStack(alignment: .leading) { Text("Show notifications on the glasses"); Text("Messages, calls and alerts, for 6 seconds").font(.caption).foregroundStyle(Color.mute) }
                        }
                        Text("The glasses read them straight from the iPhone. The first time you connect, tap Pair and then Allow. Choose which apps can notify in iPhone Settings → Notifications. To stop sharing completely: Settings → Bluetooth → ⓘ next to HALO → Share System Notifications.")
                            .font(.caption).foregroundStyle(Color.mute)
                        if let n = model.lastNotification {
                            Text("Last: " + n.replacingOccurrences(of: "\n", with: " · ")).font(.footnote).lineLimit(2)
                        }
                    }.panel()

                    PacksPanel(packs: model.packs)
                    TranslationPanel()

                    VStack(alignment: .leading, spacing: 8) {
                        Label2(text: "Privacy")
                        Text("Camera frames are analysed on this iPhone and discarded. Nothing is recorded. Speech is turned into text on the phone when the iPhone supports it, and answers come from Apple's on-device model, so nothing leaves the phone.")
                            .font(.caption).foregroundStyle(Color.mute)
                    }.panel()
                }
                .padding(14)
            }
        }
    }
}

// MARK: - Recognition packs

struct PacksPanel: View {
    @ObservedObject var packs: ModelPacks
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Recognition packs", trailing: "on-device")
            Text("Free models. Each one downloads once (use Wi-Fi and keep the app open), then runs on this iPhone with no internet. Plants and landmarks also need the Vision base, which downloads with them.")
                .font(.caption).foregroundStyle(Color.mute)
            ForEach(ModelPacks.all) { p in
                PackRow(pack: p, status: packs.status[p.id] ?? .notInstalled,
                        download: { packs.download(p) }, remove: { packs.remove(p) })
                    .padding(10)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(0.12)))
            }
            Text("Text, colours, hand signs, translation and calories need no download.").font(.caption).foregroundStyle(Color.mute)
        }.panel()
    }
}

struct PackRow: View {
    let pack: ModelPacks.Pack
    let status: ModelPacks.Status
    let download: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(pack.name).font(.subheadline)
                Text(subtitle).font(.caption).foregroundStyle(failed ? Color.warn : Color.mute)
            }
            Spacer()
            switch status {
            case .ready:
                Button("Remove", role: .destructive, action: remove).font(.caption)
            case .downloading(let f):
                ProgressView(value: f).frame(width: 70).tint(.hud)
            case .installing:
                ProgressView()
            default:
                HudButton(title: "Get", action: download)
            }
        }
    }

    var failed: Bool { if case .failed = status { true } else { false } }
    var subtitle: String {
        switch status {
        case .failed(let m): m
        case .ready: "Installed · \(pack.sizeMB) MB"
        case .installing: "Installing..."
        case .downloading(let f): "Downloading \(Int(f * 100))% of \(pack.sizeMB) MB"
        case .notInstalled: [pack.detail, "\(pack.sizeMB) MB"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

// MARK: - Translation

struct TranslationPanel: View {
    @AppStorage("translateTo") private var translateTo = Locale.current.language.languageCode?.identifier ?? "en"
    @State private var languages: [String] = []
    @State private var downloadFrom = "es"
    @State private var config: TranslationSession.Configuration?
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Translation", trailing: "offline")
            Picker("Translate into", selection: $translateTo) {
                ForEach(languages, id: \.self) { Text(name($0)).tag($0) }
            }
            HStack {
                Picker("Download", selection: $downloadFrom) {
                    ForEach(languages.filter { $0 != translateTo }, id: \.self) { Text(name($0)).tag($0) }
                }
                Spacer()
                HudButton(title: "Download") {
                    note = ""
                    config = TranslationSession.Configuration(source: Locale.Language(identifier: downloadFrom),
                                                              target: Locale.Language(identifier: translateTo))
                }
            }
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.ok) }
            Text("✌️ or \"Translate this\" reads the text in front of you and translates it. Download the languages you'll come across so it works offline. Languages that aren't downloaded are translated by Apple Intelligence instead.")
                .font(.caption).foregroundStyle(Color.mute)
        }
        .panel()
        .translationTask(config) { session in
            do {
                try await session.prepareTranslation()      // shows Apple's download sheet if needed
                note = "\(name(downloadFrom)) is ready to use offline."
            } catch {
                note = "Download didn't finish."
            }
        }
        .task {
            let all = await LanguageAvailability().supportedLanguages.compactMap { $0.languageCode?.identifier }
            var codes = Array(Set(all)).sorted { name($0) < name($1) }
            if !codes.contains(translateTo) { codes.append(translateTo) }
            languages = codes
            if let first = codes.first(where: { $0 != translateTo }), !codes.contains(downloadFrom) || downloadFrom == translateTo {
                downloadFrom = first
            }
        }
    }

    func name(_ code: String) -> String { Locale.current.localizedString(forLanguageCode: code) ?? code }
}

// MARK: - Go (turn-by-turn directions)

struct GoView: View {
    @ObservedObject var model: HaloModel
    @ObservedObject var nav: Navigator
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    var body: some View {
        ZStack {
            Background()
            ScrollView {
                VStack(spacing: 12) {
                    if nav.active { activePanel } else { searchPanel }
                    mapPanel
                    VStack(alignment: .leading, spacing: 8) {
                        Label2(text: "How it works")
                        Text("Directions come from Apple Maps, free. The next turn shows on the glasses, and HALO speaks it where answers are spoken (Settings → Voice). You can also just say \"Take me to the station\". Your location stays on this iPhone.")
                            .font(.caption).foregroundStyle(Color.mute)
                    }.panel()
                }
                .padding(14)
            }
        }
        .onAppear { nav.requestPermission() }
    }

    var searchPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Where to?", trailing: nav.mode.rawValue)
            Picker("Mode", selection: $nav.mode) {
                ForEach(Navigator.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                TextField("Search a place or address...", text: $query)
                    .textFieldStyle(.plain).padding(10)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    .onSubmit(search)
                HudButton(title: "Search", action: search)
            }
            if searching { ProgressView().tint(.hud) }
            if !nav.status.isEmpty { Text(nav.status).font(.footnote).foregroundStyle(Color.warn) }
            ForEach(results, id: \.self) { item in
                Button {
                    Task { _ = await nav.start(to: item); results = [] }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? "Place").font(.subheadline).foregroundStyle(.white)
                            Text(item.address?.shortAddress ?? item.address?.fullAddress ?? "").font(.caption).foregroundStyle(Color.mute).lineLimit(1)
                        }
                        Spacer()
                        if let d = nav.distanceTo(item) { Text(d).font(.mono(12)).foregroundStyle(Color.hud2) }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }.panel()
    }

    var activePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label2(text: "To \(nav.destination)", trailing: nav.remaining)
            HStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 44, weight: .light)).foregroundStyle(Color.hud2)
                    .frame(width: 70, height: 70)
                    .background(Color.hud.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hud.opacity(0.35)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(nav.distance).font(.mono(26, .semibold)).foregroundStyle(Color.hud2)
                    Text(nav.instruction).font(.subheadline)
                }
            }
            HudButton(title: "Stop directions", ghost: true) { model.stopDirections() }
        }.panel()
    }

    var mapPanel: some View {
        Map(position: $camera) {
            UserAnnotation()
            if let r = nav.route { MapPolyline(r.polyline).stroke(Color.hud, lineWidth: 5) }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hud.opacity(0.2)))
    }

    var icon: String {
        switch nav.arrow {
        case "<-": "arrow.turn.up.left"
        case "->": "arrow.turn.up.right"
        case "U": "arrow.uturn.down"
        case "O": "arrow.triangle.turn.up.right.circle"
        case "*": "mappin.and.ellipse"
        default: "arrow.up"
        }
    }

    func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        Task { results = await nav.search(q); searching = false }
    }
}

// MARK: - Teleprompter

struct PrompterPanel: View {
    @ObservedObject var prompter: Prompter
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Teleprompter", trailing: prompter.running ? "\(prompter.index + 1) / \(prompter.chunks.count)" : "\(prompter.chunks.count) screens")
            if prompter.running {
                Text(prompter.current)
                    .font(.mono(14)).foregroundStyle(Color.hud2)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                    .padding(10)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 8))
                ProgressView(value: prompter.progress).tint(.hud)
                HStack {
                    HudButton(title: "Back", ghost: true) { prompter.back() }
                    HudButton(title: prompter.paused ? "Resume" : (prompter.manual ? "Next" : "Pause")) {
                        if prompter.manual { prompter.next() } else if prompter.paused { prompter.resume() } else { prompter.pause() }
                    }
                    Spacer()
                    HudButton(title: "Stop", ghost: true) { prompter.stop() }
                }
            } else {
                TextEditor(text: $prompter.text)
                    .font(.footnote)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110)
                    .padding(6)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                Toggle("Move on by tapping the glasses (manual)", isOn: $prompter.manual).font(.footnote)
                if !prompter.manual {
                    HStack {
                        Text("Speed").font(.footnote).foregroundStyle(Color.mute)
                        Slider(value: $prompter.wordsPerMinute, in: 80...220, step: 10).tint(.hud)
                        Text("\(Int(prompter.wordsPerMinute)) wpm").font(.mono(11)).frame(width: 62, alignment: .trailing)
                    }
                }
                HudButton(title: "Start on the glasses") { prompter.start() }
            }
            Text(prompter.manual ? "Tap the glasses touch pad for the next part." : "Tap the glasses touch pad to pause or resume. Hand signs are off while it runs.")
                .font(.caption).foregroundStyle(Color.mute)
        }.panel()
    }
}

// MARK: - Fall detection

struct FallOverlay: View {
    @ObservedObject var fall: FallGuard
    @Environment(\.openURL) private var openURL
    var body: some View {
        if fall.active {
            ZStack {
                Color.black.opacity(0.85).ignoresSafeArea()
                VStack(spacing: 18) {
                    Image(systemName: "figure.fall").font(.system(size: 54)).foregroundStyle(Color.warn)
                    Text(fall.escalated ? "Fall detected" : "Did you fall?").font(.largeTitle.bold())
                    if let c = fall.countdown {
                        Text("Help in \(c) s").font(.mono(22, .semibold)).foregroundStyle(Color.warn)
                        Text("Tap the glasses touch pad or press I'm OK.").font(.footnote).foregroundStyle(Color.mute)
                    } else {
                        Text("Call for help with one tap.").font(.subheadline).foregroundStyle(Color.mute)
                    }
                    if let url = fall.callURL {
                        Button { openURL(url) } label: {
                            Label("Call \(fall.who)", systemImage: "phone.fill").frame(maxWidth: .infinity).padding()
                        }
                        .buttonStyle(.borderedProminent).tint(.red)
                    }
                    if let url = fall.textURL {
                        Button { openURL(url) } label: {
                            Label("Text my location", systemImage: "location.fill").frame(maxWidth: .infinity).padding(10)
                        }
                        .buttonStyle(.bordered).tint(.warn)
                    }
                    if fall.callURL == nil {
                        Text("Add an emergency contact in Settings → Fall detection.").font(.footnote).foregroundStyle(Color.warn)
                    }
                    Text("For emergency services, hold the side button and a volume button (Emergency SOS).")
                        .font(.caption).foregroundStyle(Color.mute).multilineTextAlignment(.center)
                    Button("I'm OK") { fall.cancel() }
                        .font(.title3.bold()).padding(.top, 6)
                }
                .padding(28)
            }
            .transition(.opacity)
        }
    }
}

struct FallPanel: View {
    @ObservedObject var fall: FallGuard
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label2(text: "Fall detection", trailing: fall.enabled ? "on" : "off")
            Toggle(isOn: $fall.enabled) {
                VStack(alignment: .leading) { Text("Detect falls"); Text("Needs the small motion sensor on the glasses").font(.caption).foregroundStyle(Color.mute) }
            }
            TextField("Emergency contact name", text: $fall.contactName)
                .textFieldStyle(.plain).padding(10).background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            TextField("Their phone number", text: $fall.contactNumber)
                .keyboardType(.phonePad)
                .textFieldStyle(.plain).padding(10).background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                HudButton(title: "Test the alert", ghost: true) { fall.requestNotificationPermission(); fall.trigger() }
                Spacer()
            }
            Text("After a fall, the glasses ask \"Did you fall?\" and the phone counts down 30 seconds. Tap the glasses if you're OK. If not, the phone sounds an alarm and shows one-tap buttons to call or text your contact with your location. iPhones don't let apps call by themselves, so for automatic emergency calls use Emergency SOS or an Apple Watch.")
                .font(.caption).foregroundStyle(Color.mute)
        }
        .panel()
        .onAppear { if fall.enabled { fall.requestNotificationPermission() } }
    }
}

// MARK: - Allergies

struct AllergyPanel: View {
    @ObservedObject var allergy: AllergyGuard
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Allergies", trailing: "\(allergy.selected.count + allergy.customWords.count) set")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], spacing: 6) {
                ForEach(AllergyGuard.allergens.map(\.name), id: \.self) { name in
                    let on = allergy.selected.contains(name)
                    Button(name) { if on { allergy.selected.remove(name) } else { allergy.selected.insert(name) } }
                        .font(.mono(12)).frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(on ? Color.black : Color.mute)
                        .background(on ? Color.warn : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(on ? Color.warn : Color.hud.opacity(0.15)))
                        .buttonStyle(.plain)
                }
            }
            TextField("Anything else, comma separated (e.g. kiwi, coconut)", text: $allergy.custom)
                .textFieldStyle(.plain).padding(10).background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            Text("Say \"Is this safe for me?\" while looking at an ingredients list. HALO reads it, translates it if needed, and warns you about these and their other names (for example milk: whey, casein). Small or blurry print can be missed, so always check the label yourself too.")
                .font(.caption).foregroundStyle(Color.mute)
        }.panel()
    }
}

// MARK: - Meeting notes

struct MeetingNotesPanel: View {
    @ObservedObject var notes: MeetingNotes
    let model: HaloModel
    @State private var confirm = false
    @State private var open: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label2(text: "Meeting notes", trailing: notes.listening ? "listening" : "\(notes.notes.count) saved")
            if notes.listening {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let secs = Int(ctx.date.timeIntervalSince(notes.started ?? ctx.date))
                    HStack {
                        Circle().fill(Color.warn).frame(width: 9, height: 9)
                        Text(String(format: "%d:%02d", secs / 60, secs % 60)).font(.mono(15))
                        Text("· \(notes.words) words").font(.mono(12)).foregroundStyle(Color.mute)
                        Spacer()
                    }
                }
                HudButton(title: "Stop and summarise") { model.stopNotes() }
            } else if notes.summarizing {
                HStack { ProgressView().tint(.hud); Text("Writing the summary on-device...").font(.footnote) }
            } else {
                HudButton(title: "Start meeting notes") { confirm = true }
            }
            if !notes.status.isEmpty { Text(notes.status).font(.footnote).foregroundStyle(Color.warn) }
            ForEach(notes.notes) { n in
                VStack(alignment: .leading, spacing: 6) {
                    Button { open = open == n.id ? nil : n.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(n.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                Text("\(n.date.formatted(date: .abbreviated, time: .shortened)) · \(n.minutes) min").font(.caption).foregroundStyle(Color.mute)
                            }
                            Spacer()
                            Image(systemName: open == n.id ? "chevron.up" : "chevron.down").foregroundStyle(Color.mute)
                        }
                    }
                    .buttonStyle(.plain)
                    if open == n.id {
                        Text(n.summary).font(.footnote).textSelection(.enabled)
                        HStack {
                            ShareLink(item: "\(n.title)\n\n\(n.summary)") { Label("Share", systemImage: "square.and.arrow.up") }.font(.footnote)
                            Spacer()
                            Button(role: .destructive) { notes.delete(n) } label: { Label("Delete", systemImage: "trash") }.font(.footnote)
                        }
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hud.opacity(0.12)))
            }
            Text("Speech is turned into text on this iPhone and nothing is recorded. When you stop, Apple's on-device AI writes key points, decisions and action items, and the word-for-word text is deleted.")
                .font(.caption).foregroundStyle(Color.mute)
        }
        .panel()
        .confirmationDialog("Have you told everyone you're taking notes?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Yes, everyone knows") { model.startNotes() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In many places you need everyone's agreement before taking notes of a conversation.")
        }
    }
}