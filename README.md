# message-hub

Self-hosted web app that syncs iMessage, SMS and WhatsApp from my iPhone into one continuous inbox I can read and reply to from any browser.

- **iMessage / SMS** come through the macOS VM on Proxmox running Messages.app and BlueBubbles Server.
- **WhatsApp** comes through `services/wa-connector`, a linked-device client built on whatsmeow.
- **`apps/hub`** stores everything in Postgres, merges each person's iMessage and WhatsApp chats into one timeline, and serves the web app.
- **`apps/web`** is the React PWA: inbox, merged conversations, search, attachments, replies, WhatsApp pairing.
- **`apps/desktop`** is a native Linux client (C++ / Qt Quick) in the MacShell style, with notifications and a small background footprint. See [its README](apps/desktop/README.md).
- **`apps/ios`** is the native iPhone and iPad client (SwiftUI), feature for feature the same as the desktop app, with push notifications through the hub. See [its README](apps/ios/README.md) and [FEATURES.md](FEATURES.md).

## Profile photos

Threads show real photos in the web app and the desktop app, with initials as the fallback. A group shows its own icon. A person shows their iMessage contact photo (from the Mac's Contacts, via BlueBubbles) when they have one, and otherwise their WhatsApp profile photo. Photos are stored in Postgres (the `avatar` table, 256px WebP) and served only to signed-in clients at `/api/avatars/<thread id>?w=64|128|256&v=<version>`. The thread list carries the version (`avatar`), so a changed photo gets a new URL. Contacts are re-read hourly, iMessage group icons and WhatsApp photos are re-checked daily (WhatsApp also on photo-change events).

## Search

The search box in the sidebar (Ctrl+K) finds people and messages. Every word has to appear and words match as prefixes, so `pizz` finds "pizza". Put words in quotes to find them together (`"see you"`) and put a minus in front of a word to leave it out (`dinner -work`). The iMessage and WhatsApp filters also narrow the message results. Click a result to open the conversation at that message. Inside a conversation, **Search** in the header searches just that conversation.

Searches take Discord-style filters, with or without a space after the colon, and the box suggests them as you type (arrow keys pick, Enter or Tab completes):

| Filter | Meaning |
| --- | --- |
| `from: mom`, `from: "Cole Writer"`, `from: 3035550102`, `from: me` | Sender: a name, address or phone number, matched on every service. `me` (and any names in `SELF_NAMES`, e.g. `harrison,harri665`) means messages you sent. |
| `in: Ski Trip` | One conversation, by chat or person name (or its id, `p12`). |
| `has: image` / `video` / `audio` (`sound`) / `file` / `link` / `sticker` / `attachment` | Repeat to require several: `has: image has: link`. |
| `before: 2026-11-25`, `after: nov 25`, `during: 2026-11` | A day, a month, `yesterday`, `today`, `nov 25`, `11/25`. In the hub's `TIME_ZONE`. |
| `is: unread`, `is: reply`, `service: whatsapp` | Unread incoming messages, replies, one service (`imessage`, `sms`, `rcs`, `whatsapp`). |

Everything else is searched as words, and the words can be left out (`has: image in: Mom`). Unknown operators and values it can't read stay in the text. The MCP `search_messages` tool understands the same filters. There is no `mentions:` because mentions are not stored.

## Emoji shortcodes

In the composer (web and desktop), typing `:` and two letters (`:smi`) opens a list of matching emoji above the cursor. Arrow keys pick, Enter or Tab inserts, Esc closes, and a finished `:smile:` turns into the emoji straight away. It only starts at the beginning of the text or after a space, so `http://x:80` is left alone, and it does nothing inside backticks. The names are the ones GitHub, Discord and Slack use. The list comes from [emojibase-data](https://github.com/milesj/emojibase) (MIT, notice in `apps/web/src/emoji/LICENSE-emojibase.txt`), regenerated with `node tools/gen-emoji.mjs <path to node_modules/emojibase-data>` into both apps.

## Pinned chats

Right-click a chat in the list (web and desktop; press and hold on a touch screen) and choose **Pin** to keep it at the top of the list, or **Unpin**. Pinned chats come first in the order they were pinned, with a pin mark and a line under the last one. Pins are private to the hub: nothing is sent to the phone, iMessage or WhatsApp (the Mac's iMessage pins can't be read, so the hub keeps its own). A pin is a `pinned_at` timestamp on each chat of the thread (migration 011); a thread is pinned while any of its chats is, so a new WhatsApp chat with a pinned person doesn't unpin them. `POST /api/threads/:tid/pin` and `/unpin` set it and send a live `conversation-updated` event. `GET /api/threads` (the apps' inbox) lists pinned threads first and gives each thread's `pinned_at`; `GET /api/threads/:tid` gives `pinned`. Archiving a chat unpins it. Claude's tools list conversations newest first, pins or not.

Pinning single messages (1.2 and 1.3) is gone; migration 011 clears `message.pinned_at`, and the column stays only so an older hub can still start.

## The message menu

Right-click a message, or press and hold it on a touch screen, for a menu with the reactions its service can send (iMessage's six tapbacks, or a row of WhatsApp emoji; choosing your current one again takes it away), **Reply** and **Copy** (and, in the desktop app, its attachments; in the web app **Copy Link** when you held a link). The **React** and **Reply** buttons beside a message under the pointer stay.

## Scheduled messages

Write a message, then choose **Schedule** (web: the button beside Send, or right-click Send; desktop: the clock button in the message box, or right-click the send arrow) to send it later, for example "tomorrow at 9:00". The picker has quick times (Later today 18:00, Tomorrow 9:00, Monday 9:00) and a date and time. It works for iMessage, SMS and WhatsApp. Only text can be scheduled (not files or voice messages), and a scheduled message can be a reply. Scheduled messages show at the bottom of the chat as dimmed bubbles with a clock and "Sends tomorrow at 9:00 AM", with a menu to edit the text or time, send now or cancel; a "n scheduled" count shows in the chat header. A failed one stays there with its error and a Retry button.

The hub sends them (`apps/hub/src/scheduled.ts`), so they go out when every app, the phone and your computer are off. It sends through the same path as the apps' Send button (`sendText` in `outbox.ts`), so the Mac or the WhatsApp link has to be up at that time. Guarantees:

- **At most once.** Every pass claims due rows with one `UPDATE ... FOR UPDATE SKIP LOCKED` that flips them to `sending`, so two passes (or two hubs) never send the same message. A row stuck in `sending` for over 5 minutes (the hub died mid-send) is marked failed instead of retried, because nobody can know whether it went out.
- **Survives restarts.** Messages live in Postgres (migration 010, table `scheduled_message`). The scheduler runs every 15 seconds and 10 seconds after start-up. A message that came due while the hub was down is sent when it comes back if it is less than 24 hours late; later than that it is marked failed ("Missed ...") and never sent.
- **Failures are shown, not retried forever.** A send that clearly never reached the service (connection refused, BlueBubbles or the WhatsApp connector unreachable) is retried twice, after 1 and 5 minutes. Anything else, including a timeout (the message may have gone out), fails at once with the error shown. Retry, Edit and Discard are available on a failed message.
- **Time zones.** The API takes an absolute time (`sendAt`, ISO 8601 with an offset or Z). The apps show the picker in the device's own time zone and, when the hub's `TIME_ZONE` differs (`GET /api/status` returns it as `timeZone`), also show the time in the hub's zone.
- Up to 200 messages can wait at once, up to a year ahead and at most 4000 characters each.

API (all need a signed-in session; each change sends a live `scheduled` event with the thread id):

| Request | What it does |
|---|---|
| `POST /api/threads/:tid/scheduled` `{text, sendAt, conversationId?, replyTo?}` | Schedule a message (201). `sendAt` must be 5 seconds to a year ahead. `replyTo` is a message id in that conversation. |
| `GET /api/threads/:tid/scheduled` | Waiting, sending and failed messages of a thread, soonest first. |
| `GET /api/scheduled` | The same for every thread, with `threadTitle`. |
| `PATCH /api/scheduled/:id` `{text?, sendAt?}` | Change a message that is still scheduled (a failed one that gets a new `sendAt` is scheduled again). 409 if it was already sent or cancelled. |
| `DELETE /api/scheduled/:id` | Cancel a scheduled message, or dismiss a failed one. |
| `POST /api/scheduled/:id/send-now` | Send it now (also the retry for a failed one). |

Each item has `id, tid, threadTitle, conversationId, service, text, replyToId, sendAt, status` (`scheduled`, `sending`, `sent`, `failed`, `cancelled`), `error, attempts, retryAt, createdAt, sentAt, messageId`. There is deliberately no MCP tool for this: Claude can only ask to send through the approval queue (`request_send_message`), so it cannot queue messages that go out later without you. BlueBubbles has its own scheduled messages feature, but the hub does not use it, so scheduling works for WhatsApp too and does not depend on the Mac.

## Archived chats

**Archive** (web: the header button or right-click a chat; desktop: right-click a chat) moves a chat out of the list into an **Archived (n)** row at the top of the list, which opens the archived chats with a way back. `POST /api/threads/:tid/archive` and `/unarchive` apply to every chat merged into the thread (a person's iMessage and WhatsApp chats together). A thread counts as archived only when all its chats are, and a new message does not un-archive it (like WhatsApp's "keep chats archived"). `GET /api/threads?archived=1` lists archived threads; the normal list is unchanged apart from an `archived` flag, and its `x-archived-count` / `x-archived-unread` headers (also `GET /api/threads/archived-summary` as `archivedCount` and `archivedUnread`) feed the Archived row. Archived threads add nothing to unread counts and badges and never notify (the live `message` preview carries `archived`, like `muted`). Search still finds messages in archived chats. A live `conversation-updated` event refreshes other clients. No migration was needed: it uses the `conversation.archived` column.

WhatsApp: archive state is private to the account and syncs both ways, like mute. Archiving in the hub sends an archive change to the account through the connector (`POST /archive` builds `appstate.BuildArchive` with the chat's last message, then `SendAppState`), so the phone matches; if WhatsApp refuses, nothing changes and the app shows the error. Archiving or unarchiving on the phone reaches the hub as a whatsmeow `events.Archive` (the connector turns it into a hub event, including the ones from the full app-state sync after linking), and the hub also re-reads whatsmeow's stored archive flags every minute as a safety net. Chats WhatsApp has no stored setting for keep the hub's state. iMessage has no archive the Mac can read or change, so those chats are archived in Message Hub only (BlueBubbles' own `isArchived` is ignored).

## Claude (MCP)

The hub is also an MCP server, so Claude can search and read your messages. Claude can also ask to send a message, but it can never send one itself: every request waits in Message Hub until you choose **Send** or **Don't send**, and the hub only sends after that click. Requests expire after 24 hours, and at most 10 can wait at once.

1. In the web app, open **Settings**, then **Claude**, and click **Create access token**.
2. Copy the Claude Code command it shows and run it. It looks like:
   `claude mcp add --transport http --scope user messages https://<your-address>/mcp --header "Authorization: Bearer mh_..."`
3. For a claude.ai custom connector, use the connector URL instead (`https://<your-address>/mcp/mh_...`). The hub has to be reachable over HTTPS for that.

Tools: `search_messages`, `list_conversations` and `read_conversation` read your messages. `request_send_message` queues a message for your approval (nothing is sent yet), and `get_send_request` and `list_send_requests` show what you decided. Approving is only possible from the signed-in web app, never with an MCP token. Set `TIME_ZONE` in `.env` so Claude sees message times in your time zone. Revoke a token in Settings at any time.

## AI features

Optional, and free within Cloudflare Workers AI's daily allowance of 10,000 Neurons (reset at 00:00 UTC). Message text and photos are sent to Cloudflare to be processed. To turn them on, create a Cloudflare API token with the Workers AI Read and Edit permissions and set `CF_ACCOUNT_ID` and `CF_API_TOKEN` in the stack's environment. Settings, then **AI features**, shows how much of today's allowance is used and how far the background work has got.

- **Photo descriptions.** Every image attachment gets a sentence or two from a vision model (stickers and tiny images are skipped). They become the photo's alt text and tooltip, and both kinds of search work on them as plain text: the word search (and Claude's `search_messages`) matches a photo by the words in its description, showing the description as the snippet, and search by meaning includes it. Claude's `read_conversation` shows them too, so nothing that searches ever has to look at the image itself. Gemma 4 describes new photos (last 3 days) within seconds, for about 5 Neurons each. Older photos are the backlog, worked through only while less than 70% of the day's allowance is used. Describing an old photo downloads it from the Mac or WhatsApp onto the attachments volume, like opening it would.
- **Search by meaning.** Messages are grouped into short stretches of conversation (a new one starts after a 30-minute pause), embedded with bge-m3 and stored in Postgres with pgvector. A chat's newest messages are indexed once the conversation has paused for 30 minutes. In the web app, a search of 3 or more characters also shows a **By meaning** section, and date filters (`after:`, `before:`, `during:`) apply to it. Claude gets the same search as the `search_by_meaning` MCP tool.
- **Ask AI.** In the By meaning section, **Ask AI** answers the search as a question from the best matching stretches, with numbered citations that open the conversation there. It uses Llama 3.3 70B, or Gemma 4 when that is unavailable.
- **Suggest.** In a conversation, **Suggest** writes three replies in your style with gpt-oss-120b. Clicking one only puts it in the message box; nothing is sent until you press Send.

**Several hubs, one Cloudflare account.** Hubs that use the same Cloudflare account (one per person, each with its own Mac, password and address) share its one daily allowance. Give the token the "Account Analytics: Read" permission as well: each hub then reads the whole account's Neurons for the day from Cloudflare's GraphQL Analytics API every couple of minutes, and budgets against that total, so together the hubs stay inside the free 10,000. Settings (web) and the gear menu (desktop) show how much this hub's owner used today and how much the account has left. The owner's name comes from `HUB_OWNER`, or the first `SELF_NAMES` entry. Without the permission, each hub only knows its own use, and Settings says so.

Spending order: answers and suggestions may use the whole allowance, but switch to the cheaper Gemma 4 once 80% is used. New photos and messages stop at 90%, and the backlog at 70%. The hub counts Neurons from the token usage Cloudflare reports (`ai_usage` table) and stops for the day if Cloudflare says the allowance is gone. A model that is unavailable (paid-only, retired or busy) is skipped for the next one in its list. Models can be changed with `AI_MODEL_ANSWER`, `AI_MODEL_REPLY`, `AI_MODEL_VISION` and `AI_MODEL_FALLBACK`, and `AI_DAILY_NEURONS` lowers the daily limit.

The database image is `postgres:17-alpine` with pgvector built in (`services/db/Dockerfile`), so the existing data directory carries over. Migration 012 adds the `vector` extension, the `search_chunk` table, `message.search_chunk_id`, the attachment description columns and `ai_usage`. The code is in `apps/hub/src/ai/`.

## Push notifications (iPhone app)

The iPhone app (`apps/ios`) gets notifications for new messages through Apple's push service, so they arrive while the app is closed. The hub sends them itself, straight to Apple: nothing else is in between. Without the settings below the app still works, but it only notifies while it is open (from the live feed), like the web app.

To turn push on, you need a paid Apple Developer account:

1. In the Apple Developer site, open **Certificates, Identifiers & Profiles > Keys**, add a key with **Apple Push Notifications service (APNs)** turned on, and download the `.p8` file (Apple only lets you download it once). Note the **Key ID** shown for it and your **Team ID** (top right of the page, or Membership details).
2. Set these in the stack's environment and redeploy:
   - `APNS_KEY`: the contents of the `.p8` file. Newlines can be written as `\n` on one line. Or set `APNS_KEY_FILE` to the path of the file inside the hub container (mount it as a volume).
   - `APNS_KEY_ID`: the Key ID.
   - `APNS_TEAM_ID`: the Team ID.
   - `APNS_TOPIC`: the app's bundle id (for example `com.harrisonmartin.messagehub`). Optional: without it, the bundle id each phone registered with is used.
3. Open the iPhone app (or sign in again) and allow notifications. It registers its device token with the hub.

One key works for every hub and for both debug builds (APNs sandbox) and TestFlight / App Store builds (production); each phone tells the hub which one it is. The hub pushes every new incoming message, but not ones in muted or archived chats, and never your own. The title and text are the ones the desktop app shows ("Ana", or "Ana in Ski Trip"; "Sent an attachment" for a photo with no words), the app icon badge is the unread count of chats that aren't muted or archived, and the notification is grouped with its chat. Tapping it opens the chat, and **Reply** answers from the notification. A phone Apple reports as gone (the app was deleted) is removed; other errors are kept per device in `push_device.last_error`.

API (all need a signed-in session):

| Request | What it does |
|---|---|
| `POST /api/push/devices` `{token, environment, platform?, bundleId?}` | Register a phone or update it. `token` is the hex APNs device token, `environment` is `sandbox` or `production`. Answers `{ok, enabled}`; `enabled` says whether the hub has APNs settings. |
| `DELETE /api/push/devices/:token` | Forget a phone (the app does this when you sign out). |
| `GET /api/push/status` | `{enabled, devices}`. |

The code is in `apps/hub/src/push.ts` (HTTP/2 to Apple with a token signed by the `.p8` key, no extra dependencies) and migration 013 adds the `push_device` table.

Runs as a Portainer stack on TrueNAS and redeploys on every push to `main`.

- [SETUP.md](SETUP.md): getting the Mac VM, the stack and WhatsApp running
- [PLAN.md](PLAN.md): design and roadmap
