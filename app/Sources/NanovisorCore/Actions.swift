import FXLog
import Foundation

/// One action, as named on the wire.
public enum ActionKind: String, Sendable, CaseIterable {
  case start, stop, restart
}

/// Where an action stands.
public enum Progress: Sendable, Equatable {
  /// the app is being launched
  case starting
  /// the app has been asked to quit; it is killed past the deadline
  case stopping(deadline: Date?)
  /// a restart's stop is done, and its start is under way
  case restarting
  /// the action is over: its result, or its error
  case done(Result<String, ActionFailure>)

  public var underWay: Bool {
    if case .done = self { return false }
    return true
  }

  public var name: String {
    switch self {
    case .starting: "starting"
    case .stopping: "stopping"
    case .restarting: "restarting"
    case .done: "done"
    }
  }

  /// the words the status shows: the result or the error once done, else the state
  public var detail: String {
    switch self {
    case .done(.success(let line)): line
    case .done(.failure(let failure)): failure.description
    default: name
    }
  }
}

public struct ActionFailure: Error, Sendable, Equatable, CustomStringConvertible {
  public let description: String
  public init(_ description: String) { self.description = description }
}

/// The action under way, or the last one, until the next replaces it.
public struct ActionRecord: Sendable, Equatable {
  public var kind: ActionKind
  public var progress: Progress
  public var began: Date
  public var ended: Date?
}

/// How long the actions wait, and how often they look. The real ones are the defaults; the
/// tests' are short.
public struct ActionTimings: Sendable {
  /// how long a quit may take, counted from asking, before the app is killed
  public var quitTimeout: TimeInterval
  /// how long a killed pid has to go before the kill counts as failed (the exit lands a
  /// moment behind the signal: a look 16 ms after one once called a dead app a survivor)
  public var killGrace: TimeInterval
  /// how often a wait looks again
  public var poll: TimeInterval

  public init(quitTimeout: TimeInterval = 20, killGrace: TimeInterval = 5, poll: TimeInterval = 0.2)
  {
    self.quitTimeout = quitTimeout
    self.killGrace = killGrace
    self.poll = poll
  }
}

/// One action at a time: start, stop and restart of the app, each on its own thread. The
/// request that begins one is answered at once; the status shows the progress. A second
/// while one is under way is refused (a `409`); a finished one blocks nothing.
public final class Actions: @unchecked Sendable {
  private let lock = NSLock()
  private var record: ActionRecord?
  private let app: any AppControl
  private let timings: ActionTimings
  private let log: @Sendable (LogLevel, String) -> Void

  public init(
    app: any AppControl, timings: ActionTimings = ActionTimings(),
    log: @escaping @Sendable (LogLevel, String) -> Void
  ) {
    self.app = app
    self.timings = timings
    self.log = log
  }

  /// the action under way, or the last one
  public var current: ActionRecord? {
    lock.withLock { record }
  }

  /// begin an action on its own thread; the refusal's words when one is under way
  public func begin(_ kind: ActionKind) -> Result<Void, ActionFailure> {
    let refusal: ActionFailure? = lock.withLock {
      if let record, record.progress.underWay {
        return ActionFailure(
          "a \(record.kind.rawValue) is already under way (\(record.progress.name)); "
            + "one action at a time")
      }
      record = ActionRecord(
        kind: kind, progress: kind == .start ? .starting : .stopping(deadline: nil), began: Date())
      return nil
    }
    if let refusal { return .failure(refusal) }
    log(.info, "action \(kind.rawValue): begin")
    let thread = Thread { [self] in run(kind) }
    thread.name = "action \(kind.rawValue)"
    thread.start()
    return .success(())
  }

  /// the whole action, on its own thread; the result stays on show until the next
  func run(_ kind: ActionKind) {
    let result: Result<String, ActionFailure>
    switch kind {
    case .start:
      result = start()
    case .stop:
      result = stop()
    case .restart:
      result = stop().flatMap { stopped in
        set(.restarting)
        return start().map { started in "\(stopped), then \(started)" }
      }
    }
    switch result {
    case .success(let line): log(.info, "action \(kind.rawValue): done: \(line)")
    case .failure(let failure): log(.error, "action \(kind.rawValue): FAILED: \(failure)")
    }
    lock.withLock {
      record?.progress = .done(result)
      record?.ended = Date()
    }
  }

  private func set(_ progress: Progress) {
    lock.withLock { record?.progress = progress }
  }

  private func start() -> Result<String, ActionFailure> {
    do {
      return .success(try app.launch() ? "started" : "already running")
    } catch {
      return .failure(ActionFailure("the launch failed: \(error)"))
    }
  }

  /// quit the app, and kill it once the quit timeout has passed since asking. A quit that
  /// is refused or never answered is not a failed stop: the deadline and the kill are the
  /// backstop, and only a pid that outlives the kill fails the stop
  private func stop() -> Result<String, ActionFailure> {
    guard let pid = app.snapshot().pid else { return .success("was not running") }
    // the deadline counts from the asking, whatever the asking does: an Apple Event can
    // sit on a confirmation dialog for minutes
    let deadline = Date().addingTimeInterval(timings.quitTimeout)
    set(.stopping(deadline: deadline))
    do {
      if try !app.askToQuit() { return .success("was not running") }
    } catch {
      log(.warning, "action stop: the quit was not taken (\(error)); the kill is next if it stays")
    }
    if wait(until: deadline, for: pid) { return .success("stopped") }
    log(.warning, "action stop: the app did not quit in time; killing pid \(pid)")
    do {
      _ = try app.kill(pid: pid)
    } catch {
      return .failure(ActionFailure("the kill of pid \(pid) failed: \(error)"))
    }
    // after a kill, wait for the pid to go before anything starts the app again
    if wait(until: Date().addingTimeInterval(timings.killGrace), for: pid) {
      return .success("killed")
    }
    return .failure(ActionFailure("the app outlived the kill of pid \(pid)"))
  }

  /// wait for `pid` to go, up to `deadline`; `true` when it has
  private func wait(until deadline: Date, for pid: Int32) -> Bool {
    while true {
      if app.isGone(pid: pid) { return true }
      if Date() >= deadline { return false }
      Thread.sleep(forTimeInterval: timings.poll)
    }
  }
}
