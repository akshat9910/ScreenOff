// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ScreenOff",
    platforms: [.macOS(.v13)],
    targets: [
        // Shared display-control core, used by the app and both helper tools.
        .target(name: "DisplayKit"),
        // Menu bar app.
        .executableTarget(name: "ScreenOff", dependencies: ["DisplayKit"]),
        // Crash failsafe: re-enables the panel if the app dies while it is off.
        .executableTarget(name: "ScreenOffWatchdog", dependencies: ["DisplayKit"]),
        // Last-resort command line rescue tool.
        .executableTarget(name: "ScreenOffFix", dependencies: ["DisplayKit"]),
    ]
)
