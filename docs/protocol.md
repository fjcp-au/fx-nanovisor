# The nanovisor protocol, version 2

How the phone (FXIsoscope) talks to FXNanovisor, the app on each Mac that starts, stops and restarts FXMacroscope. Plain HTTP/1.1, one JSON object per request and reply. The design behind it is fx-agents-arch's backlog item `20261108062739-nanovisor`.


## Where it listens

- **Port 8765, on every interface,** IPv4 and IPv6 (the phone tries IPv6 first), so the LAN and Tailscale both reach it
- **One per Mac:** the fixed port. A second copy can't take it, and says so in its window
- **The token:** every request carries `Authorization: Bearer TOKEN`, the Mac's one token (FXMacroscope's, read from the Keychain). A missing or wrong one gets `401`, compared in constant time
- **Only while FXNanovisor runs:** the user opens and quits it; nothing else starts or stops it


## The API

| Request                | Body          | Response                                          |
| ---------------------- | ------------- | ------------------------------------------------- |
| `GET /v1/status`       | none          | `200` and the status ([below](#status))           |
| `POST /v1/app/start`   | none, or `{}` | `202` at once; the work goes on in the background |
| `POST /v1/app/stop`    | none, or `{}` | `202` at once                                     |
| `POST /v1/app/restart` | none, or `{}` | `202` at once                                     |

- an action while one is under way gets `409`, with an `error` naming the one running
- a wrong method on a known path gets `405`; any other path gets `404`
- a body, when there is one, is one JSON object; anything else is `400`
- every refusal is `{"error": "..."}`, in words


### Status

`GET /v1/status` answers `200`:

```json
{
  "nanovisor": {"name": "FXNanovisor", "version": "1.2.1", "pid": 4242},
  "app": {"running": true, "pid": 4243, "version": "1.30.14", "installed": "1.30.14"},
  "action": {"kind": "restart", "detail": {"state": "done", "detail": "stopped, then started"}}
}
```

- `nanovisor`: who answers. **`name` is `"FXNanovisor"`** for the app. `version` is the app's, `pid` its process
- `app`: FXMacroscope (bundle id `au.fjcp.fx-macroscope1`), found by its bundle id wherever it is installed. `pid` is `null` when it isn't running; `version` is the **running instance's** version, absent when it isn't running or can't be known; `installed` is the bundle's `CFBundleShortVersionString` on disk, read afresh, absent when it can't be read. When `installed` differs from `version`, or `version` is absent, a relaunch is waiting
- The running version is read once per pid, the first time FXNanovisor sees that pid, and kept while the pid lives. If the bundle's `Info.plist` was modified or changed (the later of its mtime and inode change time) after the instance's launch by then (an install came after the launch, e.g. FXNanovisor started later), the running version is unknown and `version` is omitted: the disk is never guessed from
- `action`: the action under way, or the last one (until the next replaces it); `null` when none has run since FXNanovisor started
  - `kind`: `start`, `stop` or `restart`
  - `detail.state`: `starting`, `stopping`, `restarting` (a restart's start half) or `done`
  - `detail.detail`: while under way, the state again; once `done`, the result (below) or the error, in words


### The actions

The three `POST`s answer **at once** (`202`, `{"ok":true,"action":"restart"}`), and the work carries on in the background; the status shows the progress.

- **start:** launch FXMacroscope, unless it is already running. The launch counts only once a live instance shows (it is tried twice, 10 s each). Result: `started` or `already running`
- **stop:** ask FXMacroscope to quit (a plain quit Apple Event, which FXMacroscope takes without its confirmation when it comes from another app), and kill it (`SIGKILL`) if it is still running **20 s after the quit was sent**. A quit that is refused or never answered is not a failed stop: the deadline and the kill are the backstop. After a kill, it waits up to 5 s for the process to go. Result: `stopped`, `killed` or `was not running`
- **restart:** stop, then start, the start only once the old process is gone. Result: `<the stop's>, then <the start's>`, e.g. `stopped, then started` or `killed, then started`; a failed stop never starts
- **One at a time:** a second action while one is **under way** gets `409`; a finished one (its result still showing) blocks nothing, and the next replaces it
- **A failed action** ends `done` like any other, with its error as `detail.detail` (e.g. `the app outlived the kill of pid 4243`)


## An example

```text
→ GET /v1/status                (no token)
← 401 {"error":"a request needs the token, as a bearer token"}
→ GET /v1/status                Authorization: Bearer tok
← 200 {"action":null,"app":{"pid":4243,"running":true,"version":"1.30.14","installed":"1.30.14"},"nanovisor":{...}}
→ POST /v1/app/restart          Authorization: Bearer tok
← 202 {"action":"restart","ok":true}
→ POST /v1/app/stop             Authorization: Bearer tok
← 409 {"error":"a restart is already under way (stopping); one action at a time"}
→ GET /v1/status
← 200 {"action":{"detail":{"detail":"stopping","state":"stopping"},"kind":"restart"},...}
... later ...
→ GET /v1/status
← 200 {"action":{"detail":{"detail":"stopped, then started","state":"done"},"kind":"restart"},...}
```
