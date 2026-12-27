import FXLog
import Foundation
import Testing

@testable import NanovisorCore

@Suite struct NanovisorLoggingTests {
  func scratch() throws -> URL {
    // `temporaryDirectory` ignores $TMPDIR on macOS, so honour it here (the sandbox's runs set it)
    let base =
      ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
      ?? FileManager.default.temporaryDirectory
    let dir = base.appendingPathComponent("nanovisor-log-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  @Test func theLevelIsTheEnvironmentsThenTheDefaultsKeyThenInfo() {
    #expect(NanovisorLogging.choose(environment: [:], defaults: nil).level == .info)
    #expect(NanovisorLogging.choose(environment: [:], defaults: "debug").level == .debug)
    #expect(
      NanovisorLogging.choose(environment: ["FX_LOG_LEVEL": "warning"], defaults: "debug").level
        == .warning)
  }

  @Test func anEmptyOrBlankValueIsUnset() {
    #expect(NanovisorLogging.choose(environment: ["FX_LOG_LEVEL": ""], defaults: "debug").level == .debug)
    #expect(NanovisorLogging.choose(environment: ["FX_LOG_LEVEL": "  "], defaults: "trace").level == .trace)
    #expect(NanovisorLogging.choose(environment: [:], defaults: " ").level == .info)
    #expect(NanovisorLogging.choose(environment: ["FX_LOG_AGENT": " "], defaults: nil).agent == nil)
  }

  @Test func anUnknownWordIsRefusedAndNamed() {
    let choice = NanovisorLogging.choose(environment: ["FX_LOG_LEVEL": "loud"], defaults: "debug")
    #expect(choice.level == .info)
    #expect(choice.refused == "loud")
  }

  @Test func theAgentComesFromTheEnvironment() {
    let choice = NanovisorLogging.choose(
      environment: ["FX_LOG_AGENT": "arch/designer"], defaults: nil)
    #expect(choice.agent == "arch/designer")
  }

  @Test func theOldDirectoryFollowsTheXDGStatePlace() {
    let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    #expect(
      NanovisorLogging.oldDirectory(environment: [:], home: home).path
        == "/Users/someone/.local/state/fx-nanovisor")
    #expect(
      NanovisorLogging.oldDirectory(environment: ["XDG_STATE_HOME": "/xdg/state"], home: home).path
        == "/xdg/state/fx-nanovisor")
    // a relative XDG_STATE_HOME is invalid by the spec, and ignored
    #expect(
      NanovisorLogging.oldDirectory(environment: ["XDG_STATE_HOME": "rel"], home: home).path
        == "/Users/someone/.local/state/fx-nanovisor")
  }

  @Test func theOldLogMovesInUnderItsFirstLinesTime() throws {
    let root = try scratch()
    let old = root.appendingPathComponent("old", isDirectory: true)
    let folder = root.appendingPathComponent("logs/fx-nanovisor", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try "2026-11-09T07:14:42.259+11:00 FXNanovisor 1.2.1: starting\n"
      .write(to: old.appendingPathComponent("fx-nanovisor.log"), atomically: true, encoding: .utf8)
    try "2026-11-08T07:00:00.000+11:00 older\n"
      .write(to: old.appendingPathComponent("fx-nanovisor.log.1"), atomically: true, encoding: .utf8)

    let moved = NanovisorLogging.moveOldLogs(from: old, into: folder)
    #expect(moved.sorted() == ["2026-11-08-070000+1100.log", "2026-11-09-071442+1100.log"])
    let text = try String(
      contentsOf: folder.appendingPathComponent("2026-11-09-071442+1100.log"), encoding: .utf8)
    #expect(text.hasSuffix("starting\n"))
    // the old folder is gone once empty, and a second run moves nothing
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(NanovisorLogging.moveOldLogs(from: old, into: folder).isEmpty)
  }

  @Test func aFileWithNoReadableFirstLineIsNamedForItsModificationTime() throws {
    let root = try scratch()
    let old = root.appendingPathComponent("old", isDirectory: true)
    let folder = root.appendingPathComponent("logs/fx-nanovisor", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    let file = old.appendingPathComponent("fx-nanovisor.log")
    try "not a time\n".write(to: file, atomically: true, encoding: .utf8)
    let when = Date(timeIntervalSince1970: 1_794_168_882)
    try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: file.path)

    let moved = NanovisorLogging.moveOldLogs(from: old, into: folder)
    #expect(moved == [LogFileStamp.fileName(for: LogTime(date: when))])
  }

  @Test func aFileAlreadyThereIsNotOverwritten() throws {
    let root = try scratch()
    let old = root.appendingPathComponent("old", isDirectory: true)
    let folder = root.appendingPathComponent("logs/fx-nanovisor", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let source = old.appendingPathComponent("fx-nanovisor.log")
    try "2026-11-09T07:14:42.259+11:00 mine\n".write(to: source, atomically: true, encoding: .utf8)
    let target = folder.appendingPathComponent("2026-11-09-071442+1100.log")
    try "theirs\n".write(to: target, atomically: true, encoding: .utf8)

    #expect(NanovisorLogging.moveOldLogs(from: old, into: folder).isEmpty)
    #expect(try String(contentsOf: target, encoding: .utf8) == "theirs\n")
    #expect(FileManager.default.fileExists(atPath: source.path))
  }

  @Test func startWritesTheLogInTheSuitesFolder() throws {
    let home = try scratch()
    let old = home.appendingPathComponent(".local/state/fx-nanovisor", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    // an hour ago, in a fixed +11:00 offset: recent, so the 30-day cleanup keeps it, whatever the
    // date or the machine's zone
    let first = LogTime(date: Date().addingTimeInterval(-3600), offset: 11 * 3600)
    try "\(first.isoMillis) old\n"
      .write(to: old.appendingPathComponent("fx-nanovisor.log"), atomically: true, encoding: .utf8)

    let folder = try #require(NanovisorLogging.start(environment: [:], defaults: "debug", home: home))
    #expect(folder.path == home.appendingPathComponent(".local/state/fx-agents/logs/fx-nanovisor").path)
    FXLog.Logger(category: "test").debug("hello")
    LogCenter.flush()
    let text = try String(
      contentsOf: folder.appendingPathComponent("current.log"), encoding: .utf8)
    #expect(text.contains(" debug pid "))
    #expect(text.contains(" test: hello\n"))
    #expect(text.contains(" log: logging at debug\n"))
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appendingPathComponent(first.stamp + ".log").path))
  }
}
