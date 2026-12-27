# FXNanovisor's technical design

A small macOS app, one per Mac, whose only job is to start, stop and restart FXMacroscope at the phone's request. The design and the plan are fx-agents-arch's backlog item `20261108062739-nanovisor`; what it does is [functional-design.md](functional-design.md), and what the wire says is [protocol.md](protocol.md). It is meant to change rarely: keep it small.


## The shape

A SwiftPM package in `app/`, with two targets:

- **`NanovisorCore`:** everything that can be tested without the GUI, the Keychain or the real FXMacroscope:
  - `HTTP.swift`: the HTTP/1.1 subset (a `RequestReader` fed bytes as they arrive, whole responses)
  - `Token.swift`: the bearer check, in constant time
  - `AppControl.swift`: the `AppControl` protocol, FXMacroscope as the actions see it
  - `Actions.swift`: one action at a time, each on its own thread
  - `Routes.swift`: the API and the status
  - `NanovisorLogging.swift`: the log's level, its start, and the old log's move
  - `Listener.swift`: the POSIX sockets, a thread per connection
- **`FXNanovisor`:** the app around it:
  - `main.swift` and `AppDelegate.swift`: the AppKit shell, the window and the Dock menu
  - `StatusView.swift`: the window's SwiftUI view
  - `Nanovisor.swift`: the state and its wiring (token, then listener, with the retry)
  - `KeychainToken.swift`: the token
  - `RealAppControl.swift`: the real FXMacroscope

Threads over async: one thread per listener accepting, one per connection, one per action. Nothing here is hot enough to want more.


## The decisions

- **An app of its own, which nothing else manages.** The user opens it and quits it from the Dock, and watches it in its window. FXMacroscope knows nothing of it, so there is no lifecycle to share: no detaching, no heartbeat, no shutdown, no update swap.
- **The window shows these facts:**
  - whether it's serving (or why not)
  - whether FXMacroscope is running (its version and pid)
  - the last action and its result

  The window floats (`window.level = .floating`, `hidesOnDeactivate` off), so it stays above every other app's windows whether or not FXNanovisor is active, and the user can keep an eye on it. It always draws dark (`NSApp.appearance` set to `.darkAqua` at launch), whatever the system's appearance; Increase Contrast still applies. The Dock menu shows the same lines. Closing the window keeps the app serving, and a click on the Dock icon brings it back. A once-a-second timer refreshes the view from the core.
- **The token is FXMacroscope's Keychain item:** a generic password with service `au.fjcp.fx-macroscope.publish` and account `mac`, read with `SecItemCopyMatching`, never written.
  - The first read makes the Keychain ask the user, and Always Allow adds the app to the item's access list. So the app is signed with the user's Apple Development identity, which stays the same across rebuilds; `make-app` fails without it, except with `debug --ad-hoc` (a bare `--ad-hoc` means release and is refused), which signs with no identity and is for CI only (it refuses `release`).
  - The read runs off the main thread, so the window stays live while the Keychain asks.
  - A refusal, or no item yet, shows in the window as "Not serving: ..."; the app is reopened once the item exists.
  - The token is read once per launch, so a new token needs the app reopened.
- **Port 8765, both stacks, the clash made loud.** IPv4 is bound first (`0.0.0.0`). Then IPv6 (`::`), with `IPV6_V6ONLY` set before its bind: on macOS a dual-stack IPv6 wildcard bind succeeds beside a foreign IPv4 holder, which would hide the clash.
  - A held port (`EADDRINUSE` on either stack) shows as "Not serving: port 8765 is already taken".
  - It is tried again every 5 s, so the app starts serving by itself once the holder goes.
- **The accept loops poll** (half a second) rather than block in `accept`: a blocked accept on macOS doesn't wake when its socket is closed under it, and the tests close listeners.
- **The app is found by its bundle id**, `au.fjcp.fx-macroscope1`, through `NSRunningApplication`, wherever it is installed. An instance counts as running only while it is listed, not terminated, and its process answers `kill(pid, 0)`. Its `version` is the running instance's: read from the bundle's `Info.plist` once per pid, the first time that pid is seen (`RunningVersion`), and kept while the pid lives; if the plist's mtime or inode change time (the later counts: an unzip keeps the build's mtime, the install moves the ctime) is after the instance's `launchDate` by then, the running version can't be known and is omitted, never guessed from the disk. FXNanovisor also watches `NSWorkspace`'s launch and terminate notifications for that bundle id, so a launch's version is recorded at once, whoever starts it (and the pid dropped when it exits), and the time check is the fallback for an instance already running when FXNanovisor started. `installed` is the plist's version on disk, read afresh each time, so a relaunch is waiting when it differs from `version` or `version` is absent.
- **Stop:**
  - send the quit with `NSRunningApplication.terminate()`, a plain quit Apple Event with no quit reason, which FXMacroscope takes without its confirmation when it comes from another process
  - don't wait on the answer; `SIGKILL` 20 s after the quit was sent
  - after a kill, give the pid up to 5 s to go (it goes a moment behind the signal)
- **Start waits for proof:** a launch (`NSWorkspace.openApplication`) counts only once a live instance shows. A launch just behind a death can land on the dying instance, and LaunchServices would then call it done. So a launch that shows nothing in 10 s is tried once more. A restart's start runs only once the old pid is gone and LaunchServices has seen it go.
- **One action at a time,** on its own thread. The request is answered at once (`202`) and the status shows the progress. A second action is a `409`, so the phone's buttons stay honest: press twice, and the second press is refused instead of doubled.
- **App Nap is held off** (`beginActivity(.userInitiatedAllowingIdleSystemSleep)`) so the server stays prompt in the background, without keeping the Mac awake. `SIGPIPE` is ignored, and every connection sets `SO_NOSIGPIPE`, so a peer gone mid-write can't take the app down.
- **The log** is scopekit's `FXLog` (pinned in `app/Package.swift`), the suite's one logging scheme (fx-agents-arch's `2026-12-05-better-logging-design.md`):
  - **Where:** `logs/fx-nanovisor/` under the suite's state place: `$XDG_STATE_HOME/fx-agents/` when that's set (and absolute), else `~/.local/state/fx-agents/`; `current.log` links to the newest file.
  - **The files, the line and the rotation** are `FXLog`'s: a file per day, a new one at 10 MiB, files older than 30 days deleted, each line `time level pid target: text`; each line also goes to `os.Logger` (subsystem `au.fjcp.fx-nanovisor`).
  - **The level:** `FX_LOG_LEVEL` (and `FX_LOG_AGENT`, for the agent in the line), else `defaults write au.fjcp.fx-nanovisor log-level LEVEL`, else info. An empty or blank value is unset. An unknown word is refused: info is used, and an error line names the word.
  - **Start:** `NanovisorLogging.start()` in `main.swift`; `LogCenter.start` and the folder helpers throw, so a failure is written to stderr and the app runs on, writing no log. Logging is best-effort: a failed write is never the app's.
  - **Categories** (the line's target): `app`, `action`, `request`, `log`.
  - **At info:** the start and quit, the token read, serving or not (warning when the port is taken, error on other failures), and each action's beginning and end (error when it failed).
  - **At debug:** each request's method and path.
  - **Never logged:** the token, any contents, or the user's place.
  - **The old log:** at the first start, `~/.local/state/fx-nanovisor/fx-nanovisor.log` and its `.1` are moved into the new folder, each named for its first line's time (its modification time when the line has none); the old folder goes when empty.
- **No data of its own, so no `--check-data`** (the suite's fresh-install design): the app reads nothing it keeps. The log is write-only (never read back, but for the first line of the old log, once, to name it as it moves in); the token is in the Keychain item FXMacroscope owns, and the app reads that item's current form only; FXMacroscope's `Info.plist` is read afresh each time. There is no config, state, cache or mailbox of its own to migrate, archive or refuse, and no code that reads an older format of anything.


## The tests

`app/scripts/swift-test` runs `NanovisorCore`'s tests (Swift Testing), on the host: SwiftPM's atomic writes need the system's temp directory, which MICA's sandbox closes. They cover:

- **the HTTP subset:** heads, bodies, pipelining, keep-alive, `100 Continue`, and every refusal
- **the token:** the bearer check
- **every action's life,** against a stubbed FXMacroscope:
  - a nice quit, a hung quit killed at the deadline, a refused quit, a survivor of the kill
  - a restart after a kill, a failed launch
  - the one-at-a-time refusal
- **the routes:** the `401`, `404` and `405`, the status's shape, the `202` and `409`, the dropped `report` and `shutdown`
- **the log:** the level from the environment, `defaults` and the default (blank is unset, an unknown word refused), the old directory, the old log moved in once (by first-line time, by modification time, never over a file), and a start that writes `current.log` in a scratch home; `FXLog`'s own tests cover the line, the names and the rotation
- **the listener,** on real loopback sockets with system-picked ports:
  - both stacks served, a kept-alive connection, a bad request answered then closed
  - a held port reported on IPv4, and on IPv6 alone
  - a closed listener freeing its port

The AppKit shell, the Keychain read and `RealAppControl` are thin and need the real system, so they're checked live: the user opens the app and tries a restart from the phone.


## Building, installing, releasing

- `app/scripts/make-app [debug|release]` builds `tmp/FXNanovisor.app` on the host:
  - SwiftPM, then the icon (an Icon Composer package, `app/Support/icon/AppIcon.icon`, compiled by Xcode's `actool`), then signing
  - the version is `app/version` when HEAD is tagged `v<version>` and clean, else `<version>+dev.<hash>[.dirty]`; the build number is the commit count
- `app/scripts/install-app` replaces `~/Applications/FXNanovisor.app` with a development build and never opens it; releases don't use it. A running copy keeps its old code until the user quits and reopens it.
- `app/scripts/package-release` zips the release build as the GitHub release's asset, `tmp/release/<version>/FXNanovisor-<version>.zip`, with `FXNanovisor.app` at its top level (`ditto -c -k --keepParent`), so `fx-agents-install` can put it in `~/Applications/` on a Mac without the source.
  - It leaves out extended attributes and resource forks. Every built file carries `com.apple.provenance`, which `ditto` would otherwise store as `._*` AppleDouble entries; the signature covers neither.
  - It refuses a dev build, a provisioning profile, or a bad signature. With no profile or entitlements, the app runs on the work laptop unregistered.
- A release ("ship it"), in order:
  1. test (`swift-test`)
  2. bump `app/version` and commit
  3. tag `v<version>`, then push with tags
  4. on the tagged commit, `make-app release` and `package-release`
  5. publish with the `publish-release` tool (`version`, `assets` = `tmp/release/<version>`), which adds `SHA256SUMS` and creates the GitHub release
  6. install the published release with the `install-release` tool (the same `version`): it waits for that version to be the latest release, then installs it with `fx-agents-install` into `~/Applications/`, never opening the app. Every Mac installs releases from GitHub, so what's installed is exactly what's published
