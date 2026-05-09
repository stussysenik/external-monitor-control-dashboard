#
# ddc_bridge.nim — Nim FFI bindings to the C DDC/CI bridge library
#
# This module wraps the C ddc_ci.h API with Nim type safety and
# idiomatic error handling. It's the "plumbing" that connects the
# low-level C hardware communication to the rest of the system.
#
# Architecture:  C (ddc_ci.dylib) ← Nim (this file) → Swift
#

import std/os

{.passC: "-I" & parentDir(currentSourcePath()) & "/../bridge".}
{.passL: "-L" & parentDir(currentSourcePath()) & "/../bridge".}
{.passL: "-lddc_ci".}
{.passL: "-framework IOKit".}
{.passL: "-framework CoreGraphics".}

# ── C type mappings ──────────────────────────────────────────────────────

const
  # Error codes from ddc_ci.h
  DDC_OK*          = 0
  DDC_ERR_NOT_FOUND* = -1
  DDC_ERR_NO_DDC*    = -2
  DDC_ERR_IO*        = -3
  DDC_ERR_PROTOCOL*  = -4
  DDC_ERR_TIMEOUT*   = -5

type
  # Mirrors C MonitorInfo struct
  MonitorInfoC {.importc: "MonitorInfo", header: "ddc_ci.h", bycopy.} = object
    display_id: uint32
    name: array[128, char]
    serial: array[64, char]
    vendor_id: uint32
    product_id: uint32
    manufacturer: uint16
    is_builtin: bool
    supports_ddc: bool

  # Mirrors C BrightnessState struct
  BrightnessStateC {.importc: "BrightnessState", header: "ddc_ci.h", bycopy.} = object
    current: uint32
    max: uint32

# ── C function declarations ──────────────────────────────────────────────

proc monitor_discover(monitors: ptr ptr MonitorInfoC, count: ptr cint): cint
  {.importc, header: "ddc_ci.h".}

proc monitor_get_brightness(display_id: uint32, state: ptr BrightnessStateC): cint
  {.importc, header: "ddc_ci.h".}

proc monitor_set_brightness(display_id: uint32, level: uint32): cint
  {.importc, header: "ddc_ci.h".}

proc monitor_get_name(display_id: uint32, name: cstring, name_len: cint): cint
  {.importc, header: "ddc_ci.h".}

proc monitor_free_list(monitors: ptr MonitorInfoC, count: cint)
  {.importc, header: "ddc_ci.h".}

proc ddc_error_string(error: cint): cstring
  {.importc, header: "ddc_ci.h".}

# ── Nim type-safe wrappers ───────────────────────────────────────────────

type
  DdcError* = object of CatchableError

  Monitor* = object
    id*: uint32
    name*: string
    serial*: string
    vendorId*: uint32
    productId*: uint32
    isBuiltin*: bool
    supportsDdc*: bool

  Brightness* = object
    current*: uint32   # 0-100
    max*: uint32       # Usually 100

proc toMonitor(c: MonitorInfoC): Monitor =
  result.id = c.display_id
  # Convert C char array to Nim string
  var name = ""
  for ch in c.name:
    if ch == '\0': break
    name.add(ch)
  result.name = name

  var serial = ""
  for ch in c.serial:
    if ch == '\0': break
    serial.add(ch)
  result.serial = serial

  result.vendorId = c.vendor_id
  result.productId = c.product_id
  result.isBuiltin = c.is_builtin
  result.supportsDdc = c.supports_ddc

proc toBrightness(c: BrightnessStateC): Brightness =
  result.current = c.current
  result.max = c.max

proc raiseDdcError(code: cint) =
  let msg = $ddc_error_string(code)
  raise newException(DdcError, "DDC Error: " & msg)

# ── Public API ───────────────────────────────────────────────────────────

proc discoverMonitors*(): seq[Monitor] =
  ## Discover all connected external monitors with DDC/CI capability.
  var monitors: ptr MonitorInfoC = nil
  var count: cint = 0

  let err = monitor_discover(addr monitors, addr count)
  if err != DDC_OK:
    raiseDdcError(err)

  for i in 0 ..< count:
    result.add(toMonitor(cast[ptr UncheckedArray[MonitorInfoC]](monitors)[i]))

  monitor_free_list(monitors, count)

proc getBrightness*(displayId: uint32): Brightness =
  ## Get current brightness for a monitor (0-100).
  var state: BrightnessStateC
  let err = monitor_get_brightness(displayId, addr state)
  if err != DDC_OK:
    raiseDdcError(err)
  result = toBrightness(state)

proc setBrightness*(displayId: uint32, level: uint32) =
  ## Set brightness for a monitor (0-100).
  let err = monitor_set_brightness(displayId, level)
  if err != DDC_OK:
    raiseDdcError(err)

proc getMonitorName*(displayId: uint32): string =
  ## Get friendly name for a display.
  var buf: array[128, char]
  let err = monitor_get_name(displayId, cast[cstring](addr buf[0]), 128.cint)
  if err != DDC_OK:
    raiseDdcError(err)
  var name = ""
  for ch in buf:
    if ch == '\0': break
    name.add(ch)
  result = name
