import Foundation
import Testing

@testable import NanovisorCore

@Suite struct RunningVersionTests {
  let launched = Date(timeIntervalSince1970: 1000)

  @Test func aPidKeepsItsVersionAfterTheBundleChangesOnDisk() {
    let tracker = RunningVersion()
    #expect(
      tracker.of(pid: 7, launched: launched, installed: "1.127.0", plistModified: launched - 5)
        == "1.127.0")
    // an install replaces the bundle while pid 7 lives
    #expect(
      tracker.of(pid: 7, launched: launched, installed: "1.128.0", plistModified: launched + 60)
        == "1.127.0")
  }

  @Test func aPidFirstSeenAfterTheBundleChangedHasNoVersion() {
    let tracker = RunningVersion()
    #expect(
      tracker.of(pid: 7, launched: launched, installed: "1.128.0", plistModified: launched + 60)
        == nil)
    // and stays unknown, even if the disk looks older later
    #expect(
      tracker.of(pid: 7, launched: launched, installed: "1.128.0", plistModified: launched - 1)
        == nil)
  }

  @Test func aNewPidIsReadAnew() {
    let tracker = RunningVersion()
    _ = tracker.of(pid: 7, launched: launched, installed: "1.127.0", plistModified: launched - 5)
    #expect(
      tracker.of(
        pid: 8, launched: launched + 100, installed: "1.128.0", plistModified: launched + 60)
        == "1.128.0")
  }

  @Test func anUnknownLaunchOrPlistDateGivesNoVersion() {
    #expect(
      RunningVersion().of(pid: 1, launched: nil, installed: "1", plistModified: launched) == nil)
    #expect(
      RunningVersion().of(pid: 1, launched: launched, installed: "1", plistModified: nil) == nil)
  }

  @Test func aChangeTimeAfterTheLaunchGivesNoVersionWhateverTheMtime() {
    // the install unpacked a bundle with the build's old mtime, but moved the ctime
    #expect(
      RunningVersion().of(
        pid: 1, launched: launched, installed: "1.128.0", plistModified: launched - 60,
        plistChanged: launched + 30) == nil)
    #expect(
      RunningVersion().of(
        pid: 1, launched: launched, installed: "1.127.0", plistModified: launched - 60,
        plistChanged: launched - 30) == "1.127.0")
  }

  @Test func aLaunchRecordedAtOnceKeepsItsVersionThroughALaterInstall() {
    let tracker = RunningVersion()
    // the launch notification: recorded before any status request
    _ = tracker.of(pid: 7, launched: launched, installed: "1.127.0", plistModified: launched - 5)
    // an install, then the first status request
    #expect(
      tracker.of(
        pid: 7, launched: launched, installed: "1.128.0", plistModified: launched - 5,
        plistChanged: launched + 60) == "1.127.0")
  }

  @Test func aForgottenPidIsReadAnewIfItReturns() {
    let tracker = RunningVersion()
    _ = tracker.of(pid: 7, launched: launched, installed: "1.127.0", plistModified: launched - 5)
    tracker.forget(pid: 7)
    #expect(
      tracker.of(
        pid: 7, launched: launched, installed: "1.128.0", plistModified: launched - 5)
        == "1.128.0")
  }

  @Test func theStatusCarriesInstalledBesideVersion() {
    #expect(AppSnapshot(pid: 1, version: nil, installed: "1.128.0").installed == "1.128.0")
  }
}
