//
// MonitorViewModel.swift — Observable ViewModel
//
// Bridges NimBridge data → SwiftUI views. Handles user input
// with debounced DDC writes and optimistic UI updates.
//

import Foundation
import Combine

@MainActor
final class MonitorViewModel: ObservableObject {
    @Published var monitors: [DisplayMonitor] = []
    @Published var errorMessage: String?
    @Published var isScanning = false
    @Published var masterBrightness: Double = 50

    private let bridge = NimBridge.shared
    private var cancellables = Set<AnyCancellable>()
    private var debounceTasks: [UInt32: Task<Void, Never>] = [:]

    init() {
        bridge.$monitors
            .receive(on: DispatchQueue.main)
            .map { $0.map { DisplayMonitor(from: $0) } }
            .assign(to: &$monitors)

        bridge.$errorMessage
            .receive(on: DispatchQueue.main)
            .assign(to: &$errorMessage)

        bridge.$isInitialized
            .receive(on: DispatchQueue.main)
            .sink { [weak self] initialized in
                if initialized {
                    self?.bridge.refreshMonitors()
                }
            }
            .store(in: &cancellables)
    }

    func startMonitoring() {
        bridge.initialize()
    }

    func stopMonitoring() {
        bridge.shutdown()
    }

    func refresh() {
        guard bridge.isInitialized else { return }
        isScanning = true
        bridge.refreshMonitors()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.isScanning = false
        }
    }

    func setBrightness(for monitor: DisplayMonitor, to level: Double) {
        let clamped = UInt32(max(0, min(100, Int(level))))

        debounceTasks[monitor.id]?.cancel()

        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000) // 80ms debounce
            guard !Task.isCancelled, let self = self else { return }

            await MainActor.run {
                if let idx = self.monitors.firstIndex(where: { $0.id == monitor.id }) {
                    self.monitors[idx].brightness = Int(clamped)
                    self.monitors[idx].targetBrightness = Int(clamped)
                }
            }

            self.bridge.setBrightness(displayId: monitor.id, level: clamped)
        }
        debounceTasks[monitor.id] = task
    }

    func setAllBrightness(to level: Double) {
        let clamped = UInt32(max(0, min(100, Int(level))))
        for monitor in monitors where monitor.isAdjustable {
            bridge.setBrightness(displayId: monitor.id, level: clamped)
        }
        masterBrightness = level
    }

    var externalMonitors: [DisplayMonitor] {
        monitors.filter { !$0.isBuiltin }
    }
}
