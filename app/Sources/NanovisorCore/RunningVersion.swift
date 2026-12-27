import Foundation

/// The version of the running instance, as opposed to the one installed on disk.
///
/// The version is read once per pid, the first time that pid is seen, and kept for as long as
/// the pid lives. If the bundle's Info.plist was modified after the instance launched by then,
/// the running version can't be known (an install came after the launch), so there is none:
/// the disk is never guessed from.
public final class RunningVersion: @unchecked Sendable {
  private let lock = NSLock()
  private var pid: Int32?
  private var version: String?

  public init() {}

  /// the instance with this pid has gone: drop what is kept for it
  public func forget(pid: Int32) {
    lock.withLock {
      if self.pid == pid {
        self.pid = nil
        version = nil
      }
    }
  }

  /// the running instance's version: `installed`, `plistModified` (mtime) and `plistChanged`
  /// (inode change time) are the bundle's disk state now; `launched` is when the instance
  /// started. The later of the two times counts: an unzip keeps the build's mtime, but the
  /// install moves the ctime.
  public func of(
    pid: Int32, launched: Date?, installed: String?, plistModified: Date?,
    plistChanged: Date? = nil
  ) -> String? {
    lock.withLock {
      if self.pid == pid { return version }
      self.pid = pid
      if let launched, let touched = [plistModified, plistChanged].compactMap({ $0 }).max(),
        touched <= launched
      {
        version = installed
      } else {
        version = nil
      }
      return version
    }
  }
}
