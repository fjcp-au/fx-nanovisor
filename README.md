# FXNanovisor

<img src="docs/images/logo.svg" alt="microagent logo" width="128">

A small macOS app, one per Mac, that starts, stops and restarts FXMacroscope at the phone's (FXIsoscope's) request.

- **An app of its own,** in `~/Applications`: the user opens and quits it from the Dock, and nothing else starts, stops or updates it. FXMacroscope knows nothing of it
- **A small window,** always on top of other windows and always dark, whatever the system's appearance (and the Dock menu), shows whether it's serving, whether FXMacroscope is running, and the last action and its result
- **Port 8765** on every interface, IPv4 and IPv6 (the LAN and Tailscale), with the Mac's one bearer token, read from FXMacroscope's Keychain item (Always Allow, once)
- **Requests:** status; start, stop and restart FXMacroscope (one at a time; a stop quits nicely, then kills 20 s after the quit)
- **One per Mac:** if port 8765 is taken, the window says so, and it tries again every 5 s
- **Log:** `~/.local/state/fx-agents/logs/fx-nanovisor/current.log` (under `$XDG_STATE_HOME` when that's set), through fx-scopekit's `FXLog`; the level is info, or `defaults write au.fjcp.fx-nanovisor log-level LEVEL` (`FX_LOG_LEVEL` beats it)

What it does for the user and the phone is [docs/functional-design.md](docs/functional-design.md); the API is [docs/protocol.md](docs/protocol.md); how it is built is [docs/technical-design.md](docs/technical-design.md). The design is fx-agents-arch's backlog item `20261108062739-nanovisor`.


## Building, testing, releasing, installing

On the host (MICA's sandbox closes the temp directories SwiftPM and Xcode need):

```sh
app/scripts/swift-test          # the core's tests
app/scripts/make-app release    # tmp/FXNanovisor.app, signed
app/scripts/make-app debug --ad-hoc   # signed ad hoc: for CI only, refused with release
app/scripts/package-release     # tmp/release/<version>/FXNanovisor-<version>.zip
app/scripts/install-app         # a development build into ~/Applications (never opens it)
```

A release is: test, commit, tag, push, build and package from the tag, publish the zip on the GitHub release with the `publish-release` tool, then install the published release with the `install-release` tool (which uses `fx-agents-install`). Every Mac installs releases from GitHub, so what's installed is exactly what's published; `install-app` is for development builds only. The details are in [docs/technical-design.md](docs/technical-design.md#building-installing-releasing).
