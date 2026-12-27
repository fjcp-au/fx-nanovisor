import FXLog
import Foundation

/// How the app logs: scopekit's `FXLog` writes `logs/fx-nanovisor/` in the suite's state place
/// (the lines, the file names, the rotation and the 30 days are its); this file picks the level,
/// starts it, and moves the old `fx-nanovisor.log` in once. Never logged: the token, the user's
/// place, any contents.
public enum NanovisorLogging {
  public static let program = "fx-nanovisor"
  /// the `os.Logger` subsystem each line is copied to
  public static let subsystem = "au.fjcp.fx-nanovisor"
  /// the `defaults` key for the level: `defaults write au.fjcp.fx-nanovisor log-level debug`
  public static let defaultsKey = "log-level"
  /// the old log's name, and its one rotated copy
  static let oldNames = ["fx-nanovisor.log", "fx-nanovisor.log.1"]

  /// the level chosen, and the agent a starter named
  public struct Choice: Equatable, Sendable {
    public var level: LogLevel
    public var agent: String?
    /// an unknown level word that was refused (the level then is the default)
    public var refused: String?
  }

  /// `FX_LOG_LEVEL`, else the `defaults` key, else info; an empty or blank value is unset
  /// and an unknown word is refused, with the default used and the word kept to say so
  public static func choose(environment: [String: String], defaults: String?) -> Choice {
    let agent = environment["FX_LOG_AGENT"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let named = agent.flatMap { $0.isEmpty ? nil : $0 }
    do {
      let level = try LogLevel.resolve(flag: environment["FX_LOG_LEVEL"], config: defaults)
      return Choice(level: level, agent: named, refused: nil)
    } catch let error as UnknownLogLevel {
      return Choice(level: .default, agent: named, refused: error.value)
    } catch {
      return Choice(level: .default, agent: named, refused: nil)
    }
  }

  /// where the old log lived: `$XDG_STATE_HOME/fx-nanovisor/` when set (and absolute), else
  /// `~/.local/state/fx-nanovisor/`
  public static func oldDirectory(environment: [String: String], home: URL) -> URL {
    let state =
      environment["XDG_STATE_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
      .map { URL(fileURLWithPath: $0, isDirectory: true) }
      ?? home.appendingPathComponent(".local/state", isDirectory: true)
    return state.appendingPathComponent("fx-nanovisor", isDirectory: true)
  }

  /// move the old log files into the new folder, once: each is named for its first line's time,
  /// or its modification time when that line has none; one already there is left alone. The
  /// old folder goes when it is empty. Gives the new names; never fails.
  @discardableResult
  public static func moveOldLogs(from old: URL, into folder: URL) -> [String] {
    let manager = FileManager.default
    var moved: [String] = []
    for name in oldNames {
      let source = old.appendingPathComponent(name)
      guard manager.fileExists(atPath: source.path) else { continue }
      let time = firstLineTime(source) ?? modificationTime(source)
      guard let time else { continue }
      let target = folder.appendingPathComponent(LogFileStamp.fileName(for: time))
      guard !manager.fileExists(atPath: target.path) else { continue }
      do {
        try manager.createDirectory(
          at: folder, withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
        try manager.moveItem(at: source, to: target)
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        moved.append(target.lastPathComponent)
      } catch {
        continue
      }
    }
    if let rest = try? manager.contentsOfDirectory(atPath: old.path), rest.isEmpty {
      try? manager.removeItem(at: old)
    }
    return moved
  }

  /// the time on a file's first line (`2026-11-09T07:14:42.259+11:00 ...`), when it has one
  static func firstLineTime(_ url: URL) -> LogTime? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 256) else { return nil }
    let text = String(decoding: head, as: UTF8.self)
    let word = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)
    return word.flatMap { LogTime(iso: $0) }
  }

  static func modificationTime(_ url: URL) -> LogTime? {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.modificationDate] as? Date).map { LogTime(date: $0) }
  }

  /// start the log: the level from `FX_LOG_LEVEL` (and `FX_LOG_AGENT`), else `defaults`, else
  /// info; the old log moved in once. Gives the folder, or nil when it could not start (the
  /// app runs on, writing nothing).
  @discardableResult
  public static func start(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    defaults: String? = UserDefaults.standard.string(forKey: defaultsKey),
    home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL? {
    let choice = choose(environment: environment, defaults: defaults)
    do {
      let folder = try LogFolder.mac(program: program, environment: environment, home: home)
      try LogCenter.start(
        program: program, level: choice.level, directory: folder, subsystem: subsystem,
        agent: choice.agent)
      let log = FXLog.Logger(category: "log")
      if let word = choice.refused {
        log.error("log level `\(word)` is not a level; using \(choice.level.word)")
      }
      log.info("logging at \(choice.level.word)")
      let old = oldDirectory(environment: environment, home: home)
      for name in moveOldLogs(from: old, into: folder) {
        log.info("moved the old log in as \(name)")
      }
      return folder
    } catch {
      FileHandle.standardError.write(Data("fx-nanovisor: no log: \(error)\n".utf8))
      return nil
    }
  }
}
