import Foundation

/// Suggestions for the search box's filters ("from:", "has:", ...) and :emoji: shortcodes in the composer.
/// The hub understands the filters (apps/hub/src/searchquery.ts); this only helps write them. A port of
/// apps/desktop/src/searchassist.cpp (itself mirroring apps/web/src/searchSuggest.ts and emoji.ts). Positions are
/// Character offsets into the text.
enum SearchAssist {
    struct Item: Hashable, Identifiable {
        var label: String
        var insert: String
        var hint: String = ""
        var info = false   // an explanation, not something to insert
        var more = false   // an operator: more suggestions follow once it is inserted
        var id: String { label + "|" + insert }
    }

    struct Suggestions: Hashable {
        var start: Int
        var end: Int
        var items: [Item]
    }

    struct Person: Hashable { var title: String; var isGroup: Bool }

    static let operators: [(String, String)] = [
        ("from", "messages from a person (or \"me\")"), ("in", "one conversation"),
        ("has", "image, video, file, link, audio, sticker"), ("before", "before a date"), ("after", "after a date"),
        ("during", "on a day or in a month"), ("is", "unread or reply"), ("service", "imessage, sms or whatsapp"),
    ]
    static let hasValues = ["image", "video", "file", "link", "audio", "sticker", "attachment"]
    static let isValues = ["unread", "reply"]
    static let serviceValues = ["imessage", "sms", "whatsapp"]
    static let dateWords = ["today", "yesterday"]
    static let maxItems = 7
    private static let opNames = "from|in|has|before|after|during|is|service"

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let filterRe = re("\\b(?:" + opNames + "):[ \\t]*(?:\"[^\"]*\"|\\S+)")
    private static let quotedRe = re("(?:^|\\s)(" + opNames + "):[ \\t]*\"([^\"]*)$")
    private static let plainRe = re("(?:^|\\s)(" + opNames + "):[ \\t]*(\"?)([^\"\\s]*)$")
    private static let wordRe = try! NSRegularExpression(pattern: "(?:^|\\s)([a-zA-Z]{2,8})$")

    private static func simplified(_ s: String) -> String { s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }

    /// The search text without its "from: x" style filters, and whether it had any.
    static func freeText(_ query: String) -> (text: String, hadFilters: Bool) {
        let ns = query as NSString
        let stripped = filterRe.stringByReplacingMatches(in: query, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        let t = simplified(stripped)
        return (t, t != simplified(query))
    }

    /// All filters, for an empty search box.
    static func allOperators() -> Suggestions {
        Suggestions(start: 0, end: 0, items: operators.map { Item(label: $0.0 + ":", insert: $0.0 + ": ", hint: $0.1, more: true) })
    }

    private static func quoted(_ v: String) -> String { v.contains(where: { $0.isWhitespace }) ? "\"" + v + "\"" : v }

    /// Suggestions for the word ending at `caret` (a Character offset), or nil.
    static func complete(_ query: String, caret: Int, people: [Person]) -> Suggestions? {
        let before = String(query.prefix(caret))
        let ns = before as NSString
        let whole = NSRange(location: 0, length: ns.length)
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String {
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
        let q = quotedRe.firstMatch(in: before, range: whole)
        let m = q == nil ? plainRe.firstMatch(in: before, range: whole) : nil
        if let match = q ?? m {
            let isQuoted = q != nil
            let op = group(match, 1).lowercased()
            let partial = (isQuoted ? group(match, 2) : group(match, 3)).lowercased()
            let valueLen = isQuoted ? group(match, 2).count + 1 : group(match, 2).count + group(match, 3).count
            let start = caret - valueLen
            func pick(_ list: [String]) -> [Item] {
                list.filter { partial.isEmpty || $0.contains(partial) }.map { Item(label: $0, insert: $0 + " ") }
            }
            var items: [Item] = []
            switch op {
            case "has": items = pick(hasValues)
            case "is": items = pick(isValues)
            case "service": items = pick(serviceValues)
            case "from", "in":
                var seen: [String] = []
                if op == "from" && "me".hasPrefix(partial) {
                    items.append(Item(label: "me", insert: "me ", hint: "messages you sent"))
                    seen.append("me")
                }
                let list = people.filter { op == "in" || !$0.isGroup }
                let starts = list.filter { $0.title.lowercased().hasPrefix(partial) }
                let has = list.filter { !$0.title.lowercased().hasPrefix(partial) && (partial.isEmpty || $0.title.lowercased().contains(partial)) }
                for p in starts + has where !seen.contains(p.title) && items.count < maxItems {
                    seen.append(p.title)
                    items.append(Item(label: p.title, insert: quoted(p.title) + " ", hint: op == "in" && p.isGroup ? "group" : ""))
                }
            default:
                items = dateWords.filter { partial.isEmpty || $0.contains(partial) }.map { Item(label: $0, insert: $0 + " ") }
                items.append(Item(label: "Try 2026-11-25, 2026-11, nov 25 or yesterday", insert: "", info: true))
            }
            if items.isEmpty { return nil }
            if items.count == 1, !items[0].info, items[0].label.lowercased() == partial, !partial.contains(" ") { return nil }
            return Suggestions(start: start, end: caret, items: Array(items.prefix(maxItems)))
        }
        if let w = wordRe.firstMatch(in: before, range: whole) {
            let word = group(w, 1).lowercased()
            let items = operators.filter { $0.0.hasPrefix(word) && $0.0 != word }
                .map { Item(label: $0.0 + ":", insert: $0.0 + ": ", hint: $0.1, more: true) }
            if !items.isEmpty { return Suggestions(start: caret - group(w, 1).count, end: caret, items: items) }
        }
        return nil
    }

    /// Replaces start..<end of `text` with `insert`; returns the new text and the caret after the insert.
    static func apply(_ item: Item, to text: String, start: Int, end: Int) -> (String, Int) {
        let chars = Array(text)
        let s = max(0, min(start, chars.count)), e = max(s, min(end, chars.count))
        let out = String(chars[..<s]) + item.insert + String(chars[e...])
        return (out, s + item.insert.count)
    }

    // MARK: emoji

    struct Emoji: Hashable { var glyph: String; var names: [String] }
    struct EmojiMatch: Hashable, Identifiable { var emoji: String; var name: String; var id: String { name } }

    /// Names and emoji from emojibase-data (MIT, apps/desktop/emoji/LICENSE-emojibase.txt), most popular first.
    static let emoji: [Emoji] = {
        guard let url = Bundle.main.url(forResource: "emoji-shortcodes", withExtension: "json")
                ?? Bundle(for: BundleToken.self).url(forResource: "emoji-shortcodes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String]] else { return [] }
        return rows.compactMap { r in r.count >= 2 ? Emoji(glyph: r[0], names: Array(r[1...])) : nil }
    }()

    private final class BundleToken {}

    static func emojiSearch(_ query: String, limit: Int = 8) -> [EmojiMatch] {
        let q = query.lowercased()
        guard q.count >= 2 else { return [] }
        struct Hit { var score: Int; var rank: Int; var shown: String; var glyph: String }
        var hits: [Hit] = []
        for (rank, e) in emoji.enumerated() {
            var best = -1
            var shown = e.names[0]
            for n in e.names {
                let s = n == q ? 0 : n.hasPrefix(q) ? 1 : n.contains("_" + q) ? 2 : n.contains(q) ? 3 : -1
                if s >= 0 && (best < 0 || s < best) { best = s; shown = n }
            }
            if best >= 0 { hits.append(Hit(score: best, rank: rank, shown: shown, glyph: e.glyph)) }
        }
        hits.sort { $0.score != $1.score ? $0.score < $1.score : $0.rank < $1.rank }
        return hits.prefix(limit).map { EmojiMatch(emoji: $0.glyph, name: $0.shown) }
    }

    private static let triggerRe = re("(?:^|\\s):([a-z0-9_+-]{2,})$")
    private static let completeRe = re("(?:^|\\s):([a-z0-9_+-]{2,}):$")

    private static func inCode(_ text: String, _ pos: Int) -> Bool { text.prefix(pos).filter { $0 == "`" }.count % 2 == 1 }

    /// The ":smi" being typed before the caret: (start, query), or nil.
    static func emojiTrigger(_ text: String, caret: Int) -> (start: Int, query: String)? {
        let before = String(text.prefix(caret))
        let ns = before as NSString
        guard let m = triggerRe.firstMatch(in: before, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let q = ns.substring(with: m.range(at: 1))
        let start = caret - q.count - 1
        if inCode(text, start) { return nil }
        return (start, q)
    }

    /// A just-finished ":smile:" before the caret: (start, emoji), or nil.
    static func emojiComplete(_ text: String, caret: Int) -> (start: Int, emoji: String)? {
        let before = String(text.prefix(caret))
        let ns = before as NSString
        guard let m = completeRe.firstMatch(in: before, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let name = ns.substring(with: m.range(at: 1)).lowercased()
        let start = caret - name.count - 2
        if inCode(text, start) { return nil }
        guard let e = emoji.first(where: { $0.names.contains(name) }) else { return nil }
        return (start, e.glyph)
    }
}
