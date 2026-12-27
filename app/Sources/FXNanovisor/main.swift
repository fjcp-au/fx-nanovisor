import AppKit
import NanovisorCore

// a peer gone mid-write must not take the app with it (the sockets set SO_NOSIGPIPE too)
signal(SIGPIPE, SIG_IGN)

let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
// the level: FX_LOG_LEVEL, else `defaults write au.fjcp.fx-nanovisor log-level LEVEL`, else info
let logFolder = NanovisorLogging.start()
let model = Nanovisor(version: version, logFolder: logFolder)
let delegate = AppDelegate(model: model)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
