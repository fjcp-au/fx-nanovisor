# FXNanovisor's functional design

FXNanovisor is a small macOS app, one per Mac. It starts, stops and restarts FXMacroscope when the phone (FXIsoscope) asks, and does nothing else. The design and the plan are fx-agents-arch's backlog item `20261108062739-nanovisor`; the wire is [protocol.md](protocol.md), and how it is built is [technical-design.md](technical-design.md).


## Who uses it

- **The user** opens and quits FXNanovisor, from the Dock. They watch its window, and the Dock menu shows the same lines.
- **FXIsoscope**, on the phone, asks FXNanovisor for the status of FXMacroscope, and asks it to start, stop or restart FXMacroscope.
- **FXMacroscope** knows nothing of FXNanovisor. It is started by LaunchServices and asked to quit, as the user would start and quit it.


## What it does

- **Reports status:** whether it is serving, whether FXMacroscope is running, which version is running and which is installed, and the last action and its result.
- **Starts FXMacroscope** when it is not running, and counts the start as done only once a live instance shows.
- **Stops FXMacroscope** by asking it to quit. If it is still running 20 s later, it kills it.
- **Restarts FXMacroscope:** stops it, then starts it once the old one is gone. A failed stop does not start it.
- **Refuses a second action** while one is under way, so a double press from the phone does nothing the second time.
- **Keeps a log** of its starts, quits, token reads and actions, for the user to read when something goes wrong: `~/.local/state/fx-agents/logs/fx-nanovisor/current.log`, in the suite's one format.
  - It logs at info; `defaults write au.fjcp.fx-nanovisor log-level debug` (or trace, warning, error, critical) changes that at the next start.
  - It never logs the token or the user's place.


## The window

- **Always on top:** it floats above other apps' windows, whether or not FXNanovisor is the active app.
- **Always dark:** it draws dark whatever the system's appearance.
- **Its lines,** top to bottom:
  - **Serving:** "Serving on port 8765", or why it is not serving.
  - **FXMacroscope:** "running" with its version and pid, or "not running".
  - **Last action:** the kind of action, its result and the time, or "none yet".
  - **Footer:** FXNanovisor's version and the path of its current log file.
- **Closing the window keeps the app serving.** A click on the Dock icon brings the window back.
- **The Dock menu** shows the serving, FXMacroscope and last-action lines, and "Show Status", which brings the window back. It starts no action.


## When it cannot serve

- **The token is refused:** the window says "Not serving" with the reason. The user reopens the app to try again.
  - No token yet: FXMacroscope has no token for this Mac, and the window says to share a window in FXMacroscope once.
  - Access refused: the Keychain's prompt was cancelled or not allowed. Choosing Always Allow when asked keeps the access.
  - Empty token: FXMacroscope's token item is empty or not text.
  - Anything else: the window gives the Keychain's own message.
- **Port 8765 is taken:** another copy of FXNanovisor, or another program, holds it. The window says "Not serving: port 8765 is already taken" and tries again every 5 s, so it starts serving by itself once the port is free.
- **Any other failure to listen:** the window says "Not serving" with the reason.

A token is read once per launch. If FXMacroscope's token changes, the user reopens FXNanovisor.


## What the phone sees

- **A status request** always gets an answer while FXNanovisor is serving, including when FXMacroscope is not running. `running` is false and `pid` is absent then.
- **An action** is answered at once. Its progress shows in the status until it ends.
- **A running version that cannot be known** is left out of the status, not guessed. The phone can tell that a relaunch is waiting when the installed version differs from the running one, or the running one is absent.
- **A wrong or missing token** is refused, and so is an action sent while another is under way.


## Updates

- **The user decides when an update goes in.** A release is installed to `~/Applications`, and the installer never opens the app.
- **A running copy keeps its old code** until the user quits and reopens it. The window shows the version it runs.
- **FXNanovisor keeps no data of its own,** so an update needs no migration.


## What it does not do

- **Nothing starts or stops FXNanovisor but the user.**
- **No control of FXMacroscope beyond** start, stop and restart. It does not read FXMacroscope's data, change its settings, or update it.
- **No other windows, menus or settings** beyond the window, the Dock menu and the menu bar's Quit. It is meant to change rarely: keep it small.
