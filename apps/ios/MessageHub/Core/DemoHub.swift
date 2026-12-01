import Foundation
import UIKit

/// A pretend hub for screenshots and UI tests: launch with `-demo` and every request is answered here with sample
/// chats instead of going to a server. Nothing is sent anywhere. Changes (sending, pinning) are accepted and forgotten.
final class DemoHub: URLProtocol {
    static let server = "https://demo.message-hub.invalid"

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "demo.message-hub.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, type, body) = Self.answer(path: url.path, query: url.query ?? "", method: request.httpMethod ?? "GET")
        var headers = ["Content-Type": type]
        if url.path == "/api/auth/login" { headers["Set-Cookie"] = "mh_session=demo; Path=/; HttpOnly" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: data

    private static func ago(_ minutes: Double) -> String { Fmt.iso(Date().addingTimeInterval(-minutes * 60)) }

    private static func json(_ v: [String: Any]) -> (Int, String, Data) { encode(v) }
    private static func json(_ v: [[String: Any]]) -> (Int, String, Data) { encode(v) }
    private static func encode(_ v: Any) -> (Int, String, Data) {
        (200, "application/json", (try? JSONSerialization.data(withJSONObject: v)) ?? Data("{}".utf8))
    }

    private static let threads: [[String: Any]] = [
        ["tid": "p1", "title": "Ana Lopez", "is_group": false, "last_at": ago(2), "unread": 2, "networks": ["apple"], "muted": false,
         "archived": false, "pinned_at": ago(9000), "avatar": "v1", "last_body": "See you at 7! The table is booked", "last_from_me": false,
         "last_service": "imessage", "last_has_attachment": false],
        ["tid": "c2", "title": "Ski Trip", "is_group": true, "last_at": ago(14), "unread": 0, "networks": ["whatsapp"], "muted": false,
         "archived": false, "pinned_at": ago(8000), "avatar": NSNull(), "last_body": "Who has the cabin key?", "last_from_me": false,
         "last_service": "whatsapp", "last_sender_name": "Ben Carter", "last_has_attachment": false],
        ["tid": "p3", "title": "Mom", "is_group": false, "last_at": ago(65), "unread": 1, "networks": ["apple", "whatsapp"], "muted": false,
         "archived": false, "pinned_at": NSNull(), "avatar": "v3", "last_body": "", "last_from_me": false, "last_service": "imessage",
         "last_has_attachment": true],
        ["tid": "p4", "title": "Cole Writer", "is_group": false, "last_at": ago(60 * 26), "unread": 0, "networks": ["whatsapp"], "muted": true,
         "archived": false, "pinned_at": NSNull(), "avatar": NSNull(), "last_body": "Sounds good, talk tomorrow", "last_from_me": true,
         "last_service": "whatsapp", "last_has_attachment": false],
        ["tid": "p5", "title": "+1 303-555-0102", "is_group": false, "last_at": ago(60 * 24 * 3), "unread": 0, "networks": ["apple"],
         "muted": false, "archived": false, "pinned_at": NSNull(), "avatar": NSNull(), "last_body": "Your package is out for delivery",
         "last_from_me": false, "last_service": "sms", "last_has_attachment": false],
        ["tid": "c6", "title": "Book Club", "is_group": true, "last_at": ago(60 * 24 * 9), "unread": 0, "networks": ["apple"], "muted": false,
         "archived": false, "pinned_at": NSNull(), "avatar": NSNull(), "last_body": "Next one: The Overstory", "last_from_me": true,
         "last_service": "imessage", "last_has_attachment": false],
    ]

    private static let ana: [[String: Any]] = [
        msg(101, false, "Are we still on for dinner tonight?", 60 * 25),
        msg(102, true, "Yes! Where do you want to go?", 60 * 24.9),
        msg(103, false, "How about the new ramen place? https://example.com/ramen", 60 * 24.8),
        msg(104, true, "Perfect \u{1F35C}", 60 * 24.7, reactions: [["emoji": "\u{2764}\u{FE0F}", "fromMe": false, "name": "Ana Lopez"]]),
        msg(105, false, "", 30, attachments: [["id": 9001, "mime": "image/jpeg", "filename": "IMG_2041.jpg", "size": 812_000, "width": 1200, "height": 900]]),
        msg(106, false, "Look at this view from the office", 29.5),
        msg(107, true, "Wow, gorgeous", 20, replyTo: (106, false, "Ana Lopez", "Look at this view from the office"), read: true),
        msg(108, false, "\u{1F602}\u{1F602}", 5),
        msg(109, false, "See you at 7! The table is booked", 2),
    ]

    private static let ski: [[String: Any]] = [
        msg(201, false, "Snow report says 30cm tonight", 60 * 3, sender: "Ben Carter", service: "whatsapp"),
        msg(202, false, "We should leave by 6", 60 * 2.9, sender: "Ben Carter", service: "whatsapp"),
        msg(203, true, "I'll drive, room for 3 more", 60 * 2, service: "whatsapp"),
        msg(204, false, "Count me in!", 60 * 1.5, sender: "Chloe Park", service: "whatsapp",
            reactions: [["emoji": "\u{1F44D}", "fromMe": true, "name": NSNull()]]),
        msg(205, false, "Who has the cabin key?", 14, sender: "Ben Carter", service: "whatsapp"),
    ]

    private static func msg(_ id: Int, _ fromMe: Bool, _ body: String, _ minutesAgo: Double, sender: String = "Ana Lopez",
                            service: String = "imessage", attachments: [[String: Any]] = [], reactions: [[String: Any]] = [],
                            replyTo: (Int, Bool, String, String)? = nil, read: Bool = false) -> [String: Any] {
        var m: [String: Any] = ["id": id, "conversation_id": service == "whatsapp" ? 20 : 10, "service": service, "from_me": fromMe,
                                "kind": "text", "body": body, "sent_at": ago(minutesAgo), "unsent": false, "status": "sent",
                                "sender_name": fromMe ? NSNull() : sender, "attachments": attachments, "reactions": reactions]
        if fromMe { m["delivered_at"] = ago(minutesAgo - 0.1) }
        if read { m["read_at"] = ago(minutesAgo - 1) }
        if let r = replyTo { m["reply_to_id"] = r.0; m["reply_to_from_me"] = r.1; m["reply_to_name"] = r.2; m["reply_to_body"] = r.3 }
        return m
    }

    private static func answer(path: String, query: String, method: String) -> (Int, String, Data) {
        let parts = path.split(separator: "/").map(String.init)  // ["api", "threads", "p1", "messages"]
        if method != "GET" {
            if path == "/api/compose" { return json(["ok": true, "tid": "p1"]) }
            if path.hasPrefix("/api/send-requests/") { return json(["status": "sent"]) }
            if path == "/api/push/devices" { return json(["ok": true, "enabled": false]) }
            if path == "/api/ai/ask" {
                return json(["answer": "You and Ana planned dinner at the new ramen place, and she booked the table for 7 [1]. "
                                + "She also asked if you were still on for tonight [2].",
                             "model": "@cf/meta/llama-3.3-70b-instruct-fp8-fast",
                             "sources": [meaningHit(1, n: 1), meaningHit(2, n: 2)] as [[String: Any]]])
            }
            if path.hasSuffix("/suggest-replies") {
                return json(["suggestions": ["See you there!", "Running 5 min late", "Can't wait \u{1F35C}"], "model": "@cf/openai/gpt-oss-120b"])
            }
            return json(["ok": true])
        }
        switch true {
        case path == "/api/threads":
            return json(query.contains("archived=1") ? [threads[5]] : Array(threads.prefix(5)))
        case path == "/api/threads/archived-summary":
            return json(["archivedCount": 1, "archivedUnread": 0])
        case parts.count == 3 && parts[1] == "threads":
            let tid = parts[2]
            let t = threads.first { ($0["tid"] as? String) == tid } ?? threads[0]
            let group = t["is_group"] as? Bool ?? false
            return json(["tid": tid, "isGroup": group, "title": t["title"]!, "avatar": t["avatar"]!, "archived": false,
                         "pinned": !(t["pinned_at"] is NSNull), "muted": t["muted"]!,
                         "conversations": [["id": group ? 20 : 10, "network": group ? "whatsapp" : "apple", "unread": 0,
                                            "lastService": group ? "whatsapp" : "imessage"]] as [[String: Any]],
                         "members": [] as [Any]])
        case parts.count == 4 && parts[1] == "threads" && parts[3] == "messages":
            if query.contains("before=") { return json([]) }
            return json(parts[2] == "c2" ? ski : parts[2] == "p1" ? ana : Array(ana.prefix(3)))  // oldest first, as the hub sends them
        case parts.count == 4 && parts[1] == "threads" && parts[3] == "scheduled":
            guard parts[2] == "p1" else { return json([]) }
            return json([["id": 1, "tid": "p1", "threadTitle": "Ana Lopez", "conversationId": 10, "service": "imessage",
                          "text": "Happy birthday! \u{1F382}", "sendAt": Fmt.iso(Date().addingTimeInterval(60 * 60 * 20)), "status": "scheduled"]])
        case path == "/api/status":
            return json(["bluebubbles": ["configured": true, "connected": true, "importing": false],
                         "whatsapp": ["configured": true, "loggedIn": true, "connected": true], "timeZone": "America/Denver"])
        case path == "/api/ai/status":
            return json(["enabled": true, "owner": "Harrison", "hubUsedToday": 1234, "usedToday": 1234, "remaining": 8766,
                         "limit": 10000, "account": ["usedToday": 1234] as [String: Any]])
        case path == "/api/ai/search":
            return json([meaningHit(1), meaningHit(2)])
        case path == "/api/reactions":
            return json(["apple": ["\u{2764}\u{FE0F}", "\u{1F44D}", "\u{1F44E}", "\u{1F602}", "\u{203C}\u{FE0F}", "\u{2753}"],
                         "whatsapp": ["\u{1F44D}", "\u{2764}\u{FE0F}", "\u{1F602}", "\u{1F62E}", "\u{1F622}", "\u{1F64F}"]])
        case path == "/api/send-requests":
            return json([["id": 7, "thread_title": "Cole Writer", "service": "whatsapp", "created_at": ago(3), "requested_by": "Claude",
                          "text": "Running 10 minutes late, sorry!", "status": "pending"]])
        case path == "/api/search":
            return json([["id": 103, "tid": "p1", "thread_title": "Ana Lopez", "sender_name": "Ana Lopez", "from_me": false,
                          "body": "How about the new ramen place?", "sent_at": ago(60 * 24.8), "service": "imessage"]])
        case path == "/api/contacts":
            return json([["personId": 1, "name": "Ana Lopez", "tid": "p1", "addresses": [["network": "apple", "address": "+13035550101"]]]])
        case path == "/api/compose/check":
            return json(["address": "+13035550199", "imessage": true, "sms": true, "whatsapp": false])
        case parts.count == 4 && parts[1] == "messages" && parts[3] == "link-preview":
            return json(["state": "ok", "url": "https://example.com/ramen", "host": "example.com", "title": "Ramen Ya - Fresh noodles daily",
                         "siteName": "Ramen Ya", "rest": "How about the new ramen place?",
                         "image": ["src": "/api/link-previews/103/image", "width": 1200, "height": 630] as [String: Any]])
        case path.hasPrefix("/api/avatars/"), path.hasPrefix("/api/attachments/"), path.hasPrefix("/api/link-previews/"):
            return (200, "image/png", picture(seed: path))
        default:
            return (404, "application/json", Data(#"{"error":"not found"}"#.utf8))
        }
    }

    private static func meaningHit(_ i: Int, n: Int? = nil) -> [String: Any] {
        var h: [String: Any] = ["chunkId": i, "tid": "p1", "threadTitle": "Ana Lopez", "isGroup": false, "messageId": i == 1 ? 109 : 101,
                                "firstSentAt": ago(i == 1 ? 2 : 60 * 25), "lastSentAt": ago(2), "score": 0.8,
                                "text": i == 1 ? "Ana: See you at 7! The table is booked" : "Ana: Are we still on for dinner tonight?\nMe: Yes! Where do you want to go?"]
        if let n { h["n"] = n }
        return h
    }

    /// A soft gradient picture, different for each path.
    private static func picture(seed: String) -> Data {
        let hue = CGFloat(abs(seed.hashValue % 360)) / 360
        let size = CGSize(width: 600, height: 450)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.12, saturation: 0.7, brightness: 0.7, alpha: 1).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
        return img.pngData() ?? Data()
    }
}
