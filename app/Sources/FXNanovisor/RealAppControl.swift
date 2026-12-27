import AppKit
import NanovisorCore

/// The real FXMacroscope, found by its bundle id wherever it is installed: looked at through
/// NSRunningApplication, launched by NSWorkspace, quit by `terminate()` (a plain quit Apple
/// Event, with no quit reason, which FXMacroscope takes without its confirmation when it
/// comes from another app), killed with SIGKILL.
struct RealAppControl: AppControl {
  /// how long a launch has to show as running before it is tried again, and how often
  static let launchWait: TimeInterval = 10
  static let launchTries = 2

  private let runningVersion = RunningVersion()

  /// watches for FXMacroscope's launches and exits, so a launch's version is recorded at once,
  /// whoever starts it, instead of at the first status request after it; the time check in
  /// `RunningVersion` stays as the fallback for an instance already running when this started
  init() {
    let tracker = runningVersion
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil
    ) { note in
      guard let app = Self.app(in: note) else { return }
      _ = Self.look(at: app, tracker: tracker)
    }
    center.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil
    ) { note in
      guard let app = Self.app(in: note) else { return }
      tracker.forget(pid: app.processIdentifier)
    }
  }

  func snapshot() -> AppSnapshot {
    guard let app = running() else { return .stopped }
    let (version, installed) = Self.look(at: app, tracker: runningVersion)
    return AppSnapshot(pid: app.processIdentifier, version: version, installed: installed)
  }

  private static func app(in note: Notification) -> NSRunningApplication? {
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    return app?.bundleIdentifier == appBundleID ? app : nil
  }

  /// the running version (recorded on first sight of the pid) and the installed one
  private static func look(at app: NSRunningApplication, tracker: RunningVersion)
    -> (version: String?, installed: String?)
  {
    let plist = bundlePlist(of: app)
    let installed = plist?.0["CFBundleShortVersionString"] as? String
    let version = tracker.of(
      pid: app.processIdentifier, launched: app.launchDate, installed: installed,
      plistModified: plist?.1, plistChanged: plist?.2)
    return (version, installed)
  }

  func launch() throws -> Bool {
    if running() != nil { return false }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID) else {
      throw AppControlError("FXMacroscope (\(appBundleID)) isn't installed")
    }
    for _ in 0..<Self.launchTries {
      try open(url)
      // a launch just behind a death can land on the dying instance, and LaunchServices
      // then calls it done; so the launch counts only once a live instance shows
      let deadline = Date().addingTimeInterval(Self.launchWait)
      while Date() < deadline {
        if running() != nil { return true }
        Thread.sleep(forTimeInterval: 0.2)
      }
    }
    throw AppControlError("FXMacroscope was launched, but never showed as running")
  }

  func askToQuit() throws -> Bool {
    guard let app = running() else { return false }
    guard app.terminate() else {
      throw AppControlError("the quit could not be sent to pid \(app.processIdentifier)")
    }
    return true
  }

  func kill(pid: Int32) throws -> Bool {
    if Darwin.kill(pid, SIGKILL) == 0 { return true }
    if errno == ESRCH { return false }  // already gone: as good as killed
    throw AppControlError("kill \(pid): \(String(cString: strerror(errno)))")
  }

  func isGone(pid: Int32) -> Bool {
    guard Self.processIsGone(pid) else { return false }
    // and LaunchServices has seen it go, so a launch after this starts a fresh one
    return NSRunningApplication(processIdentifier: pid)?.isTerminated ?? true
  }

  /// the live instance, if any: listed, not terminated, and its process still there
  private func running() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID)
      .first { !$0.isTerminated && !Self.processIsGone($0.processIdentifier) }
  }

  private static func processIsGone(_ pid: Int32) -> Bool {
    Darwin.kill(pid, 0) != 0 && errno == ESRCH
  }

  /// the bundle's Info.plist, read afresh (Bundle caches, and an update installs over the
  /// bundle), with when it was last modified
  private static func bundlePlist(of app: NSRunningApplication) -> ([String: Any], Date?, Date?)? {
    guard let bundle = app.bundleURL else { return nil }
    let url = bundle.appendingPathComponent("Contents/Info.plist")
    // both times, as an unzip (ditto) keeps the build's mtime, but the install moves the ctime
    guard let plist = NSDictionary(contentsOf: url) as? [String: Any],
      let values = try? url.resourceValues(forKeys: [
        .contentModificationDateKey, .attributeModificationDateKey,
      ]),
      values.contentModificationDate != nil || values.attributeModificationDate != nil
    else { return nil }
    return (plist, values.contentModificationDate, values.attributeModificationDate)
  }

  private func open(_ url: URL) throws {
    let outcome = LaunchOutcome()
    let configuration = NSWorkspace.OpenConfiguration()
    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
      outcome.finish(error.map { "\($0.localizedDescription)" })
    }
    switch outcome.wait(seconds: 60) {
    case .none: throw AppControlError("the launch did not answer within 60 s")
    case .some(.some(let error)): throw AppControlError("the launch failed: \(error)")
    case .some(.none): return
    }
  }
}

/// a launch's answer, handed from LaunchServices' queue to the waiting action thread
private final class LaunchOutcome: @unchecked Sendable {
  private let done = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var error: String?

  func finish(_ error: String?) {
    lock.withLock { self.error = error }
    done.signal()
  }

  /// `nil` when no answer came; otherwise the error, if any
  func wait(seconds: Double) -> String?? {
    guard done.wait(timeout: .now() + seconds) == .success else { return .none }
    return .some(lock.withLock { error })
  }
}
