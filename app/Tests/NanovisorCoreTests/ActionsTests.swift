import FXLog
import Foundation
import Testing

@testable import NanovisorCore

@Suite struct ActionsTests {
  @Test func startLaunchesAStoppedApp() {
    let app = StubApp(running: false)
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    #expect((try? actions.begin(.start).get()) != nil)
    #expect(finished(actions)?.progress == .done(.success("started")))
    #expect(app.asked == ["launch"])
    #expect(app.snapshot().isRunning)
  }

  @Test func startLeavesARunningAppAlone() {
    let app = StubApp(running: true)
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.start)
    #expect(finished(actions)?.progress == .done(.success("already running")))
  }

  @Test func aFailedLaunchFailsTheStart() {
    let app = StubApp(running: false)
    app.launchFails = true
    let lines = Lines()
    let actions = Actions(app: app, timings: quick, log: lines.add)
    _ = actions.begin(.start)
    let record = finished(actions)
    #expect(record?.progress == .done(.failure(ActionFailure("the launch failed: no such app"))))
    #expect(record?.ended != nil)
    #expect(lines.all.last == "action start: FAILED: the launch failed: no such app")
    #expect(lines.levels.last == .error)
  }

  @Test func stopQuitsNicely() {
    let app = StubApp(running: true)
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.stop)
    #expect(finished(actions)?.progress == .done(.success("stopped")))
    #expect(app.asked == ["quit"])
  }

  @Test func stopOfAStoppedAppIsNothing() {
    let app = StubApp(running: false)
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.stop)
    #expect(finished(actions)?.progress == .done(.success("was not running")))
    #expect(app.asked == [])
  }

  @Test func aHungQuitIsKilledAtTheDeadline() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    let lines = Lines()
    let actions = Actions(app: app, timings: quick, log: lines.add)
    let began = Date()
    _ = actions.begin(.stop)
    #expect(finished(actions)?.progress == .done(.success("killed")))
    #expect(Date().timeIntervalSince(began) >= quick.quitTimeout)
    #expect(app.asked == ["quit", "kill 999"])
    #expect(lines.all.contains("action stop: the app did not quit in time; killing pid 999"))
    let kill = lines.all.firstIndex(of: "action stop: the app did not quit in time; killing pid 999")
    #expect(kill.map { lines.levels[$0] } == .warning)
  }

  @Test func aRefusedQuitStillEndsInAKill() {
    let app = StubApp(running: true)
    app.onQuit = .refuses
    let lines = Lines()
    let actions = Actions(app: app, timings: quick, log: lines.add)
    _ = actions.begin(.stop)
    #expect(finished(actions)?.progress == .done(.success("killed")))
    #expect(lines.all.contains { $0.hasPrefix("action stop: the quit was not taken") })
    let refused = lines.all.firstIndex { $0.hasPrefix("action stop: the quit was not taken") }
    #expect(refused.map { lines.levels[$0] } == .warning)
  }

  @Test func aSurvivorOfTheKillFailsTheStop() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    app.survivesKill = true
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.stop)
    #expect(
      finished(actions)?.progress
        == .done(.failure(ActionFailure("the app outlived the kill of pid 999"))))
  }

  @Test func restartStopsThenStarts() {
    let app = StubApp(running: true)
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.restart)
    #expect(finished(actions)?.progress == .done(.success("stopped, then started")))
    #expect(app.asked == ["quit", "launch"])
    #expect(app.snapshot().pid == 1001)
  }

  @Test func aRestartAfterAKillWaitsForThePidToGoThenStarts() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.restart)
    #expect(finished(actions)?.progress == .done(.success("killed, then started")))
    #expect(app.asked == ["quit", "kill 999", "launch"])
  }

  @Test func aFailedStopNeverStarts() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    app.survivesKill = true
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.restart)
    #expect(finished(actions)?.progress.detail == "the app outlived the kill of pid 999")
    #expect(!app.asked.contains("launch"))
  }

  @Test func oneActionAtATime() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.stop)
    guard case .failure(let refusal) = actions.begin(.start) else {
      Issue.record("a second action was let through")
      return
    }
    #expect(refusal.description.hasPrefix("a stop is already under way (stopping)"))
    _ = finished(actions)
    // a finished action blocks nothing
    #expect((try? actions.begin(.start).get()) != nil)
    #expect(finished(actions)?.kind == .start)
  }

  @Test func theProgressIsShownWhileUnderWay() {
    let app = StubApp(running: true)
    app.onQuit = .hangs
    let actions = Actions(app: app, timings: quick, log: { _, _ in })
    _ = actions.begin(.stop)
    Thread.sleep(forTimeInterval: 0.1)
    guard case .stopping(let deadline) = actions.current?.progress else {
      Issue.record("not stopping: \(String(describing: actions.current))")
      return
    }
    #expect(deadline != nil)
    #expect(actions.current?.progress.detail == "stopping")
    _ = finished(actions)
  }

  @Test func theProgressNamesItself() {
    #expect(Progress.starting.name == "starting")
    #expect(Progress.restarting.name == "restarting")
    #expect(Progress.restarting.underWay)
    #expect(!Progress.done(.success("x")).underWay)
  }

  @Test func theLogSaysWhatHappened() {
    let lines = Lines()
    let actions = Actions(app: StubApp(running: true), timings: quick, log: lines.add)
    _ = actions.begin(.restart)
    _ = finished(actions)
    Thread.sleep(forTimeInterval: 0.05)
    #expect(lines.all == ["action restart: begin", "action restart: done: stopped, then started"])
    #expect(lines.levels == [.info, .info])
  }
}
