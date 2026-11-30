// Capture.swift — quick capture by voice into Apple Reminders (syncs to all your Apple devices).
//
//   "Note: call the plumber"                 -> list "HALO Notes"
//   "Remind me to call Mum at 6pm"            -> your default list, with an alert at 6 pm
//   "Remind me in 20 minutes to check the oven"
//   "Add milk to my shopping list"            -> list "Shopping" (made if you don't have one)

import Foundation
@preconcurrency import EventKit

@MainActor
final class Capture {
    private let store = EKEventStore()
    private var granted: Bool?

    private func access() async -> Bool {
        if let granted { return granted }
        let ok = (try? await store.requestFullAccessToReminders()) ?? false
        granted = ok
        return ok
    }

    enum Kind { case note(String), reminder(String), list(item: String, list: String) }

    /// Recognises a capture request, or nil.
    static func parse(_ q: String) -> Kind? {
        let s = q.trimmingCharacters(in: .whitespacesAndNewlines)
        func grab(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
        }
        if let g = grab(#"^(?:add|put)\s+(.+?)\s+(?:to|on)\s+(?:my\s+|the\s+)?(.+?)\s+list[.!]?$"#) { return .list(item: g[0], list: g[1]) }
        if let g = grab(#"^(?:note|take a note|make a note|write down|jot down)[:,]?\s+(?:that\s+)?(.+)$"#) { return .note(g[0]) }
        if let g = grab(#"^remind me\s+(.+)$"#) { return .reminder(g[0]) }
        return nil
    }

    /// Saves it and returns what to say back.
    func save(_ kind: Kind) async -> String {
        guard await access() else {
            return "I need permission for Reminders. Turn it on in Settings, Privacy, Reminders, HALO."
        }
        let r = EKReminder(eventStore: store)
        switch kind {
        case .note(let text):
            r.title = Self.tidy(text)
            r.calendar = list(named: "HALO Notes", create: true)
        case .list(let item, let name):
            r.title = Self.tidy(item)
            let wanted = name.lowercased().contains("grocer") ? "Groceries" : name.capitalized
            r.calendar = list(named: wanted, create: true, alsoMatch: ["shopping", "groceries", "grocery"])
        case .reminder(let text):
            let (title, due) = Self.when(text)
            r.title = Self.tidy(title)
            r.calendar = store.defaultCalendarForNewReminders() ?? list(named: "Reminders", create: true)
            if let due {
                r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                r.addAlarm(EKAlarm(absoluteDate: due))
            }
        }
        do {
            try store.save(r, commit: true)
        } catch {
            return "I couldn't save that to Reminders."
        }
        switch kind {
        case .note: return "Noted: \(r.title ?? "")."
        case .list(_, _): return "Added \(r.title ?? "") to \(r.calendar.title)."
        case .reminder:
            if let d = r.dueDateComponents.flatMap({ Calendar.current.date(from: $0) }) {
                let day = Calendar.current.isDateInToday(d) ? "" : Calendar.current.isDateInTomorrow(d) ? " tomorrow" : " on \(d.formatted(.dateTime.weekday(.wide).day().month()))"
                return "I'll remind you\(day) at \(d.formatted(date: .omitted, time: .shortened)): \(r.title ?? "")."
            }
            return "Saved to Reminders: \(r.title ?? "")."
        }
    }

    private func list(named name: String, create: Bool, alsoMatch: [String] = []) -> EKCalendar? {
        let all = store.calendars(for: .reminder)
        let names = [name.lowercased()] + alsoMatch
        if let c = all.first(where: { names.contains($0.title.lowercased()) }) { return c }
        guard create, let source = store.defaultCalendarForNewReminders()?.source else { return store.defaultCalendarForNewReminders() }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = name; c.source = source
        do { try store.saveCalendar(c, commit: true); return c } catch { return store.defaultCalendarForNewReminders() }
    }

    /// "to call Mum at 6pm" -> ("call Mum", today 18:00). Also "in 20 minutes", "tomorrow at 9".
    static func when(_ text: String) -> (String, Date?) {
        var t = text
        var due: Date?
        if let re = try? NSRegularExpression(pattern: #"\bin\s+(\d+|an?|half an)\s+(minute|minutes|min|mins|hour|hours)\b"#, options: .caseInsensitive),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let nR = Range(m.range(at: 1), in: t), let uR = Range(m.range(at: 2), in: t), let all = Range(m.range, in: t) {
            let nText = t[nR].lowercased()
            let n = nText == "half an" ? 0.5 : (Double(nText) ?? 1)
            let secs = t[uR].lowercased().hasPrefix("h") ? n * 3600 : n * 60
            due = Date().addingTimeInterval(secs)
            t.removeSubrange(all)
        } else if let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
                  let m = det.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let d = m.date,
                  let r = Range(m.range, in: t) {
            due = d < Date() ? Calendar.current.date(byAdding: .day, value: 1, to: d) : d
            t.removeSubrange(r)
        }
        t = t.replacingOccurrences(of: #"^\s*(to|that|about)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        return (t, due)
    }

    private static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,!?")))
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}
