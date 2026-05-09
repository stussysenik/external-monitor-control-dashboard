# MonitorControl

> macOS app to control external monitor brightness via DDC/CI — built with a polyglot four-layer architecture.

## What It Does

**MonitorControl** lets you adjust the brightness of external monitors (DisplayPort, HDMI, DVI, USB-C/Thunderbolt) directly from macOS — without touching the monitor's physical buttons. It communicates with displays over the [VESA DDC/CI protocol](https://en.wikipedia.org/wiki/Display_Data_Channel) via the I²C bus exposed by IOKit.

### Features

- Per-monitor brightness sliders with real-time feedback
- Menu bar extra for quick access without opening the window
- Master brightness control (apply to all monitors at once)
- Monitor connection state tracking (connected, disconnected, degraded, error)
- Smooth brightness transitions with easing curves
- Gamma correction for perceptual brightness
- Preset brightness levels (Dim, Reading, Standard, Bright, Full)
- Error recovery with exponential backoff — survives monitor sleep/wake
- 2-second auto-polling keeps the UI in sync with actual monitor state

## How It Works

```
┌──────────────────────────────────────────────────────────────┐
│  Layer 4: SwiftUI                                            │
│  MonitorControl.app — Dashboard window + Menu Bar extra       │
│  ContentView, MonitorViewModel, NimBridge (ObservableObject) │
├──────────────────────────────────────────────────────────────┤
│  Layer 3: Nim                                                │
│  libmonitor_control_nim.dylib — FFI orchestration            │
│  Type-safe wrappers around C, JSON serialization,            │
│  exports C-compatible entry points for Swift via dynlib      │
├──────────────────────────────────────────────────────────────┤
│  Layer 2: OCaml                                              │
│  Core algorithms — brightness easing, gamma correction,      │
│  VCP protocol type-safety, monitor state machines with       │
│  exponential backoff recovery                                │
├──────────────────────────────────────────────────────────────┤
│  Layer 1: C                                                  │
│  libddc_ci.dylib — DDC/CI IOKit hardware bridge              │
│  I²C communication via IOKit, EDID parsing, raw VCP          │
│  get/set commands over Display Data Channel                  │
└──────────────────────────────────────────────────────────────┘
```

### Data Flow

1. **SwiftUI** binds sliders to `@Published` properties in `MonitorViewModel`
2. The **ViewModel** debounces slider input (80ms) and calls `NimBridge.setBrightness()`
3. `NimBridge` runs all C interop on a **background serial queue** (IOKit calls can block 100ms+)
4. **Nim** receives the call via `@_silgen_name` FFI, dispatches to typed Nim procedures
5. Nim's `ddc_bridge.nim` forwards to the **C library** (`libddc_ci.dylib`)
6. **C bridge** (`ddc_ci.c`) opens an IOKit service connection, sends a DDC/CI `SetVCP` command over I²C, and returns the status
7. Results bubble back up: C → Nim → JSON → Swift → `@Published` → SwiftUI re-renders

### State Machine (per monitor)

```
Connected ──→ Polling ──→ Synced
                │
                ├── (success) ──→ Synced
                └── (failure x3) ──→ Degraded (backoff polling)
                                      │
Disconnected ←── (monitor unplugged) ─┘
```

The **OCaml core** (`state_machine.ml`) defines the formal state machine with exponential backoff — after 3 consecutive DDC failures, the monitor enters `Degraded` state and polls with increasing intervals (500ms → 1s → 2s → ... up to 30s). The Nim layer mirrors this logic for production use.

## Project Structure

```
.
├── bridge/                    # Layer 1: C DDC/CI bridge
│   ├── ddc_ci.c               #   IOKit DDC/CI implementation
│   └── ddc_ci.h               #   Public C API header
├── core/                      # Layer 2: OCaml core algorithms
│   ├── brightness.ml          #   Easing curves, gamma correction, presets
│   ├── state_machine.ml       #   Monitor lifecycle state machine
│   ├── vcp.ml                 #   VESA VCP protocol type-safety
│   ├── test_core.ml           #   Unit tests
│   ├── dune                   #   OCaml build config
│   └── dune-project           #   OCaml project manifest
├── nim/                       # Layer 3: Nim FFI orchestration
│   ├── monitor_control.nim    #   Monitor registry, C-exported API
│   ├── ddc_bridge.nim         #   Type-safe C FFI wrappers
│   └── config.nims            #   Nim build configuration
├── swift/                     # Layer 4: SwiftUI macOS app
│   ├── Package.swift          #   Swift package manifest
│   └── MonitorControl/
│       ├── MonitorControlApp.swift  # App entry + menu bar
│       ├── ContentView.swift        # Dashboard window
│       ├── Models/Monitor.swift     # Domain model
│       ├── ViewModels/MonitorViewModel.swift  # ViewModel layer
│       └── Bridge/NimBridge.swift   # Background-threaded C interop
├── Makefile                   # Top-level build orchestration
└── README.md
```

## Building

### Prerequisites

- macOS 15+ (Sequoia) or later
- Xcode Command Line Tools (`xcode-select --install`)
- [Nim](https://nim-lang.org/) compiler (`brew install nim`)
- [OCaml](https://ocaml.org/) with dune (`brew install ocaml dune`)

### Quick Start

```bash
# Build everything — produces MonitorControl.app in build/
make all

# Launch the app
open build/MonitorControl.app
```

### Build Individual Layers

```bash
make bridge   # Build C DDC/CI library only
make core     # Build OCaml core algorithms
make test     # Run OCaml core tests
make nim      # Build Nim dynamic library
make swift    # Build SwiftUI application
make clean    # Remove all build artifacts
```

## Requirements for Your Monitor

- Monitor must support **DDC/CI** (most modern external monitors do)
- DDC/CI must be **enabled** in the monitor's on-screen menu (some monitors disable it by default)
- Connected via DisplayPort, HDMI, DVI, or USB-C/Thunderbolt
- Built-in displays (MacBook screens) are detected but not controlled — use macOS system brightness instead

## Design Philosophy

- **Elm-UI inspired layout**: explicit spacing scale, column/row hierarchy, no hidden constraints
- **All C interop on background threads**: IOKit DDC calls can take 100ms+; the UI never blocks
- **Type-safe at every boundary**: OCaml types → Nim typed wrappers → Swift Codable structs
- **Defense in depth**: each layer validates inputs and handles errors independently
- **Optimistic UI updates**: slider snaps immediately, DDC write happens in background

## License

MIT
