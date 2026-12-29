# Messages for Linux and Windows (`apps/desktop`)

A native desktop client for the message hub, written in C++ and Qt Quick. It talks to the same hub API as the web app
and uses the MacShell look, on Linux and on Windows alike.

## Install

Download the latest **Messages** release from the repository's
[Releases](https://github.com/harri665/message-hub/releases) (tags `desktop-v…`):

- **Windows**: run `MessageHub-win-Setup.exe`. It installs for your user only (no admin prompt) and starts Messages at
  sign-in so notifications keep coming. The installer isn't signed yet, so the first time Windows shows *Windows
  protected your PC*: choose **More info**, then **Run anyway**. Updates after that install quietly.
- **Linux**: download `MessageHub.AppImage`, put it somewhere permanent (for example `~/Applications`), make it
  executable and run it. It adds its own *Messages* launcher entry. For notifications after login, start it in the
  background with your session, e.g. in Hyprland: `hl.exec_cmd("~/Applications/MessageHub.AppImage --background")`.

Then sign in with the hub's address (for example `https://messages.example.com`) and its password. Each person uses
their own hub's address. To build from source instead, see [Build from source](#build-from-source).

## Updates

The installed app updates itself from the GitHub releases, the same way on Windows and Linux (Velopack): it checks a
minute after starting and then every six hours, downloads in the background, and installs the update the next time you
close the window (it comes back in the background, already updated). An update that is ready shows a dot on the gear;
the gear menu shows the version, and **Restart to Update** installs it right away. **Check for Updates** checks now.
A build from source doesn't update itself.

## Linux and Windows

One codebase: all of the QML and the hub client are shared, and everything that differs between the systems sits in
`src/platform_linux.cpp` and `src/platform_windows.cpp` behind `src/platform.h`. The QML never checks which system it
runs on. Both apps are built from the same commit and released together under one version.

| | Linux | Windows |
|---|---|---|
| Look (MacShell style, Open Runde font) | yes | yes, identical |
| Window buttons | macOS traffic lights, top-left | Windows 11 minimize / maximize / close, top-right (Snap Layouts on the maximize button); the settings gear moves to the top-left |
| Dark / light | MacShell's setting, else the desktop's | Windows' setting |
| Accent colour, 24-hour clock | from MacShell | macOS blue, 12-hour |
| Notifications, click to open the chat | desktop notifications (D-Bus), with the sender's photo, *Mark as Read*, and a reply box where the desktop has one (KDE Plasma, for example) | Windows notifications from the tray icon |
| File picker | the desktop's (XDG portal) | Windows' file dialog |
| Window glass | Hyprland + hyprglass (MacShell) | Windows 11 acrylic (22H2 and later) |
| *Automatic* glass means | on while MacShell uses Liquid Glass | on while Windows' transparency effects are on |
| Rounded window corners | drawn by the app (12 px) | Windows 11's own (8 px) |
| While the window is closed | keeps running, ~12 MB (restarts itself small) | keeps running in the tray (Open / Quit) |
| Start at login | your compositor's config | set by the installer |
| MacShell's Dynamic Island | yes | no (no MacShell) |
| Automatic updates | AppImage | installer |

New features go into the shared code; something that can only exist on one system gets a row here.

## What it does

- Inbox, merged iMessage / SMS / WhatsApp conversations, photos and files, replies, tapbacks, search.
- **Photo viewer**: clicking a photo opens it large inside the app (the full-resolution file, with the chat's small copy
  showing meanwhile). Esc or a click on the dim area closes it; **Left**/**Right** (or the arrows) step through the chat's
  other photos; the wheel or a pinch zooms, dragging pans, double-click toggles fit and 100%; the top bar has *Open in
  default app*, *Save As* (the system's save dialog) and *Copy image*. Videos and other files open in the system's app.
- **New conversations**: the **+** beside the gear (or **Ctrl+N**) opens New Message: pick people from your contacts or
  type numbers and emails, choose iMessage, SMS or WhatsApp (the hub checks which ones can reach them), and send the
  first message. If you already have a chat with that person, it offers to open it.
- Sending text and files, choosing the service when a person has more than one chat. Files from the **+** button
  (the desktop's file picker), dropped on a chat, or pasted with **Ctrl+V** (a copied picture or copied files) wait in
  the message box with previews until you press Send; the text goes with the last one as its caption.
- **Voice messages**: with the box empty, the microphone button records (Esc or Cancel throws it away, the arrow sends
  it). The hub turns the recording into an iMessage audio message or a WhatsApp voice note. Windows records with the
  system's default microphone (it must be allowed for desktop apps under *Privacy & security > Microphone*); Linux uses
  `pw-record`, `parecord` or `arecord`, whichever is installed.
- **Message menu**: right-click a message for its reactions (iMessage's tapbacks or a row of WhatsApp emoji; choosing
  yours again takes it away), Reply, Copy and its attachments. **React** and **Reply** also show beside the message
  under the pointer.
- **Typing**: three dots at the bottom of the chat while someone types (with their name in groups, or *recording
  audio*), and *typing...* in the list. The app sends your own typing indicator too. WhatsApp shows you online
  only while you type in a WhatsApp chat, not for having the app open; in return, WhatsApp passes on other people's
  typing only during that time (iMessage is not affected).
- **Drafts**: text you haven't sent stays in each chat's box when you switch chats or quit, and the list shows it as
  *Draft:*.
- Live updates over the hub's WebSocket and desktop notifications for new messages. Clicking one opens the chat.
- **Muted chats stay quiet**: right-click a chat to mute it for 8 hours, a week or always (or to unmute it). Muted chats
  (also WhatsApp chats muted on the phone, or chats muted in the web app) show a crossed-out bell and a grey unread dot, send no notifications, don't pop up in the Dynamic Island,
  and don't add to the unread count.
- **Claude's send requests**: messages Claude asked to send through the hub's connector wait for you. A blue bar under
  the search field ("Claude wants to send 2 messages") opens a list with who each is for, the service, the text, what it
  replies to and who asked; **Send** sends it, **Don't send** drops it. A request the hub could not send stays listed with
  its error until dismissed. The list refreshes on the live event, on sign-in and every minute.
- **Connection status**: a quiet row under the filters says "Importing your iMessage history..." or what is wrong
  ("iMessage is not connected", "WhatsApp is offline", ...), checked every 30 seconds and when the live feed
  reconnects. Click it to open the hub's settings in the browser. The gear menu has **Hub Settings...** too, where BlueBubbles,
  WhatsApp linking and Claude connector tokens are set up.
- **Inbox filters**: All / Unread / iMessage / WhatsApp under the search field, like the web app's.
- **Pinned chats**: right-click a chat and choose Pin (or Unpin). Pinned chats stay at the top of the list in the order
  you pinned them, with a small pin and a line under the last one, whatever arrives in other chats. Pins live in the
  hub, so the web app shows the same ones, and nothing is sent to the phone or to WhatsApp. Archiving a chat unpins it.
- **Archived chats**: right-click a chat and choose Archive. An Archived row at the top of the list (with its count)
  opens the archived chats, with a back arrow to return; right-click there to Unarchive. Archived chats don't add to the
  unread count, send no notifications and don't show in the Dynamic Island, and a new message does not bring a chat
  back. Archiving also archives the chat in WhatsApp on the phone (see the hub's notes), and archiving there archives
  it here.
- **Scheduled messages**: the clock button in the message box (or right-click the send arrow) opens a picker with quick
  times and a month and time chooser; the hub sends the message at that time, even with the app closed. Scheduled
  messages show under the chat as dimmed bubbles (click one to edit, send now or cancel), failed ones show their error
  with Try Again. See the hub README's Scheduled messages.
- **Follows MacShell's theme while it runs**: dark/light mode, accent colour, the Open Runde font and the 24-hour
  clock are read from `~/.config/macdock/settings.json` and `~/.config/macbar/settings.json`. The window, window buttons and
  colours match MacShell's own app windows. Without MacShell it follows the desktop's dark/light setting.
- **Unread messages**: opening a chat shows a line above the first new message, and an *unread* button jumps to it when
  it is further up. While you are scrolled up, a button at the bottom counts what has come in and jumps to the latest.
  Right-click a chat for **Mark as Unread** (only in the hub: the phone and WhatsApp aren't told; needs a hub with
  `POST /api/threads/:tid/unread`).
- **Unsent messages are kept**: a message that fails stays in its chat with *Click to Try Again*, also after switching
  chats or restarting, and the list says *Not sent:*. Messages and files in one chat go out one at a time, in order.
- **Conversation details** (the **i** at the top right, or **Ctrl+I**): the people (click one to copy the address),
  mute, pin, archive, and every photo, video, link and file shared in the chat; a date there shows the message.
- **Their time**: set someone's time zone in the details, and the chat header shows what time it is for them ("3:41 AM
  there (tomorrow)"). The hub keeps it, so the web app shows it too. Needs a hub with `/api/time-zones`.
- **Finding things**: clicking a search result or the quote in a reply shows that message in its chat; the magnifying
  glass above a chat (or **Ctrl+Shift+F**) searches only that chat.
- **Emoji picker**: the smiley in the message box (or **Ctrl+E**), with search and the ones you used lately first.
- WhatsApp's `*bold*`, `_italic_` and `~strikethrough~` show as such, and email addresses are links.
- **Archive can be undone**, pin included, from the confirmation at the bottom.
- **Scheduled messages of all chats** are listed under *Scheduled* at the top of the list.
- **Window**: it opens at the size it had last time, and every edge and corner resizes it. Lists have a thin scrollbar
  that appears while scrolling and can be dragged. Menus work with the arrow keys, Enter and Esc. Chats show how many
  messages are unread, and pointing at a message shows when it was sent.
- **Notifications on Linux** go away when the chat is read on another device. A reply typed into one that can't be sent
  is kept as that chat's draft.
- **AI** (when the hub has it [set up](../../README.md#ai-features)): a search also shows messages that match **by
  meaning**, and **Ask AI** answers it with links to the messages it used. The star beside the message box suggests three
  replies, which only fill the box. The photo viewer shows what the hub's AI saw in a photo.
- **Preferences** (gear menu, or **Ctrl+,**): light, dark or automatic, the size of message text, window glass, and
  whether Enter sends or starts a new line. **Ctrl+/** lists the keyboard shortcuts.
- **Liquid Glass, optional**: see [Glass](#glass).

## Glass

*Preferences* in the gear menu sets *Window glass* to **Automatic** (the default), **On** or **Off**. The choice
is saved in `~/.config/message-hub/config.json` (on Windows `%LOCALAPPDATA%\message-hub\config.json`; `"glass": "on"`
/ `"off"`; no key means automatic), and `message-hub --glass on|off|auto` sets it from the command line, also for the
instance that is already running.

- **Automatic** follows MacShell: glass is on while MacShell uses its Liquid Glass style (`barStyle` is `liquid`, or
  `compositorGlass` is on, in `~/.config/macbar/settings.json`), and changes with it live. Without MacShell it follows
  the system: on Windows 11 (22H2 or later) glass is on while *Settings > Personalization > Colors > Transparency
  effects* is on, and follows that switch live. On Windows 10 and Windows 11 21H2, which have no window glass for
  apps, and on Linux without MacShell, Automatic means off. Preferences shows what Automatic currently gives.
- **On**: the window's surfaces become tints over the glass. The sidebar is the glassiest, the conversation pane is
  denser so long chats stay easy to read, and bubbles, photos and the composer's text field stay solid. The edges of
  the window, the search field and the text field catch the light like the rim of a pane of glass (brightest at the
  top left, fainter at the bottom right; `shaders/glassrim.frag`). How much shows through follows MacShell's
  *glassOpacity* and how bright the rim is follows *glassRim* (without MacShell, their defaults).
- **Off** is the plain opaque window, with no extra work for the app or the compositor.

The glass itself is drawn by the system, never by the app: the app only tints it, so nothing is blurred or sampled on
the app's side and the colours behind the window stay neutral.

**Windows 11** draws an acrylic backdrop (`DWMWA_SYSTEMBACKDROP_TYPE`) behind the window: the windows and wallpaper
behind it, blurred and saturated, light or dark to match the app. It stays while another window has the focus, as
glass does on macOS (Windows would normally swap it for a flat colour then). Qt turns a frameless window with an alpha
channel into a layered window, and Windows draws neither backdrops nor rounded corners for those, which is why the
glass never showed before: on Windows 11 the app's window is now an ordinary resizable window whose frame is all
client area (`src/platform_windows.cpp`), so it gets Windows 11's own rounded corners in both modes and the backdrop
with glass on. If *Transparency effects* is off (or energy saver turns it off) while glass is on, Windows shows a flat
colour instead of the backdrop.

On Hyprland with the hyprglass plugin (MacShell's setup), window glass is
opt-in per window: while glass is on, the app tags its own window `hyprglass_enabled` (and `hyprglass_theme_light` or
`hyprglass_theme_dark` to match) over Hyprland's IPC socket, and takes the tags off when glass is turned off. Which
glass it gets is up to the Hyprland config; MacShell's uses the frosted Liquid Glass of its assistant panel:

```lua
-- inside the `if hl.plugin.hyprglass then` block of hyprland.lua
hl.window_rule({ name = "msgglass", match = { class = "^(message-hub)$" }, tag = "+hyprglass_preset_macshell_liquid_frost" })
```

Without that rule the window gets hyprglass's default window glass. On other compositors, glass on just makes the
window translucent (with whatever blur the compositor puts behind translucent windows).

## MacShell's Dynamic Island

With MacShell's Dynamic Island turned on, messages also show in the island:

- A new message briefly opens the island: sender, text and a **Reply** button. Clicking the banner opens the chat here.
- Chats with new messages take a slot in the island (with a count) until you've looked at them. Older unread mail
  doesn't count.
- Hovering that slot, or `qs -c MacShell ipc call island messages`, opens a card with the recent chats. Click one to
  type a reply right in the island (Enter sends, Esc cancels). The arrow (or a double-click) opens it in this app.
- Nothing pops up while the Messages window is focused or MacShell's Do Not Disturb is on.

The island talks to this app over its local socket (it sends `island`, then gets JSON lines; see
`App::addIslandClient` in `src/main.cpp`), so it uses the app's session and live feed and needs no login of its own.
If the app isn't running when MacShell starts, the island starts it in the background once. While the island is
connected, the app sends no desktop notifications of its own, so each message is announced once.
The island side lives in MacShell's `DynamicIsland.qml` (marked `[msgisland]`).

## Fast and small by design

- The QML is compiled to C++ at build time, and the UI uses only core Qt Quick items (no Controls style). Clicking the
  icon shows the window in about 0.1 s.
- The inbox and the latest page of each chat you open are cached on disk, so they appear at once. The hub's own reply
  replaces them when it arrives.
- Photos are downloaded once into `~/.cache/message-hub` and decoded on a worker thread at the size they are shown,
  never at full resolution. In a chat they are drawn at their real shape (never stretched or squashed; the real shape is
  taken from the decoded picture when the hub sent no size), at most 280 x 360 points, sharp at any display scaling.
  Small WebP pictures are shown as stickers.
- Closing the window doesn't quit. The app restarts itself in background mode (about 12 MB of its own memory) so live
  updates and notifications keep working, and reopening is just as quick. **Ctrl+Q** (or *Quit Messages* in the
  launcher's menu) quits for real.
- One instance only: launching it again brings the window up.

Measured on this laptop: about 42 MB PSS in the background (12 MB private; the rest is shared Qt libraries) and
about 120 MB with the window open (most of that is the GPU driver).

## Releasing

Push a tag `desktop-vX.Y.Z` (for example `git tag desktop-v1.3.0 && git push origin desktop-v1.3.0`). The *Desktop app*
workflow builds both apps from that commit, packages them (Linux AppImage, Windows installer), screenshots each one as a
smoke test, and publishes both in one GitHub release only if both succeed. Installed apps pick it up within six hours.
Pushes and pull requests that touch `apps/desktop` run the same builds and screenshots without publishing; the
screenshots are attached to the run (`screenshots-linux`, `screenshots-win`).

## Build from source

Needs Qt 6.5 or newer, and 6.9 or newer for color emoji (Quick, Network, WebSockets, DBus, ShaderTools, and the Image Formats plugins for WebP), CMake and a C++20 compiler.
On Arch: `pacman -S qt6-declarative qt6-websockets qt6-shadertools qt6-imageformats cmake ninja`.

```sh
cd apps/desktop
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$HOME/.local
cmake --build build
cmake --install build
```

This installs `~/.local/bin/message-hub`, the *Messages* launcher entry and its icon. Sign in with the hub's address
(for example `https://messages.example.com`) and the hub's password. The session is kept in
`~/.config/message-hub/config.json`, readable only by you.

To keep notifications coming after login, start it in the background with your session, e.g. in Hyprland:
`hl.exec_cmd("message-hub --background")` (Lua config) or `exec-once = message-hub --background`.

## Keys

| Key | Action |
|---|---|
| Ctrl+F / Ctrl+K | Search conversations and messages |
| Alt+Up / Alt+Down, Ctrl+Tab | Previous / next conversation |
| Ctrl+N | New message |
| Ctrl+V | Paste text, or a copied picture or files to send |
| Esc | Close the emoji list, cancel a reply or a recording |
| Enter / Shift+Enter | Send / new line |
| Ctrl+R | Refresh |
| Ctrl+W | Close the window (keeps running for notifications) |
| Ctrl+Q | Quit |

## Command line

`message-hub` shows the window, `--background` starts without one, `--open <thread id>` opens a chat
(e.g. `p12` or `c40`), `--quit` stops the running instance. `--glass on|off|auto` sets and saves the
[glass](#glass) option, also in the running instance (add `--background` to change it without showing the window).

For development, with `MESSAGE_HUB_DEV=1` set on the running instance, `message-hub --dev "<command>"` drives it:
`grab <file.png>`, `send <text>`, `filter <text>`, `inbox all|unread|apple|whatsapp`, `approvals [off]`, `approve <id>`, `reject <id>`, `open <tid>`, `reveal <message id>`, `schedule-ui <text>` (opens the schedule picker), `archive <tid>`, `unarchive <tid>`, `archived on|off`, `pin <id>`, `unpin <id>`, `older`, `top`, `list`, `close`, `settings` (opens the gear menu),
`login <server> <password>`, `logout`, `resize <w>x<h>`, `key <sequence>`, `mouse move|click|right <x> <y>`, `mouse drag <x> <y> <x2> <y2>`, `scheme light|dark|system` (overrides the system's dark/light
mode; Qt 6.8+). `QT_QPA_PLATFORM=offscreen` runs it without a window, and `MESSAGE_HUB_SOCKET` with
`MESSAGE_HUB_PROFILE=<dir>` (session and cache in that folder, on Linux and Windows alike; `XDG_CONFIG_HOME` /
`XDG_CACHE_HOME` also work on Linux) keep a test instance apart from your real one. `grab` saves only what Qt draws, so
to judge the glass take a real screenshot.

## Layout

| Path | What it is |
|---|---|
| `src/approvals.cpp` | Hub methods for Claude's send requests, the connection status row and the inbox filter |
| `src/hub.*` | Hub API client: sign-in, inbox, open chat, sending, search, live socket, attachments, notifications and file picker (through `Platform`) |
| `src/theme.*` | Reads and watches the MacShell settings; the glass option (and what Automatic means) and the glass palette |
| `src/listmodel.*` | List model that applies minimal changes, so lists keep their scroll position and recycle rows |
| `src/imageviewer.cpp` | The photo viewer's hub side: Save As, Copy image, the original file of a GIF |
| `src/main.cpp` | Single instance, window lifecycle (restart into background mode), attachment image provider |
| `src/platform.h`, `src/platform_linux.cpp`, `src/platform_windows.cpp` | Everything that differs between Linux and Windows (see [Linux and Windows](#linux-and-windows)) |
| `src/updater.*` | Automatic updates (Velopack) |
| `fonts/` | Open Runde (SIL OFL), built in so the app looks the same without MacShell |
| `packaging/` | Windows icon |
| `../../.github/workflows/desktop.yml` | Builds, tests and releases both apps |
| `qml/` | The UI |
| `shaders/roundedimage.frag` | Rounded corners for photos without an offscreen layer |
| `shaders/glassrim.frag`, `qml/GlassEdge.qml` | The lit rim of glass edges |
