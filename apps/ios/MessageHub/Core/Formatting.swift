import Foundation

/// Text the apps show the same way everywhere: inbox times, separators, initials, links and the like.
/// Ported from apps/desktop/src/hub.cpp so the three apps read alike; keep them in step (see FEATURES.md).
enum Fmt {
    // MARK: dates

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        return isoFrac.date(from: s) ?? isoPlain.date(from: s)
    }

    static func iso(_ d: Date = Date()) -> String { isoFrac.string(from: d) }
    /// Whole seconds with Z, as the hub's sendAt wants it.
    static func isoSeconds(_ d: Date) -> String { isoPlain.string(from: d) }

    static var calendar: Calendar { Calendar.current }

    /// The clock in the person's own 12/24-hour setting.
    static func clock(_ d: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: d)
    }

    private static func format(_ d: Date, _ pattern: String, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeZone = timeZone
        f.dateFormat = pattern
        return f.string(from: d)
    }

    static func daysAgo(_ d: Date, now: Date = Date()) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
    }

    static func weekday(_ d: Date) -> String { format(d, "EEEE") }

    /// Inbox time: clock today, "Yesterday", weekday this week, otherwise a short date.
    static func listTime(_ d: Date?, now: Date = Date()) -> String {
        guard let d else { return "" }
        let days = daysAgo(d, now: now)
        if days <= 0 { return clock(d) }
        if days == 1 { return "Yesterday" }
        if days < 7 { return weekday(d) }
        if calendar.component(.year, from: d) == calendar.component(.year, from: now) { return format(d, "MMM d") }
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f.string(from: d)
    }

    /// Separator between messages, like Messages: "Today 21:04", "Yesterday 09:12", "Tuesday 18:40", "Mon, Nov 3 at 10:15".
    static func separator(_ d: Date, now: Date = Date()) -> String {
        let days = daysAgo(d, now: now)
        let day: String
        if days <= 0 { day = "Today" }
        else if days == 1 { day = "Yesterday" }
        else if days < 7 { day = weekday(d) }
        else if calendar.component(.year, from: d) == calendar.component(.year, from: now) { day = format(d, "EEE, MMM d") + " at" }
        else { day = format(d, "EEE, MMM d, yyyy") + " at" }
        return day + " " + clock(d)
    }

    /// "today at 9:00 AM", "tomorrow at ...", "Monday at ...", "Dec 4 at ..." for scheduled messages.
    static func sendsLabel(_ d: Date, now: Date = Date()) -> String {
        let days = -daysAgo(d, now: now)
        let t = clock(d)
        if days <= 0 { return "today at " + t }
        if days == 1 { return "tomorrow at " + t }
        if days < 7 { return weekday(d) + " at " + t }
        let sameYear = calendar.component(.year, from: d) == calendar.component(.year, from: now)
        return format(d, sameYear ? "MMM d" : "MMM d, yyyy") + " at " + t
    }

    /// That moment as the hub's TIME_ZONE shows it ("Tue, Dec 2 at 9:00 AM"), or nil when the zone is the device's own or unknown.
    static func inZone(_ d: Date, zone: String?) -> String? {
        guard let zone, !zone.isEmpty, let tz = TimeZone(identifier: zone), tz.identifier != TimeZone.current.identifier
        else { return nil }
        return format(d, "EEE, MMM d", timeZone: tz) + " at " + clock(d, timeZone: tz)
    }

    struct QuickTime: Hashable { var label: String; var time: String; var date: Date }

    /// The schedule picker's quick choices: later today 18:00 (if more than 15 minutes away), tomorrow 9:00, Monday 9:00.
    static func quickTimes(now: Date = Date()) -> [QuickTime] {
        var out: [QuickTime] = []
        let cal = calendar
        let today = cal.startOfDay(for: now)
        func at(_ day: Date, _ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: 0, second: 0, of: day)! }
        let evening = at(today, 18)
        if evening.timeIntervalSince(now) > 15 * 60 { out.append(QuickTime(label: "Later today", time: clock(evening), date: evening)) }
        let tomorrow = at(cal.date(byAdding: .day, value: 1, to: today)!, 9)
        out.append(QuickTime(label: "Tomorrow", time: clock(tomorrow), date: tomorrow))
        // Calendar weekday: Sunday 1 ... Saturday 7; Monday is 2.
        let wd = cal.component(.weekday, from: now)
        var untilMonday = (9 - wd) % 7
        if untilMonday == 0 { untilMonday = 7 }
        if untilMonday > 1 {
            let monday = at(cal.date(byAdding: .day, value: untilMonday, to: today)!, 9)
            out.append(QuickTime(label: "Monday", time: clock(monday), date: monday))
        }
        return out
    }

    // MARK: text

    static func initials(_ name: String) -> String {
        var parts: [String] = []
        for p in name.split(separator: " ") {
            let letters = String(p.filter { $0.isLetter || $0.isNumber })
            if !letters.isEmpty { parts.append(letters) }
        }
        guard let first = parts.first, let c = first.first, c.isLetter else { return "#" }
        var s = String(c)
        if parts.count > 1, let l = parts.last?.first, l.isLetter { s.append(l) }
        return s.uppercased()
    }

    /// One line, collapsed whitespace, at most `max` characters.
    static func oneLine(_ s: String?, max: Int = 140) -> String {
        guard let s else { return "" }
        let collapsed = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.count > max ? String(collapsed.prefix(max)) + "\u{2026}" : collapsed
    }

    /// The message text without iMessage's U+FFFC attachment markers, trimmed.
    static func cleanBody(_ s: String?) -> String {
        (s ?? "").replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 1 to 3 emoji and nothing else: shown large, without a bubble.
    static func isJumboEmoji(_ body: String) -> Bool {
        if body.isEmpty || body.utf16.count > 32 { return false }
        var count = 0
        for scalar in body.unicodeScalars {
            let c = scalar.value
            if c == 0x200D || c == 0xFE0F || (0x1F3FB...0x1F3FF).contains(c) || (0xE0020...0xE007F).contains(c) { continue }
            if c == 0x20 { continue }
            let emoji = (0x1F000...0x1FAFF).contains(c) || (0x2600...0x27BF).contains(c) || (0x2300...0x23FF).contains(c)
                || c == 0x2764 || c == 0x00A9 || c == 0x00AE || (0x2B00...0x2BFF).contains(c)
            if !emoji { return false }
            count += 1
        }
        return (1...3).contains(count)
    }

    private static let linkRegex = try! NSRegularExpression(pattern: #"(https?://|www\.)[^\s<>"]+[^\s<>".,;:!?)\]']"#, options: [.caseInsensitive])

    /// Links in a message, as (range in the string, URL to open).
    static func links(in text: String) -> [(Range<String.Index>, URL)] {
        let ns = text as NSString
        return linkRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let r = Range(m.range, in: text) else { return nil }
            let raw = String(text[r])
            let href = raw.lowercased().hasPrefix("www.") ? "https://" + raw : raw
            guard let url = URL(string: href) else { return nil }
            return (r, url)
        }
    }

    static func hasLink(_ text: String) -> Bool { !links(in: text).isEmpty }

    /// A very long address shows shortened ("example.com/some/long/pa..."); the link itself stays whole.
    static func shortLink(_ raw: String) -> String {
        var shown = raw.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: [.regularExpression, .caseInsensitive])
        if shown.hasSuffix("/") { shown.removeLast() }
        return shown.count > 48 ? String(shown.prefix(46)) + "\u{2026}" : shown
    }

    /// Message text with tappable, shortened links.
    static func linked(_ text: String) -> AttributedString {
        var out = AttributedString()
        var last = text.startIndex
        for (range, url) in links(in: text) {
            out += AttributedString(String(text[last..<range.lowerBound]))
            var link = AttributedString(shortLink(String(text[range])))
            link.link = url
            link.underlineStyle = .single
            out += link
            last = range.upperBound
        }
        out += AttributedString(String(text[last...]))
        return out
    }

    static func serviceLabel(_ s: String?) -> String {
        switch s {
        case "imessage": return "iMessage"
        case "sms": return "SMS"
        case "rcs": return "RCS"
        case "whatsapp": return "WhatsApp"
        default: return s ?? ""
        }
    }

    static func fileSize(_ n: Int64?) -> String {
        guard let n, n > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    /// Time of a send request: the clock today, otherwise "3 Dec, 9:15".
    static func requestTime(_ s: String?) -> String {
        guard let d = parse(s) else { return "" }
        if calendar.isDateInToday(d) { return clock(d) }
        return format(d, "d MMM") + ", " + clock(d)
    }

    /// "typing", "Ana is typing", "Ana and Ben are recording audio".
    static func typingLabel(names: [String], group: Bool, audio: Bool) -> String {
        let verb = audio ? "recording audio" : "typing"
        guard group else { return verb }
        var first = names.compactMap { $0.split(separator: " ").first.map(String.init) }.filter { !$0.isEmpty }
        if first.isEmpty { return verb }
        if first.count == 1 { return first[0] + " is " + verb }
        let last = first.removeLast()
        return first.joined(separator: ", ") + " and " + last + " are " + verb
    }
}
