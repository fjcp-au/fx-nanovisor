import FXLog
import Foundation
import NanovisorCore
import Observation

/// Where the server stands, as the window shows it.
enum Serving: Equatable {
  case readingToken
  /// no token, so nothing to serve with; why
  case noToken(String)
  /// the port is held by something else; tried again every few seconds
  case portTaken(String)
  /// another failure to listen; why
  case failed(String)
  case serving(port: UInt16)
}

/// The app's whole state: the token, the listener, the actions, and what the window shows.
@MainActor @Observable
final class Nanovisor {
  /// the port the phone looks for on every Mac
  static let port: UInt16 = 8765
  /// how often a taken port is tried again
  static let portRetry: TimeInterval = 5

  let version: String
  let log: FXLog.Logger
  /// the folder the log is written in; nil when it could not start
  let logFolder: URL?
  private(set) var serving: Serving = .readingToken
  private(set) var app: AppSnapshot = .stopped
  private(set) var lastAction: ActionRecord?

  @ObservationIgnored private let control: any AppControl
  @ObservationIgnored private let actions: Actions
  @ObservationIgnored private var listener: Listener?
  @ObservationIgnored private var refresher: Timer?
  @ObservationIgnored private var retry: Timer?

  init(version: String, control: any AppControl = RealAppControl(), logFolder: URL?) {
    self.version = version
    self.control = control
    self.logFolder = logFolder
    let log = FXLog.Logger(category: "app")
    self.log = log
    let actionLog = FXLog.Logger(category: "action")
    actions = Actions(
      app: control,
      log: { level, line in
        switch level {
        case .trace: actionLog.trace(line)
        case .debug: actionLog.debug(line)
        case .info: actionLog.info(line)
        case .warning: actionLog.warning(line)
        case .error: actionLog.error(line)
        case .critical: actionLog.critical(line)
        }
      })
  }

  /// the current log file, as the window shows it
  var logPath: String {
    logFolder.map { $0.appendingPathComponent("current.log").path } ?? "none (could not start)"
  }

  func start() {
    log.info("FXNanovisor \(version): starting")
    refresher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    refresh()
    readToken()
  }

  /// read the token from the Keychain, once per launch
  private func readToken() {
    guard listener == nil else { return }
    serving = .readingToken
    // the Keychain may ask the user for access: off the main thread, so the window stays live
    Thread.detachNewThread { [weak self] in
      let result = KeychainToken.read()
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.tokenRead(result) }
      }
    }
  }

  func stop() {
    retry?.invalidate()
    listener?.close()
    listener = nil
    log.info("FXNanovisor \(version): quitting")
    LogCenter.flush()
  }

  private func tokenRead(_ result: Result<String, KeychainFailure>) {
    switch result {
    case .failure(let failure):
      log.error("token: \(failure)")
      serving = .noToken(failure.description)
    case .success(let text):
      log.info("token: read from the Keychain")
      listen(with: Token(text))
    }
  }

  private func listen(with token: Token) {
    retry?.invalidate()
    do {
      let listener = try Listener.bind(port: Self.port)
      let routes = Routes(
        identity: Identity(version: version, pid: getpid()), token: token, app: control,
        actions: actions)
      let requestLog = FXLog.Logger(category: "request")
      listener.serve { request in
        requestLog.debug("\(request.method) \(request.path)")
        return routes.respond(to: request)
      }
      self.listener = listener
      serving = .serving(port: listener.port)
      log.info("serving on port \(listener.port), every interface, IPv4 and IPv6")
    } catch .portTaken(let port, let family) {
      let words = ListenError.portTaken(port: port, family: family).description
      if serving != .portTaken(words) { log.warning("not serving: \(words); trying again") }
      serving = .portTaken(words)
      retry = Timer.scheduledTimer(withTimeInterval: Self.portRetry, repeats: false) {
        [weak self] _ in
        MainActor.assumeIsolated { self?.listen(with: token) }
      }
    } catch {
      log.error("not serving: \(error)")
      serving = .failed(error.description)
    }
  }

  private func refresh() {
    let snapshot = control.snapshot()
    if snapshot != app { app = snapshot }
    let current = actions.current
    if current != lastAction { lastAction = current }
  }
}

extension Nanovisor {
  /// the window's and the Dock menu's lines, in words
  var servingLine: String {
    switch serving {
    case .readingToken: "Reading FXMacroscope's token from the Keychain…"
    case .noToken(let why): "Not serving: \(why)"
    case .portTaken(let why): "Not serving: \(why). Trying again every \(Int(Self.portRetry)) s"
    case .failed(let why): "Not serving: \(why)"
    case .serving(let port): "Serving on port \(port)"
    }
  }

  var appLine: String {
    guard let pid = app.pid else { return "FXMacroscope: not running" }
    return "FXMacroscope: running, \(app.version.map { "\($0), " } ?? "")pid \(pid)"
  }

  var actionLine: String {
    guard let record = lastAction else { return "Last action: none yet" }
    let when = (record.ended ?? record.began).formatted(date: .omitted, time: .standard)
    let how: String
    switch record.progress {
    case .done(.success(let line)): how = line
    case .done(.failure(let failure)): how = "FAILED: \(failure)"
    default: how = "\(record.progress.name)…"
    }
    return "Last action: \(record.kind.rawValue), \(how) (\(when))"
  }
}
