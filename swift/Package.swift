// swift-tools-version: 6.0
//
// Package.swift — Swift package manifest for MonitorControl
//
// Links against the Nim dynamic library (libmonitor_control_nim.dylib)
// and the C bridge library (libddc_ci.dylib) for full-stack DDC/CI control.
//

import PackageDescription

let package = Package(
    name: "MonitorControl",
    platforms: [
        .macOS(.v15)
    ],
    targets: [
        .executableTarget(
            name: "MonitorControl",
            path: "MonitorControl",
            sources: [
                "MonitorControlApp.swift",
                "ContentView.swift",
                "Models/Monitor.swift",
                "ViewModels/MonitorViewModel.swift",
                "Bridge/NimBridge.swift"
            ],
            linkerSettings: [
                // Link against the Nim plumbing dynamic library
                .unsafeFlags([
                    "-L\(packageRoot)/nim",
                    "-lmonitor_control_nim"
                ]),
                // Link against the C bridge
                .unsafeFlags([
                    "-L\(packageRoot)/bridge",
                    "-lddc_ci"
                ]),
                // Frameworks needed by the bridge
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics")
            ]
        )
    ]
)

/// Helper to resolve the project root (where Package.swift lives)
var packageRoot: String {
    return FileManager.default.currentDirectoryPath
}
