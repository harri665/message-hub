import Foundation

// The hub's JSON, as the desktop and web apps read it. Rows from SQL use snake_case and the hand-built objects use
// camelCase; the decoder converts snake_case keys, which leaves camelCase ones as they are, so one decoder reads both.
// Every field the hub might leave out or send as null is optional.

enum JSONCoding {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
}

/// A row of GET /api/threads: one person (all their 1:1 chats on every service) or one group.
struct ThreadRow: Codable, Identifiable, Hashable, Sendable {
    var tid: String
    var title: String?
    var isGroup: Bool?
    var lastAt: String?
    var unread: Int?
    var networks: [String]?
    var muted: Bool?
    var mutedUntil: String?
    var archived: Bool?
    var pinnedAt: String?
    var avatar: String?
    var lastBody: String?
    var lastFromMe: Bool?
    var lastService: String?
    var lastKind: String?
    var lastUnsent: Bool?
    var lastHasAttachment: Bool?
    var lastSenderName: String?

    var id: String { tid }
    var pinned: Bool { !(pinnedAt ?? "").isEmpty }
    var group: Bool { isGroup ?? false }
    var unreadCount: Int { unread ?? 0 }
    var isMuted: Bool { muted ?? false }
    var service: String { (lastService ?? "").isEmpty ? "imessage" : lastService! }
    var displayTitle: String { (title ?? "").isEmpty ? "Unknown" : title! }
}

struct Attachment: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var mime: String?
    var filename: String?
    var size: Int64?
    var width: Int?
    var height: Int?
    var description: String?

    var isImage: Bool { (mime ?? "").hasPrefix("image/") }
    var isVideo: Bool { (mime ?? "").hasPrefix("video/") }
    var isAudio: Bool { (mime ?? "").hasPrefix("audio/") }
    var isGIF: Bool { mime == "image/gif" }
    /// Small WebP pictures are stickers: shown small and frameless (same rule as the desktop app).
    func isSticker(knownSize: CGSize? = nil) -> Bool {
        guard mime == "image/webp" else { return false }
        let w = CGFloat(width ?? 0), h = CGFloat(height ?? 0)
        let s = (w > 0 && h > 0) ? CGSize(width: w, height: h) : (knownSize ?? .zero)
        return s.width > 0 && max(s.width, s.height) <= 512
    }
    var displayName: String { (filename ?? "").isEmpty ? "Attachment" : filename! }
}

struct Reaction: Codable, Hashable, Sendable {
    var emoji: String
    var fromMe: Bool?
    var name: String?
}

/// A row of GET /api/threads/:tid/messages.
struct Message: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var conversationId: Int64?
    var service: String?
    var fromMe: Bool?
    var kind: String?
    var body: String?
    var sentAt: String?
    var deliveredAt: String?
    var readAt: String?
    var editedAt: String?
    var unsent: Bool?
    var status: String?
    var senderPersonId: Int64?
    var senderName: String?
    var attachments: [Attachment]?
    var reactions: [Reaction]?
    var replyToId: Int64?
    var replyToBody: String?
    var replyToFromMe: Bool?
    var replyToName: String?

    var mine: Bool { fromMe ?? false }
}

struct Conversation: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var network: String?
    var title: String?
    var lastMessageAt: String?
    var unread: Int?
    var lastService: String?
}

struct Member: Codable, Hashable, Sendable {
    var id: Int64?
    var network: String?
    var address: String?
    var name: String?
}

/// GET /api/threads/:tid
struct ThreadDetail: Codable, Hashable, Sendable {
    var tid: String
    var isGroup: Bool?
    var avatar: String?
    var archived: Bool?
    var pinned: Bool?
    var muted: Bool?
    var title: String?
    var conversations: [Conversation]?
    var members: [Member]?
}

/// GET /api/threads/:tid/scheduled and /api/scheduled (camelCase on the hub).
struct ScheduledMessage: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var tid: String?
    var threadTitle: String?
    var conversationId: Int64?
    var service: String?
    var text: String?
    var replyToId: Int64?
    var sendAt: String?
    var status: String?
    var error: String?
    var attempts: Int?
    var retryAt: String?
    var createdAt: String?
    var sentAt: String?
    var messageId: Int64?

    var sendDate: Date? { Fmt.parse(sendAt) }
    /// Still scheduled, but a send failed once and the hub will retry it.
    var retrying: Bool { status == "scheduled" && !(error ?? "").isEmpty }
}

/// GET /api/send-requests: messages Claude asked to send, waiting for approval.
struct SendRequest: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var threadTitle: String?
    var service: String?
    var createdAt: String?
    var requestedBy: String?
    var text: String?
    var replyToMessageId: Int64?
    var replyToFromMe: Bool?
    var replyToBody: String?
    var error: String?
    var status: String?
}

struct SendDecision: Codable, Sendable {
    var status: String?
    var error: String?
}

/// GET /api/search
struct SearchHit: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var tid: String?
    var threadTitle: String?
    var senderName: String?
    var fromMe: Bool?
    var body: String?
    var sentAt: String?
    var service: String?
    var conversationId: Int64?
}

/// GET /api/status
struct HubStatus: Codable, Sendable {
    struct BlueBubbles: Codable, Sendable { var configured: Bool?; var connected: Bool?; var importing: Bool? }
    struct WhatsApp: Codable, Sendable { var configured: Bool?; var loggedIn: Bool?; var connected: Bool? }
    var bluebubbles: BlueBubbles?
    var whatsapp: WhatsApp?
    var timeZone: String?
}

/// GET /api/ai/status (hubs without AI features answer 404, or enabled: false).
struct AIStatus: Codable, Sendable {
    struct Account: Codable, Sendable { var usedToday: Int? }
    var enabled: Bool?
    var owner: String?
    var hubUsedToday: Int?
    var remaining: Int?
    var limit: Int?
    var account: Account?
}

struct ArchivedSummary: Codable, Sendable {
    var archivedCount: Int?
    var archivedUnread: Int?
}

/// GET /api/contacts (camelCase on the hub).
struct ContactMatch: Codable, Identifiable, Hashable, Sendable {
    struct Address: Codable, Hashable, Sendable { var network: String?; var address: String }
    var personId: Int64
    var name: String?
    var tid: String?
    var addresses: [Address]?
    var id: Int64 { personId }
}

/// GET /api/compose/check: which services reach an address (whatsapp is null when it could not be checked).
struct AddressCheck: Codable, Hashable, Sendable {
    var address: String
    var imessage: Bool?
    var sms: Bool?
    var whatsapp: Bool?
}

struct ComposeResult: Codable, Sendable { var ok: Bool?; var tid: String? }

/// GET /api/messages/:id/link-preview
struct LinkPreview: Codable, Hashable, Sendable {
    struct Image: Codable, Hashable, Sendable { var src: String; var width: Int?; var height: Int? }
    var state: String?
    var url: String?
    var host: String?
    var title: String?
    var siteName: String?
    var rest: String?
    var image: Image?
    var icon: String?

    /// "ok" when there is a card to show; "none" or "error" leave the message as plain text.
    var isReady: Bool { state == "ok" }
    var cardTitle: String { [title, siteName, host].compactMap { $0 }.first { !$0.isEmpty } ?? "" }
    var cardSite: String { [host, siteName].compactMap { $0 }.first { !$0.isEmpty } ?? "" }
}

/// GET /api/reactions: the emoji each network can send.
struct ReactionSets: Codable, Sendable {
    var apple: [String]?
    var whatsapp: [String]?
}

// MARK: AI (the hub's Cloudflare Workers AI features; apps/hub/src/ai)

/// GET /api/ai/search: a few consecutive messages that match by meaning. Also an Ask AI source (with its number n).
struct MeaningHit: Codable, Identifiable, Hashable, Sendable {
    var chunkId: Int64
    var tid: String
    var threadTitle: String?
    var isGroup: Bool?
    var messageId: Int64?
    var firstSentAt: String?
    var lastSentAt: String?
    var text: String?
    var score: Double?
    var n: Int?

    var id: Int64 { chunkId }
    /// The first three lines joined with " · ", at most 220 characters (as the web app shows it).
    var snippet: String {
        let s = (text ?? "").split(separator: "\n", omittingEmptySubsequences: false).prefix(3).joined(separator: " \u{00B7} ")
        return s.count > 220 ? String(s.prefix(220)) + "\u{2026}" : s
    }
}

/// POST /api/ai/ask: an answer with [1] [2] citations that refer to sources[].n.
struct AIAnswer: Codable, Hashable, Sendable {
    var answer: String
    var sources: [MeaningHit]
    var model: String?
}

/// POST /api/threads/:tid/suggest-replies
struct ReplySuggestions: Codable, Sendable {
    var suggestions: [String]
    var model: String?
}
