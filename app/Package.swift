// swift-tools-version: 6.0
import PackageDescription

// FXNanovisor: the app that starts, stops and restarts FXMacroscope at the phone's request.
// The core (HTTP, routes, actions, log setup) is a library of its own so its tests never need the
// GUI, the Keychain or the real FXMacroscope; the app target is the AppKit shell around it.
let package = Package(
  name: "FXNanovisor",
  platforms: [
    // a copy of LSMinimumSystemVersion in Support/Info.plist, the one home; make-app stops when they differ
    .macOS("27.0")
  ],
  products: [
    .executable(name: "FXNanovisor", targets: ["FXNanovisor"])
  ],
  dependencies: [
    // FXLog, the suite's plain logs: fx-scopekit, pinned to a tagged release, never a live checkout
    .package(url: "https://github.com/fjcp-au/fx-scopekit", exact: "30.16.0")
  ],
  targets: [
    .target(
      name: "NanovisorCore",
      dependencies: [.product(name: "FXLog", package: "fx-scopekit")]
    ),
    .executableTarget(
      name: "FXNanovisor",
      dependencies: [
        .target(name: "NanovisorCore"),
        .product(name: "FXLog", package: "fx-scopekit"),
      ]
    ),
    .testTarget(
      name: "NanovisorCoreTests",
      dependencies: [
        .target(name: "NanovisorCore"),
        .product(name: "FXLog", package: "fx-scopekit"),
      ]
    ),
  ]
)
