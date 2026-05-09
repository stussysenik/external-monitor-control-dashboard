//
// MonitorControlApp.swift — macOS app entry point
//
// Single-window app + menu bar extra. Uses @_silgen_name to call
// the Nim dynamic library which wraps the C DDC/CI bridge.
//

import SwiftUI

@main
struct MonitorControlApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    // Bring window to front on first open
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 420, height: 360)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra("Monitor Control", systemImage: "display") {
            MenuBarView()
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Menu Bar Extra (compact view)

struct MenuBarView: View {
    @StateObject private var bridge = NimBridge.shared
    @State private var sliderCache: [UInt32: Double] = [:]

    var activeMonitors: [MonitorInfo] {
        bridge.monitors.filter { $0.connected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if activeMonitors.isEmpty {
                Text("No external monitors")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ForEach(activeMonitors) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Slider(value: Binding(
                                get: { sliderCache[m.id] ?? Double(m.lastBrightness) },
                                set: { v in
                                    sliderCache[m.id] = v
                                    bridge.setBrightness(displayId: m.id, level: UInt32(v))
                                }
                            ), in: 0...100, step: 1)
                            .frame(width: 140)
                            .disabled(!m.supportsDdc)

                            Text("\(Int(sliderCache[m.id] ?? Double(m.lastBrightness)))%")
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 30, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .onAppear {
                        if sliderCache[m.id] == nil {
                            sliderCache[m.id] = Double(m.lastBrightness)
                        }
                    }
                }
            }

            Divider().padding(.horizontal, 4)

            Button("Open Dashboard") {
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows {
                    window.makeKeyAndOrderFront(nil)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .font(.caption)
            .keyboardShortcut("q")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
        .frame(width: 260)
        .onAppear { bridge.initialize() }
    }
}
