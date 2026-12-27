import FXLog
import Foundation

@testable import NanovisorCore

/// A pretend FXMacroscope: it records what it was asked, and does what the test says.
final class StubApp: AppControl, @unchecked Sendable {
  /// how the pretend app answers a quit
  enum OnQuit {
    /// it quits at once
    case quits
    /// it ignores the quit (a dialog holds it), so only a kill ends it
    case hangs
    /// the quit could not even be sent
    case refuses
  }

  private let lock = NSLock()
  private var pid: Int32?
  private var nextPid: Int32 = 1000
  private var calls: [String] = []
  var onQuit: OnQuit = .quits
  /// the kill does nothing: the pid outlives it
  var survivesKill = false
  /// the launch throws
  var launchFails = false

  init(running: Bool) {
    if running { pid = 999 }
  }

  var asked: [String] { lock.withLock { calls } }

  private func record(_ call: String) { lock.withLock { calls.append(call) } }

  func snapshot() -> AppSnapshot {
    lock.withLock { pid.map { AppSnapshot(pid: $0, version: "1.30.14", installed: "1.30.14") } ?? .stopped }
  }

  func launch() throws -> Bool {
    record("launch")
    if launchFails { throw AppControlError("no such app") }
    return lock.withLock {
      guard pid == nil else { return false }
      nextPid += 1
      pid = nextPid
      return true
    }
  }

  func askToQuit() throws -> Bool {
    record("quit")
    switch onQuit {
    case .refuses: throw AppControlError("the event could not be sent")
    case .hangs: return snapshot().isRunning
    case .quits: return lock.withLock { pid.map { _ in pid = nil; return true } ?? false }
    }
  }

  func kill(pid victim: Int32) throws -> Bool {
    record("kill \(victim)")
    if survivesKill { return true }
    return lock.withLock {
      guard pid == victim else { return false }
      pid = nil
      return true
    }
  }

  func isGone(pid victim: Int32) -> Bool {
    lock.withLock { pid != victim }
  }
}

/// lines a test's code logged
final class Lines: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []
  private var levelList: [LogLevel] = []

  func add(_ level: LogLevel, _ line: String) {
    lock.withLock {
      levelList.append(level)
      lines.append(line)
    }
  }
  var all: [String] { lock.withLock { lines } }
  var levels: [LogLevel] { lock.withLock { levelList } }
}

let quick = ActionTimings(quitTimeout: 0.3, killGrace: 0.3, poll: 0.01)

/// wait for the action to be over, and give back how it ended
func finished(_ actions: Actions, within seconds: Double = 5) -> ActionRecord? {
  let deadline = Date().addingTimeInterval(seconds)
  while Date() < deadline {
    if let record = actions.current, !record.progress.underWay { return record }
    Thread.sleep(forTimeInterval: 0.01)
  }
  return nil
}
