import AppKit
import SwiftUI

/// The app's shell: one small status window, floating above other windows (closing it keeps
/// the app serving; a click on the Dock icon brings it back), the same lines in the Dock menu, and a menu bar with Quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model: Nanovisor
  private var window: NSWindow?
  /// keeps App Nap from slowing the server while the app sits in the background
  private var activity: NSObjectProtocol?

  init(model: Nanovisor) {
    self.model = model
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // always the app's own colours (dark background, brighter text), whatever the system's appearance
    NSApp.appearance = NSAppearance(named: .darkAqua)
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "serving the phone's requests to start, stop and restart FXMacroscope")
    ProcessInfo.processInfo.disableAutomaticTermination("serving the phone")
    NSApp.mainMenu = Self.mainMenu()
    showWindow()
    model.start()
  }

  func applicationWillTerminate(_ notification: Notification) {
    model.stop()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    showWindow()
    return true
  }

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    for line in [model.servingLine, model.appLine, model.actionLine] {
      let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
      item.isEnabled = false
      menu.addItem(item)
    }
    menu.addItem(.separator())
    menu.addItem(
      NSMenuItem(title: "Show Status", action: #selector(showStatus(_:)), keyEquivalent: ""))
    return menu
  }

  @objc func showStatus(_ sender: Any?) {
    showWindow()
  }

  private func showWindow() {
    if window == nil {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      window.title = "FXNanovisor"
      window.isReleasedWhenClosed = false
      // above every other app's windows, active or not, so the user can keep an eye on it
      window.level = .floating
      window.hidesOnDeactivate = false
      window.contentView = NSHostingView(rootView: StatusView(model: model))
      window.center()
      window.setFrameAutosaveName("FXNanovisor status")
      self.window = window
    }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  private static func mainMenu() -> NSMenu {
    let main = NSMenu()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "About FXNanovisor",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Hide FXNanovisor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Quit FXNanovisor", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let appItem = NSMenuItem()
    appItem.submenu = appMenu
    main.addItem(appItem)

    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(
      withTitle: "Show Status", action: #selector(AppDelegate.showStatus(_:)), keyEquivalent: "0")
    windowMenu.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(
      withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let windowItem = NSMenuItem()
    windowItem.submenu = windowMenu
    main.addItem(windowItem)
    NSApp.windowsMenu = windowMenu
    return main
  }
}
