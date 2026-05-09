#
# Makefile — Modular software factory for external monitor control
#
# Four-layer architecture:
#   Layer 4: SwiftUI  — Visual rendering (MonitorControl.app)
#   Layer 3: Nim      — Plumbing / FFI orchestration
#   Layer 2: OCaml    — Core algorithms, state machine
#   Layer 1: C        — DDC/CI IOKit hardware bridge
#
# Build targets:
#   make all     — Build everything and produce MonitorControl.app
#   make bridge  — Build only the C DDC/CI library
#   make core    — Build OCaml core + run tests
#   make nim     — Build Nim dynamic library
#   make swift   — Build SwiftUI application
#   make clean   — Remove all build artifacts
#   make test    — Run OCaml core tests
#

.PHONY: all bridge core nim swift clean test

PROJECT_ROOT := $(shell pwd)
BUILD_DIR    := $(PROJECT_ROOT)/build
BRIDGE_DIR   := $(PROJECT_ROOT)/bridge
CORE_DIR     := $(PROJECT_ROOT)/core
NIM_DIR      := $(PROJECT_ROOT)/nim
SWIFT_DIR    := $(PROJECT_ROOT)/swift

# ── Flags ────────────────────────────────────────────────────────────────

CC       := clang
SDK      := $(shell xcrun --sdk macosx --show-sdk-path)
CFLAGS   := -Wall -O2 -fPIC \
            -isysroot $(SDK) \
            -F$(SDK)/System/Library/Frameworks \
            -framework IOKit \
            -framework CoreGraphics \
            -framework CoreFoundation

NIM      := nim
NIMFLAGS := --verbosity:0 --hints:off

SWIFT    := swift
SWIFTC   := swiftc

# ── Targets ──────────────────────────────────────────────────────────────

all: bridge nim swift
	@echo ""
	@echo "✓ Build complete — MonitorControl.app in $(BUILD_DIR)/"
	@echo "  Launch: open $(BUILD_DIR)/MonitorControl.app"
	@echo "  Or run: $(BUILD_DIR)/MonitorControl.app/Contents/MacOS/MonitorControl"

# ── Layer 1: C Bridge ───────────────────────────────────────────────────

bridge: $(BUILD_DIR)/libddc_ci.dylib

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/libddc_ci.dylib: $(BRIDGE_DIR)/ddc_ci.c $(BRIDGE_DIR)/ddc_ci.h | $(BUILD_DIR)
	@echo "  [C]     Building DDC/CI bridge library..."
	$(CC) $(CFLAGS) -dynamiclib \
		-o $(BUILD_DIR)/libddc_ci.dylib \
		-install_name @rpath/libddc_ci.dylib \
		$(BRIDGE_DIR)/ddc_ci.c

# ── Layer 2: OCaml Core ─────────────────────────────────────────────────

core:
	@echo "  [OCaml] Building core algorithms..."
	cd $(CORE_DIR) && dune build
	@echo "  [OCaml] Core built successfully."

test: core
	@echo "  [OCaml] Running core tests..."
	cd $(CORE_DIR) && dune exec ./test_core.exe

# ── Layer 3: Nim Plumbing ────────────────────────────────────────────────

nim: bridge $(BUILD_DIR)/libmonitor_control_nim.dylib

$(BUILD_DIR)/libmonitor_control_nim.dylib: \
		$(NIM_DIR)/monitor_control.nim \
		$(NIM_DIR)/ddc_bridge.nim \
		$(NIM_DIR)/config.nims \
		$(BUILD_DIR)/libddc_ci.dylib | $(BUILD_DIR)
	@echo "  [Nim]   Building plumbing dynamic library..."
	cd $(NIM_DIR) && $(NIM) c $(NIMFLAGS) \
		--outdir:$(BUILD_DIR) \
		--passL:"-L$(BUILD_DIR)" \
		--passL:"-lddc_ci" \
		--passL:"-framework IOKit" \
		--passL:"-framework CoreGraphics" \
		--passC:"-I$(BRIDGE_DIR)" \
		--app:lib \
		--opt:speed \
		--threads:on \
		monitor_control.nim
	@echo "  [Nim]   Nim dynamic library built."

# ── Layer 4: SwiftUI App ─────────────────────────────────────────────────

swift: nim $(BUILD_DIR)/MonitorControl.app

$(BUILD_DIR)/MonitorControl.app: \
		$(SWIFT_DIR)/MonitorControl/MonitorControlApp.swift \
		$(SWIFT_DIR)/MonitorControl/ContentView.swift \
		$(SWIFT_DIR)/MonitorControl/Models/Monitor.swift \
		$(SWIFT_DIR)/MonitorControl/ViewModels/MonitorViewModel.swift \
		$(SWIFT_DIR)/MonitorControl/Bridge/NimBridge.swift \
		$(BUILD_DIR)/libmonitor_control_nim.dylib \
		$(BUILD_DIR)/libddc_ci.dylib | $(BUILD_DIR)
	@echo "  [Swift] Building MonitorControl..."
	$(SWIFTC) \
		-target arm64-apple-macos26.0 \
		-sdk $(SDK) \
		-L$(BUILD_DIR) \
		-lmonitor_control_nim \
		-lddc_ci \
		-framework IOKit \
		-framework CoreGraphics \
		-framework SwiftUI \
		-framework AppKit \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-o $(BUILD_DIR)/MonitorControl \
		$(SWIFT_DIR)/MonitorControl/MonitorControlApp.swift \
		$(SWIFT_DIR)/MonitorControl/ContentView.swift \
		$(SWIFT_DIR)/MonitorControl/Models/Monitor.swift \
		$(SWIFT_DIR)/MonitorControl/ViewModels/MonitorViewModel.swift \
		$(SWIFT_DIR)/MonitorControl/Bridge/NimBridge.swift
	@rm -rf $(BUILD_DIR)/MonitorControl.app
	@mkdir -p $(BUILD_DIR)/MonitorControl.app/Contents/MacOS
	@mkdir -p $(BUILD_DIR)/MonitorControl.app/Contents/Frameworks
	@cp $(BUILD_DIR)/MonitorControl $(BUILD_DIR)/MonitorControl.app/Contents/MacOS/
	@cp $(BUILD_DIR)/libmonitor_control_nim.dylib $(BUILD_DIR)/MonitorControl.app/Contents/Frameworks/
	@cp $(BUILD_DIR)/libddc_ci.dylib $(BUILD_DIR)/MonitorControl.app/Contents/Frameworks/
	@# Fix Nim dylib install names to use @rpath
	@install_name_tool -id @rpath/libmonitor_control_nim.dylib \
		$(BUILD_DIR)/MonitorControl.app/Contents/Frameworks/libmonitor_control_nim.dylib 2>/dev/null || true
	@install_name_tool -id @rpath/libddc_ci.dylib \
		$(BUILD_DIR)/MonitorControl.app/Contents/Frameworks/libddc_ci.dylib 2>/dev/null || true
	@install_name_tool -change $(BUILD_DIR)/libmonitor_control_nim.dylib @rpath/libmonitor_control_nim.dylib \
		$(BUILD_DIR)/MonitorControl.app/Contents/MacOS/MonitorControl 2>/dev/null || true
	@install_name_tool -change $(BUILD_DIR)/libddc_ci.dylib @rpath/libddc_ci.dylib \
		$(BUILD_DIR)/MonitorControl.app/Contents/Frameworks/libmonitor_control_nim.dylib 2>/dev/null || true
	@# Create Info.plist
	@echo '<?xml version="1.0" encoding="UTF-8"?>' > $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '<plist version="1.0">' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '<dict>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>CFBundleExecutable</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>MonitorControl</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>CFBundleIdentifier</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>com.monitorcontrol.app</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>CFBundleName</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>Monitor Control</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>CFBundleVersion</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>1</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>CFBundleShortVersionString</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>0.1.0</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>LSMinimumSystemVersion</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <string>26.0</string>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <key>NSHighResolutionCapable</key>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '    <true/>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '</dict>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo '</plist>' >> $(BUILD_DIR)/MonitorControl.app/Contents/Info.plist
	@echo "  [Swift] MonitorControl.app created."

# ── Clean ─────────────────────────────────────────────────────────────────

clean:
	@echo "Cleaning build artifacts..."
	@rm -rf $(BUILD_DIR)
	@cd $(CORE_DIR) && dune clean 2>/dev/null || true
	@echo "Clean complete."

# ── Help ──────────────────────────────────────────────────────────────────

help:
	@echo "External Monitor Control — Build System"
	@echo ""
	@echo "Targets:"
	@echo "  make all      Build entire pipeline → MonitorControl.app"
	@echo "  make bridge   Build C DDC/CI library only"
	@echo "  make core     Build OCaml core algorithms"
	@echo "  make nim      Build Nim plumbing dynamic library"
	@echo "  make swift    Build SwiftUI application"
	@echo "  make test     Run OCaml core algorithm tests"
	@echo "  make clean    Remove all build artifacts"
