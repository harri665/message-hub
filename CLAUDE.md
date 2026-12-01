# Message Hub

Three clients talk to one hub (`apps/hub`): the web app (`apps/web`, React), the desktop app for Linux and Windows
(`apps/desktop`, C++/Qt) and the iOS app (`apps/ios`, SwiftUI). See README.md and each app's README.

## Keep the three apps alike

The web, desktop and iOS apps must stay feature for feature the same. `FEATURES.md` lists every feature per app, and
the *Parity* workflow (`node tools/check-parity.mjs`) enforces it on every push and pull request:

- FEATURES.md: all three apps `yes` (or `n/a` with a reason, `planned` for a known gap, or a note starting
  `Only on <apps>:` for a deliberate difference).
- Every hub API route is called by every app, or `tools/parity.json` says why not. `--api` prints the table.
- A change to one or two apps' code needs the others changed too, or FEATURES.md, or `parity: n/a` in the PR.

How to work with it:

- A feature or behaviour change in any app gets the same change in the other two in the same branch. Do all
  three, then update `FEATURES.md` (add a row for a new feature). Run `node tools/check-parity.mjs` before pushing.
- A new hub route or feature is not done until all three apps use it (or parity.json explains why one doesn't).
- The desktop and iOS logic mirror each other on purpose: `apps/ios/MessageHub/Core/AppModel.swift` and
  `ChatModel.swift` follow `apps/desktop/src/hub.cpp` (+ `approvals.cpp`, `compose.cpp`, `ai.cpp`),
  `Formatting.swift` its text helpers, `SearchAssist.swift` `searchassist.cpp`; the web app has the same rules in
  `apps/web/src` (`format.ts`, `searchSuggest.ts`, `emoji/`). Port changes across and extend
  `apps/ios/MessageHubTests` when a shared rule changes.
- A fix that changes nothing a person can see: write `parity: n/a` in the pull request description.

## Building

- iOS builds only on GitHub's macOS runners (`.github/workflows/ios.yml`), never on the Proxmox Mac VMs. Push the
  branch and read the run: the Swift compiler errors are in the "Errors" step and `build-log-ios`, and the screenshots
  of the demo hub (`-demo` launch argument) are in `screenshots-ios`. macOS runners are sometimes short: a job "not
  acquired by Runner" never ran; rerun it.
- Desktop builds locally (Qt 6, cmake, ninja) and in `.github/workflows/desktop.yml`; the hub in `ci.yml` (a push to
  main deploys the hub).
