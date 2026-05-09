//
// Monitor.swift — Monitor domain model (Swift-native representation)
//
// Pure model types for the UI layer, decoupled from the Nim bridge serialization.
//

import Foundation

enum MonitorConnectionState: Equatable {
    case connected
    case disconnected
    case degraded
    case error(String)
}

struct DisplayMonitor: Identifiable, Equatable {
    let id: UInt32
    let name: String
    let serial: String
    let vendorId: UInt32
    let productId: UInt32
    let isBuiltin: Bool
    let supportsDdc: Bool
    var brightness: Int          // 0-100
    var targetBrightness: Int    // 0-100
    var connectionState: MonitorConnectionState
    var errorCount: Int

    var brightnessPercent: Double {
        return Double(brightness) / 100.0
    }

    var isAdjustable: Bool {
        return supportsDdc && connectionState == .connected
    }

    var statusIcon: String {
        switch connectionState {
        case .connected:  return "display"
        case .disconnected: return "display.slash"
        case .degraded:   return "exclamationmark.triangle"
        case .error:      return "xmark.circle"
        }
    }

    static func == (lhs: DisplayMonitor, rhs: DisplayMonitor) -> Bool {
        return lhs.id == rhs.id
    }
}

extension DisplayMonitor {
    init(from info: MonitorInfo) {
        self.id = info.id
        self.name = info.name
        self.serial = info.serial
        self.vendorId = info.vendorId
        self.productId = info.productId
        self.isBuiltin = info.isBuiltin
        self.supportsDdc = info.supportsDdc
        self.brightness = Int(info.lastBrightness)
        self.targetBrightness = Int(info.targetBrightness)
        self.errorCount = Int(info.errorCount)

        if !info.connected {
            self.connectionState = .disconnected
        } else if info.errorCount >= 3 {
            self.connectionState = .degraded
        } else {
            self.connectionState = .connected
        }
    }
}
