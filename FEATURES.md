# Features in each app

Message Hub has three clients: the **web** app (`apps/web`), the **desktop** app for Linux and Windows (`apps/desktop`),
and the **iOS** app for iPhone and iPad (`apps/ios`). They should do the same things. This table is the list of what
each one does, and CI checks it (`node tools/check-parity.mjs`, run by the *Parity* workflow).

Rules:

- Every user-facing feature has a row. A new feature adds a row in the same change.
- Each cell is `yes`, `no`, `n/a` or `planned`.
- **All three apps must match.** Where one app says `yes`, the others say `yes`, `n/a` or `planned`:
  - `n/a` means the feature can't exist there (window glass on a phone); the note says why.
  - `planned` is a known gap, listed by the check on every run until it is built.
  - `no` is only allowed when the note starts with `Only on <apps>:` and the reason (for example a phone's app
    icon badge). It is a deliberate difference, not a place to park work.
- **Every hub API route is called by every app**, unless `tools/parity.json` says why not. A new hub feature that
  one app never uses fails the check, which is how the AI features were once missed in the desktop and iOS apps.
- A pull request that changes one or two apps' code has to change the others too, or this file, or say
  `parity: n/a` in its description (for a fix that changes nothing a person can see).
- Run it yourself with `node tools/check-parity.mjs` (`--api` prints which app calls which hub route). The *Parity*
  workflow runs it on every push and pull request.

| Feature | Web | Desktop | iOS | Notes |
|---|---|---|---|---|
| Sign in with hub address and password | yes | yes | yes | iOS keeps the session in the Keychain |
| Inbox of merged iMessage / SMS / WhatsApp threads | yes | yes | yes | |
| Profile photos, initials fallback, group icon | yes | yes | yes | |
| Inbox and open chats cached on disk, shown at once | yes | yes | yes | |
| Inbox filters: All / Unread / iMessage / WhatsApp | yes | yes | yes | |
| Search people and messages, with `from:` `in:` `has:` `before:` `after:` `during:` `is:` `service:` | yes | yes | yes | |
| Search filter suggestions as you type | yes | yes | yes | |
| Open a search result at its message | yes | yes | yes | |
| Search by meaning (AI) | yes | yes | yes | All AI features need the hub's AI (Cloudflare Workers AI) and show only when it is on |
| Ask AI: an answer from your messages, with citations that open them | yes | yes | yes | |
| AI reply suggestions in the message box (fill the box, never send) | yes | yes | yes | |
| AI photo descriptions | yes | yes | yes | Web and desktop: hover caption; desktop and iOS: caption in the photo viewer |
| Search inside one conversation | yes | planned | planned | |
| Merged conversation view, separators, tails, group sender names | yes | yes | yes | |
| Load older messages when scrolling up | yes | yes | yes | |
| Delivered / Read / Sending / Not Delivered status | yes | yes | yes | |
| Jumbo emoji (1 to 3 emoji without a bubble) | yes | yes | yes | |
| Clickable links, shortened long links | yes | yes | yes | |
| Link preview cards | yes | yes | yes | |
| Photos at their real shape, stickers, GIF label | yes | yes | yes | |
| Photo viewer: zoom, step through the chat's photos, save, copy | yes | yes | yes | iOS: swipe, pinch, Share, Save to Photos, Copy |
| Open videos, voice messages and files | yes | yes | yes | iOS opens them in QuickLook |
| Send text | yes | yes | yes | |
| Choose the service when a person has several chats | yes | yes | yes | |
| Send files with previews before sending, caption with the last | yes | yes | yes | iOS: Photos, Files and Paste Picture |
| Paste a copied picture or files | yes | yes | yes | |
| Drop files on a chat | yes | yes | n/a | No drag and drop target on a phone |
| Voice messages | yes | yes | yes | |
| Replies | yes | yes | yes | |
| Reactions (iMessage tapbacks, WhatsApp emoji), take back by choosing again | yes | yes | yes | |
| Message menu: react, reply, copy, attachments | yes | yes | yes | iOS: press and hold |
| Copy Link from the message menu | yes | planned | yes | The desktop menu has Copy (the whole text) so far |
| Emoji shortcodes (`:smile:`) in the composer | yes | yes | yes | |
| Typing indicators, both ways | yes | yes | yes | |
| WhatsApp shows you online while the app is in front | yes | yes | yes | |
| Drafts per chat, shown as "Draft:" in the list | yes | yes | yes | |
| Scheduled messages: schedule, edit, send now, cancel, retry | yes | yes | yes | |
| Hub time zone shown when it differs | yes | yes | yes | |
| New conversation (contacts, numbers, emails, service check) | yes | yes | yes | |
| Pin chats | yes | yes | yes | |
| Mute chats (8 hours, 1 week, always) | yes | yes | yes | |
| Archive chats and the Archived list | yes | yes | yes | |
| Mark a chat as read without opening it | no | no | yes | Only on iOS: a swipe action and a notification action; desktop and web mark read on opening |
| Claude's send requests: approve, reject, failed ones kept | yes | yes | yes | |
| Connection status row | yes | yes | yes | |
| AI usage for today | yes | yes | yes | |
| Hub settings (BlueBubbles, WhatsApp linking, Claude tokens) | yes | yes | yes | Desktop and iOS open the web settings |
| Notifications for new messages, tap opens the chat | yes | yes | yes | |
| Muted and archived chats don't notify or count as unread | yes | yes | yes | |
| Notifications while the app is closed | planned | yes | yes | Desktop keeps running in the background; iOS uses push from the hub (APNS_* settings); web needs Web Push |
| Reply from the notification | planned | yes | yes | Desktop through MacShell's Dynamic Island; web needs Web Push |
| Unread count badge | no | no | yes | Only on iOS: the app icon badge; the desktop has no app icon count to set |
| Light and dark mode | yes | yes | yes | |
| Window glass | n/a | yes | n/a | A desktop window effect |
| MacShell theme and Dynamic Island | n/a | yes | n/a | Linux desktop only |
| Keyboard shortcuts | yes | yes | yes | iOS with a hardware keyboard: Return sends, Cmd+N new message |
| Automatic updates | yes | yes | yes | Web reloads, desktop uses Velopack, iOS updates through TestFlight |
