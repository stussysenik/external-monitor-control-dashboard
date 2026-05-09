//
// ContentView.swift — Main window
//
// Elm-ui layout principles: explicit spacing, column/row hierarchy,
// no hidden constraints. Every visual element declares its own space.
//

import SwiftUI

private enum S { // Spacing scale
    static let xs: CGFloat  = 4
    static let sm: CGFloat  = 8
    static let md: CGFloat  = 12
    static let lg: CGFloat  = 16
    static let xl: CGFloat  = 24
    static let xxl: CGFloat = 32
}

struct ContentView: View {
    @StateObject private var vm = MonitorViewModel()

    var body: some View {
        VStack(spacing: 0) {
            headerView
            Divider()

            if let err = vm.errorMessage {
                errorBanner(err)
                Divider()
            }

            if vm.externalMonitors.isEmpty {
                emptyView
            } else {
                monitorList
                Divider()
                footerView
            }
        }
        .frame(minHeight: 200)
        .onAppear { vm.startMonitoring() }
    }

    // ── headerView ─────────────────────────────────────────────────────

    private var headerView: some View {
        HStack(spacing: S.sm) {
            Image(systemName: "display")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.blue)

            Text("External Monitor Control")
                .font(.system(size: 14, weight: .semibold))

            Spacer()

            if vm.isScanning {
                ProgressView()
                    .scaleEffect(0.65)
                    .frame(width: 16, height: 16)
            }

            Button { vm.refresh() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .disabled(vm.isScanning)
        }
        .padding(.horizontal, S.lg)
        .padding(.vertical, S.md)
    }

    // ── errorBanner ────────────────────────────────────────────────────

    private func errorBanner(_ msg: String) -> some View {
        HStack(spacing: S.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 12))

            Text(msg)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer()

            Button("Dismiss") { vm.errorMessage = nil }
                .font(.system(size: 11))
        }
        .padding(.horizontal, S.lg)
        .padding(.vertical, S.sm)
        .background(Color.orange.opacity(0.05))
    }

    // ── emptyView ──────────────────────────────────────────────────────

    private var emptyView: some View {
        VStack(spacing: S.lg) {
            Spacer()

            Image(systemName: "display.slash")
                .font(.system(size: 36))
                .foregroundStyle(.quaternary)

            VStack(spacing: S.xs) {
                Text("No External Monitors Detected")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("Connect a display with DDC/CI enabled")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }

            Button("Scan Again") { vm.refresh() }
                .controlSize(.small)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(S.xl)
    }

    // ── monitorList ────────────────────────────────────────────────────

    private var monitorList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(vm.externalMonitors) { m in
                    monitorRow(m)
                    if m.id != vm.externalMonitors.last?.id {
                        Divider().padding(.leading, 52)
                    }
                }
            }
        }
    }

    // ── monitorRow ─────────────────────────────────────────────────────

    private func monitorRow(_ m: DisplayMonitor) -> some View {
        HStack(spacing: S.md) {
            // Icon
            Group {
                switch m.connectionState {
                case .connected:
                    Image(systemName: m.supportsDdc ? "display" : "display.trianglebadge.exclamationmark")
                        .foregroundStyle(m.supportsDdc ? .blue : .orange)
                case .disconnected:
                    Image(systemName: "display.slash").foregroundStyle(.tertiary)
                case .degraded:
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                case .error:
                    Image(systemName: "xmark.circle").foregroundStyle(.red)
                }
            }
            .frame(width: 24, height: 24)

            // Content
            VStack(spacing: S.xs) {
                // Name + badge + %
                HStack(spacing: S.sm) {
                    Text(m.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(m.isAdjustable ? .primary : .secondary)

                    if !m.supportsDdc && m.connectionState == .connected {
                        statusBadge("no DDC/CI", color: .orange)
                    }

                    if m.connectionState == .disconnected {
                        statusBadge("disconnected", color: .secondary)
                    }

                    Spacer()

                    Text("\(m.brightness)%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                // Slider
                Slider(value: Binding(
                    get: { Double(m.brightness) },
                    set: { vm.setBrightness(for: m, to: $0) }
                ), in: 0...100, step: 1)
                .disabled(!m.isAdjustable)
            }
        }
        .padding(.horizontal, S.lg)
        .padding(.vertical, S.md)
    }

    private func statusBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(color.opacity(0.1))
            )
    }

    // ── footerView (only when monitors present) ────────────────────────

    private var footerView: some View {
        HStack(spacing: S.sm) {
            Image(systemName: "sun.max")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))

            Slider(value: $vm.masterBrightness, in: 0...100, step: 1)
                .frame(width: 100)
                .controlSize(.mini)

            Spacer()

            Text("\(vm.externalMonitors.count) monitor\(vm.externalMonitors.count == 1 ? "" : "s")")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Button("Apply to All") {
                vm.setAllBrightness(to: vm.masterBrightness)
            }
            .font(.system(size: 10))
            .controlSize(.small)
        }
        .padding(.horizontal, S.lg)
        .padding(.vertical, S.sm)
    }
}

#Preview { ContentView() }
