import Foundation

/// FXMacroscope's bundle id: the one app FXNanovisor knows, found by it wherever it is
/// installed.
public let appBundleID = "au.fjcp.fx-macroscope1"

/// What one look at the app found.
public struct AppSnapshot: Sendable, Equatable {
  /// the app's process, when it is running
  public var pid: Int32?
  /// the running instance's version (see `RunningVersion`), when it can be known
  public var version: String?
  /// the version of the bundle on disk, read afresh; differs from `version` (or `version`
  /// is absent) when a relaunch is waiting
  public var installed: String?

  public init(pid: Int32?, version: String? = nil, installed: String? = nil) {
    self.pid = pid
    self.version = version
    self.installed = installed
  }

  public static let stopped = AppSnapshot(pid: nil)

  public var isRunning: Bool { pid != nil }
}

/// The app, as the actions drive it: looked at, launched, asked to quit, killed. The real
/// one uses NSRunningApplication and NSWorkspace; the tests' stub records what it was asked
/// and never touches the real app.
public protocol AppControl: Sendable {
  /// is the app running now, and what version
  func snapshot() -> AppSnapshot

  /// launch the app; `true` when it was launched now, `false` when it was already running
  func launch() throws -> Bool

  /// ask the app to quit, without waiting on its answer (a quit Apple Event, which
  /// FXMacroscope takes without its confirmation when it comes from another app); `true`
  /// when it was running and was asked
  func askToQuit() throws -> Bool

  /// kill the process outright (SIGKILL); `true` when something was killed
  func kill(pid: Int32) throws -> Bool

  /// is this process gone (exited, and no longer listed as the app)?
  func isGone(pid: Int32) -> Bool
}

/// An error an AppControl throws, with its own words.
public struct AppControlError: Error, CustomStringConvertible, Equatable {
  public let description: String
  public init(_ description: String) { self.description = description }
}
