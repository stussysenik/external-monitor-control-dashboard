//
// NimBridge.swift — Background-threaded C interop bridge
//
// All Nim/C calls run on a background serial queue to avoid
// blocking the main thread (IOKit can take 100ms+).
// Results are dispatched back to @Published on the main actor.
//

import Foundation

// MARK: - C Function Declarations (linked from libmonitor_control_nim.dylib)

@_silgen_name("nimInitialize")
func nimInitialize() -> Int32

@_silgen_name("nimMonitorsJson")
func nimMonitorsJson() -> UnsafePointer<CChar>

@_silgen_name("nimSetBrightness")
func nimSetBrightness(_ displayId: UInt32, _ level: UInt32) -> Int32

@_silgen_name("nimGetBrightness")
func nimGetBrightness(_ displayId: UInt32, _ outLevel: UnsafeMutablePointer<UInt32>) -> Int32

// MARK: - Swift Model Type

struct MonitorInfo: Codable, Identifiable {
    let id: UInt32
    let name: String
    let serial: String
    let vendorId: UInt32
    let productId: UInt32
    let isBuiltin: Bool
    let supportsDdc: Bool
    let lastBrightness: UInt32
    let targetBrightness: UInt32
    let connected: Bool
    let errorCount: Int32
}

// MARK: - NimBridge (ObservableObject, background-threaded)

final class NimBridge: ObservableObject {
    static let shared = NimBridge()

    @Published var monitors: [MonitorInfo] = []
    @Published var isInitialized = false
    @Published var errorMessage: String?

    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.monitorcontrol.nimbridge", qos: .userInitiated)

    private init() {}

    // ── Init (background) ──────────────────────────────────────────

    func initialize() {
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = nimInitialize()
            DispatchQueue.main.async {
                if result != 0 {
                    self.errorMessage = "Monitor system init failed (code \(result))"
                } else {
                    self.isInitialized = true
                    self.refreshMonitors()
                    self.startPolling()
                }
            }
        }
    }

    private func startPolling() {
        DispatchQueue.main.async { [weak self] in
            self?.timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.refreshMonitors()
            }
        }
    }

    // ── Refresh (background) ───────────────────────────────────────

    func refreshMonitors() {
        queue.async { [weak self] in
            guard let self = self, self.isInitialized else { return }

            let jsonPtr = nimMonitorsJson()
            let jsonString = String(cString: jsonPtr)

            guard let jsonData = jsonString.data(using: .utf8) else {
                DispatchQueue.main.async { self.errorMessage = "Data parse error" }
                return
            }

            do {
                let decoded = try JSONDecoder().decode([MonitorInfo].self, from: jsonData)
                DispatchQueue.main.async {
                    self.monitors = decoded
                    self.errorMessage = nil
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "Decode: \(error.localizedDescription)"
                }
            }
        }
    }

    // ── Set Brightness (background) ────────────────────────────────

    func setBrightness(displayId: UInt32, level: UInt32) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = nimSetBrightness(displayId, level)

            DispatchQueue.main.async {
                if result != 0 {
                    self.errorMessage = "Set brightness failed"
                } else {
                    // Optimistic UI update
                    if let idx = self.monitors.firstIndex(where: { $0.id == displayId }) {
                        self.monitors[idx] = MonitorInfo(
                            id: self.monitors[idx].id,
                            name: self.monitors[idx].name,
                            serial: self.monitors[idx].serial,
                            vendorId: self.monitors[idx].vendorId,
                            productId: self.monitors[idx].productId,
                            isBuiltin: self.monitors[idx].isBuiltin,
                            supportsDdc: self.monitors[idx].supportsDdc,
                            lastBrightness: level,
                            targetBrightness: level,
                            connected: self.monitors[idx].connected,
                            errorCount: self.monitors[idx].errorCount
                        )
                    }
                }
            }
        }
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
    }
}
