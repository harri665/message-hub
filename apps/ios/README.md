# Message Hub for iPhone and iPad (`apps/ios`)

A native SwiftUI client for the message hub. It talks to the same hub API as the web and desktop apps and does the
same things as the desktop app, feature for feature (see [FEATURES.md](../../FEATURES.md)).

## Install

The app is built on GitHub's macOS runners by the *iOS app* workflow; nothing needs a Mac.

- **TestFlight** (recommended): needs an Apple Developer Program membership. Push a tag `ios-vX.Y.Z` and the workflow
  signs the build and uploads it to TestFlight; install TestFlight on the iPhone and accept the invite. Updates arrive
  the same way. Push notifications while the app is closed need this route.
- **Sideloading without a paid account**: every run attaches `MessageHub-unsigned.ipa` (artifact
  `MessageHub-unsigned-ipa`, and on a tag a GitHub release). AltStore or SideStore installs it with a free Apple ID;
  it has to be refreshed every 7 days, and Apple doesn't allow push notifications this way, so notifications only
  come while the app is open.

Then sign in with the hub's address (for example `https://messages.example.com`) and its password.

### One-time TestFlight setup

1. In the Apple Developer account, note the **Team ID** (Membership details).
2. In App Store Connect, create the app (**Apps > + > New App**) with the bundle ID `com.harrisonmartin.messagehub` (or
   your own; set it as the `IOS_BUNDLE_ID` secret).
3. In App Store Connect, **Users and Access > Integrations > App Store Connect API**, create a key with the
   **App Manager** role and download the `.p8`.
4. Add repository secrets: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the file's contents), and
   optionally `IOS_BUNDLE_ID`.
5. For push notifications, make an APNs key (**Certificates, Identifiers & Profiles > Keys > +**, tick Apple Push
   Notifications service) and give it to the hub: see the hub README's *Push notifications (iPhone app)*.

## What it does

Everything in the desktop app's [What it does](../desktop/README.md#what-it-does), with iPhone ways to do it:

- Press and hold a chat for Pin, Mute (8 hours, a week, always), Mark as Read and Archive; swipe right to pin or mark
  read, left to archive or mute. The Archived row at the top of the list opens the archived chats.
- Press and hold a message for its reactions (choosing yours again takes it away), Reply, Copy, Copy Link and its
  attachments.
- The **+** in the message box adds photos, files or a copied picture, and has **Send Later**. Press and hold the
  send arrow for Send Later too. With the box empty, the microphone records a voice message.
- Tap the chat's name for who is in it and which services it uses.
- Notifications: tap one to open the chat, or answer with **Reply** right from the notification. The app icon shows
  the unread count (muted and archived chats don't count). Notifications come through the hub's push when the hub
  has the `APNS_*` settings, and from the live feed while the app is open otherwise.
- The gear (top left) shows the hub's connection, today's AI use, notification state, **Hub Settings...** (opens the
  hub's web settings) and **Sign Out**.
- With a hardware keyboard: Return sends, Shift+Return is a new line, Cmd+N starts a new message.

## How it is built

| Path | What it is |
|---|---|
| `project.yml` | XcodeGen spec; CI runs `xcodegen generate` (the `.xcodeproj` isn't committed) |
| `Config/App.xcconfig` | Bundle ID, team, version; CI overrides these on the command line |
| `MessageHub/Core/HubClient.swift` | HTTP to the hub: session cookie by hand, JSON, downloads, multipart uploads, the live feed's request |
| `MessageHub/Core/AppModel.swift` | The desktop app's `Hub` class: inbox, search, live events, approvals, status, drafts, typing, push |
| `MessageHub/Core/ChatModel.swift` | The open chat: messages, paging, sending, files, reactions, scheduled messages |
| `MessageHub/Core/Formatting.swift`, `SearchAssist.swift` | Shared text rules, ported from `apps/desktop/src` |
| `MessageHub/Core/Media.swift` | Photo and file cache, decoding at display size |
| `MessageHub/Core/Notifications.swift` | Local and push notifications, Reply action, badge |
| `MessageHub/Core/DemoHub.swift` | A pretend hub for screenshots and UI tests (`-demo`) |
| `MessageHub/Views/` | The UI |
| `MessageHubTests/` | Unit tests for the shared rules and JSON decoding |
| `MessageHubUITests/` | Screenshots of the sign-in screen and the demo hub |

The emoji shortcode list is the desktop app's `apps/desktop/emoji/emoji-shortcodes.json`, bundled as it is
(`tools/gen-emoji.mjs` regenerates it).

## Building on a Mac

Not needed, but possible: `brew install xcodegen`, then in `apps/ios` run `xcodegen generate` and open
`MessageHub.xcodeproj`. Put your team in `Config/Local.xcconfig` (`DEVELOPMENT_TEAM = ABCDE12345`) to run it on a phone.
Launch with `-demo` to use the built-in sample chats instead of a hub.

## Releasing

Push a tag `ios-vX.Y.Z` (`git tag ios-v1.0.0 && git push origin ios-v1.0.0`). The workflow tests the app, uploads a
signed build to TestFlight when the secrets are set, and publishes the unsigned `.ipa` as a GitHub release.
