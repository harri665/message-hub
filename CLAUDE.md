# Message Hub

Three clients talk to one hub (`apps/hub`): the web app (`apps/web`), the desktop app for Linux and Windows
(`apps/desktop`, C++/Qt) and the iOS app (`apps/ios`, SwiftUI). See README.md and each app's README.

## Keep the apps alike

The desktop and iOS apps must stay feature for feature the same. `FEATURES.md` lists every feature per app and the
*Parity* workflow (`node tools/check-parity.mjs`) enforces it.

- A feature or behaviour change in `apps/desktop` gets the same change in `apps/ios` in the same branch, and the
  other way round. Do both, then update `FEATURES.md` (add a row for a new feature).
- The iOS app's logic follows the desktop app's on purpose: `apps/ios/MessageHub/Core/AppModel.swift` and
  `ChatModel.swift` mirror `apps/desktop/src/hub.cpp` (+ `approvals.cpp`, `compose.cpp`), `Formatting.swift` mirrors its
  text helpers, `SearchAssist.swift` mirrors `searchassist.cpp`. Port changes across, and extend
  `apps/ios/MessageHubTests` when a shared rule changes.
- Something that can only exist on one system (window glass, MacShell, push badges) is `n/a` with a note, or a note
  starting `Only on iOS:` / `Only on desktop:` that says why.
- A fix that changes nothing a person can see: write `parity: n/a` in the pull request description.
- New hub API used by one app should be used by the other in the same change.

## Building

- iOS builds only on GitHub's macOS runners (`.github/workflows/ios.yml`), never on the Proxmox Mac VMs. Push the
  branch and read the run: the Swift compiler errors are in the "Errors" step and `build-log-ios`, and the screenshots
  of the demo hub (`-demo` launch argument) are in `screenshots-ios`.
- Desktop builds in `.github/workflows/desktop.yml`; the hub in `ci.yml` (a push to main deploys the hub).
