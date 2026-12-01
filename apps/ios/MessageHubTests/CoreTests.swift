import XCTest
@testable import MessageHub

/// The text rules the three apps share. When a desktop rule in apps/desktop/src/hub.cpp or searchassist.cpp changes,
/// change it in apps/ios/MessageHub/Core and here too.
final class FormattingTests: XCTestCase {
    func testInitials() {
        XCTAssertEqual(Fmt.initials("Ana Lopez"), "AL")
        XCTAssertEqual(Fmt.initials("ana maria lopez"), "AL")
        XCTAssertEqual(Fmt.initials("Mom"), "M")
        XCTAssertEqual(Fmt.initials("+1 303-555-0102"), "#")
        XCTAssertEqual(Fmt.initials(""), "#")
        XCTAssertEqual(Fmt.initials("Ana (work)"), "AW")
    }

    func testJumboEmoji() {
        XCTAssertTrue(Fmt.isJumboEmoji("\u{1F602}"))
        XCTAssertTrue(Fmt.isJumboEmoji("\u{1F602}\u{1F602}\u{1F602}"))
        XCTAssertTrue(Fmt.isJumboEmoji("\u{2764}\u{FE0F}"))
        XCTAssertTrue(Fmt.isJumboEmoji("\u{1F44D}\u{1F3FD}"))
        XCTAssertFalse(Fmt.isJumboEmoji("\u{1F602}\u{1F602}\u{1F602}\u{1F602}"))
        XCTAssertFalse(Fmt.isJumboEmoji("ok \u{1F602}"))
        XCTAssertFalse(Fmt.isJumboEmoji(""))
    }

    func testOneLine() {
        XCTAssertEqual(Fmt.oneLine("a\n  b\tc"), "a b c")
        XCTAssertEqual(Fmt.oneLine(String(repeating: "x", count: 10), max: 4), "xxxx\u{2026}")
    }

    func testCleanBody() {
        XCTAssertEqual(Fmt.cleanBody("\u{FFFC} hi \u{FFFC}"), "hi")
    }

    func testLinks() {
        let t = "see https://example.com/a/b, and www.test.org."
        let links = Fmt.links(in: t)
        XCTAssertEqual(links.map { $0.1.absoluteString }, ["https://example.com/a/b", "https://www.test.org"])
        XCTAssertEqual(Fmt.shortLink("https://www.example.com/"), "example.com")
        let long = "https://example.com/" + String(repeating: "p", count: 60)
        XCTAssertEqual(Fmt.shortLink(long).count, 47)
    }

    func testListTime() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15))!
        XCTAssertEqual(Fmt.listTime(cal.date(byAdding: .day, value: -1, to: now)!, now: now), "Yesterday")
        XCTAssertEqual(Fmt.listTime(cal.date(byAdding: .day, value: -3, to: now)!, now: now), Fmt.weekday(cal.date(byAdding: .day, value: -3, to: now)!))
        XCTAssertEqual(Fmt.listTime(nil), "")
    }

    func testSendsLabel() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9))!
        XCTAssertTrue(Fmt.sendsLabel(tomorrow, now: now).hasPrefix("tomorrow at "))
        XCTAssertTrue(Fmt.sendsLabel(now.addingTimeInterval(3600), now: now).hasPrefix("today at "))
    }

    func testQuickTimes() {
        let cal = Calendar.current
        // Thursday 3 Dec 2026, 15:00: later today, tomorrow and Monday.
        let thu = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15))!
        XCTAssertEqual(Fmt.quickTimes(now: thu).map(\.label), ["Later today", "Tomorrow", "Monday"])
        // At 17:50 "later today" (18:00) is too close.
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 17, minute: 50))!
        XCTAssertEqual(Fmt.quickTimes(now: late).map(\.label), ["Tomorrow", "Monday"])
        // On Sunday, Monday is tomorrow, so it isn't offered twice.
        let sun = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 20))!
        XCTAssertEqual(Fmt.quickTimes(now: sun).map(\.label), ["Tomorrow"])
    }

    func testTypingLabel() {
        XCTAssertEqual(Fmt.typingLabel(names: ["Ana Lopez"], group: false, audio: false), "typing")
        XCTAssertEqual(Fmt.typingLabel(names: ["Ana Lopez"], group: true, audio: false), "Ana is typing")
        XCTAssertEqual(Fmt.typingLabel(names: ["Ana", "Ben", "Cy"], group: true, audio: true), "Ana, Ben and Cy are recording audio")
    }

    func testParseDates() {
        XCTAssertNotNil(Fmt.parse("2026-11-25T18:04:05.123Z"))
        XCTAssertNotNil(Fmt.parse("2026-11-25T18:04:05Z"))
        XCTAssertNotNil(Fmt.parse("2026-11-25T18:04:05.123+00:00"))
        XCTAssertNil(Fmt.parse("nope"))
    }
}

final class SearchAssistTests: XCTestCase {
    let people = [SearchAssist.Person(title: "Ana Lopez", isGroup: false), SearchAssist.Person(title: "Ski Trip", isGroup: true),
                  SearchAssist.Person(title: "Mom", isGroup: false)]

    func testFreeText() {
        XCTAssertEqual(SearchAssist.freeText("from: mom pizza").text, "pizza")
        XCTAssertTrue(SearchAssist.freeText("from: mom pizza").hadFilters)
        XCTAssertEqual(SearchAssist.freeText("in: \"Ski Trip\"").text, "")
        XCTAssertFalse(SearchAssist.freeText("pizza").hadFilters)
    }

    func testOperatorWord() {
        let s = SearchAssist.complete("fr", caret: 2, people: people)
        XCTAssertEqual(s?.items.map(\.label), ["from:"])
        XCTAssertEqual(s?.start, 0)
    }

    func testFromSuggestsMeAndPeopleButNotGroups() {
        let s = SearchAssist.complete("from: ", caret: 6, people: people)
        XCTAssertEqual(s?.items.first?.label, "me")
        XCTAssertFalse(s?.items.contains { $0.label == "Ski Trip" } ?? true)
        let a = SearchAssist.complete("from: an", caret: 8, people: people)
        XCTAssertEqual(a?.items.map(\.label), ["Ana Lopez"])
        XCTAssertEqual(a?.items.first?.insert, "\"Ana Lopez\" ")
    }

    func testInSuggestsGroups() {
        let s = SearchAssist.complete("in: sk", caret: 6, people: people)
        XCTAssertEqual(s?.items.first?.label, "Ski Trip")
        XCTAssertEqual(s?.items.first?.hint, "group")
    }

    func testHasValues() {
        let s = SearchAssist.complete("has: im", caret: 7, people: people)
        XCTAssertEqual(s?.items.map(\.label), ["image"])
        // A finished value suggests nothing more.
        XCTAssertNil(SearchAssist.complete("has: image", caret: 10, people: people))
    }

    func testDatesHaveAHint() {
        let s = SearchAssist.complete("before: ", caret: 8, people: people)
        XCTAssertTrue(s?.items.last?.info ?? false)
    }

    func testApply() {
        let s = SearchAssist.complete("pizza fr", caret: 8, people: people)!
        let (text, caret) = SearchAssist.apply(s.items[0], to: "pizza fr", start: s.start, end: s.end)
        XCTAssertEqual(text, "pizza from: ")
        XCTAssertEqual(caret, 12)
    }

    func testEmoji() {
        XCTAssertFalse(SearchAssist.emoji.isEmpty, "emoji-shortcodes.json should be bundled")
        XCTAssertEqual(SearchAssist.emojiSearch("joy").first?.emoji, "\u{1F602}")
        XCTAssertEqual(SearchAssist.emojiTrigger("hi :smi", caret: 7)?.query, "smi")
        XCTAssertNil(SearchAssist.emojiTrigger("http://x:80", caret: 11))
        XCTAssertNil(SearchAssist.emojiTrigger("`a :smi", caret: 7))
        XCTAssertEqual(SearchAssist.emojiComplete("ok :joy:", caret: 8)?.emoji, "\u{1F602}")
        XCTAssertEqual(SearchAssist.emojiComplete("ok :joy:", caret: 8)?.start, 3)
    }
}

final class DecodingTests: XCTestCase {
    func testThreadRow() throws {
        let json = #"[{"tid":"p1","title":"Ana","is_group":false,"last_at":"2026-11-25T18:04:05.123Z","unread":2,"networks":["apple"],"muted":null,"pinned_at":"2026-11-01T00:00:00Z","avatar":"abc","last_body":"hi","last_from_me":false,"last_service":"imessage","extra":1}]"#
        let rows = try JSONCoding.decoder.decode([ThreadRow].self, from: Data(json.utf8))
        XCTAssertEqual(rows.first?.tid, "p1")
        XCTAssertEqual(rows.first?.unreadCount, 2)
        XCTAssertTrue(rows.first?.pinned ?? false)
        XCTAssertFalse(rows.first?.isMuted ?? true)
        XCTAssertEqual(rows.first?.service, "imessage")
    }

    func testMessageWithAttachmentsReactionsAndReply() throws {
        let json = #"{"id":5,"conversation_id":3,"service":"whatsapp","from_me":true,"kind":"text","body":"x","sent_at":"2026-11-25T18:04:05Z","attachments":[{"id":9,"mime":"image/webp","filename":"s.webp","size":100,"width":300,"height":300,"description":null}],"reactions":[{"emoji":"👍","fromMe":false,"name":"Ana"}],"reply_to_id":4,"reply_to_body":"q","reply_to_from_me":false,"reply_to_name":"Ana"}"#
        let m = try JSONCoding.decoder.decode(Message.self, from: Data(json.utf8))
        XCTAssertEqual(m.attachments?.first?.isSticker(), true)
        XCTAssertEqual(m.reactions?.first?.fromMe, false)
        XCTAssertEqual(m.replyToName, "Ana")
    }

    func testThreadDetailCamelCase() throws {
        let json = #"{"tid":"p1","isGroup":false,"title":"Ana","conversations":[{"id":3,"network":"apple","lastService":"sms","lastMessageAt":null,"unread":0}],"members":[]}"#
        let d = try JSONCoding.decoder.decode(ThreadDetail.self, from: Data(json.utf8))
        XCTAssertEqual(d.conversations?.first?.lastService, "sms")
        XCTAssertEqual(d.isGroup, false)
    }

    func testScheduledAndRequests() throws {
        let s = try JSONCoding.decoder.decode(ScheduledMessage.self, from: Data(#"{"id":1,"sendAt":"2026-12-04T16:00:00Z","status":"scheduled","error":"timeout","conversationId":3}"#.utf8))
        XCTAssertTrue(s.retrying)
        XCTAssertNotNil(s.sendDate)
        let r = try JSONCoding.decoder.decode(SendRequest.self, from: Data(#"{"id":2,"thread_title":"Ana","reply_to_message_id":7,"requested_by":"Claude"}"#.utf8))
        XCTAssertEqual(r.threadTitle, "Ana")
        XCTAssertEqual(r.replyToMessageId, 7)
    }

    func testRoundTripCache() throws {
        let t = ThreadRow(tid: "c2", title: "Ski", isGroup: true, lastAt: nil, unread: 1, networks: ["whatsapp"], muted: true,
                          mutedUntil: nil, archived: false, pinnedAt: nil, avatar: nil, lastBody: "x", lastFromMe: false,
                          lastService: "whatsapp", lastKind: nil, lastUnsent: nil, lastHasAttachment: nil, lastSenderName: "Ben")
        let d = try JSONCoding.encoder.encode([t])
        XCTAssertEqual(try JSONCoding.decoder.decode([ThreadRow].self, from: d), [t])
    }
}
