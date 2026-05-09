#
# monitor_control.nim — Nim orchestration module (library mode only)
#
# Central coordination layer that:
#   1. Discovers monitors via the C bridge
#   2. Manages monitor state and lifecycle
#   3. Exposes a C-compatible API for Swift to call via @_silgen_name
#
# NO SIDE EFFECTS on library load — all init happens via nimInitialize() call only.
#

import ddc_bridge
import std/[json, times]

# ── Monitor state tracking ───────────────────────────────────────────────

type
  MonitorState* = object
    monitor*: Monitor
    lastBrightness*: uint32
    targetBrightness*: uint32
    lastSeen*: float
    errorCount*: int
    connected*: bool

var registry: seq[MonitorState] = @[]

# ── Registry operations ──────────────────────────────────────────────────

proc refresh*() =
  let discovered = discoverMonitors()
  let now = epochTime()

  for ms in registry.mitems:
    ms.connected = false

  for m in discovered:
    var found = false
    for ms in registry.mitems:
      if ms.monitor.id == m.id:
        ms.monitor = m
        ms.connected = true
        ms.lastSeen = now
        found = true
        break

    if not found:
      registry.add(MonitorState(
        monitor: m,
        lastBrightness: 0,
        targetBrightness: 0,
        lastSeen: now,
        errorCount: 0,
        connected: true
      ))

proc readBrightness*(displayId: uint32): uint32 =
  try:
    let b = ddc_bridge.getBrightness(displayId)
    result = b.current
    for ms in registry.mitems:
      if ms.monitor.id == displayId:
        ms.lastBrightness = b.current
        ms.errorCount = 0
        break
  except DdcError:
    for ms in registry.mitems:
      if ms.monitor.id == displayId:
        ms.errorCount += 1
        break
    raise

proc writeBrightness*(displayId: uint32, level: uint32) =
  ddc_bridge.setBrightness(displayId, min(level, 100'u32))
  for ms in registry.mitems:
    if ms.monitor.id == displayId:
      ms.targetBrightness = level
      break

# ── JSON serialization for Swift interop ─────────────────────────────────

proc monitorsToJson*(): string =
  var nodes = newJArray()
  for s in registry:
    nodes.add(%*{
      "id": s.monitor.id,
      "name": s.monitor.name,
      "serial": s.monitor.serial,
      "vendorId": s.monitor.vendorId,
      "productId": s.monitor.productId,
      "isBuiltin": s.monitor.isBuiltin,
      "supportsDdc": s.monitor.supportsDdc,
      "lastBrightness": s.lastBrightness,
      "targetBrightness": s.targetBrightness,
      "connected": s.connected,
      "errorCount": s.errorCount
    })
  result = $nodes

var gJsonBuffer: array[16384, char]

# ── C-compatible exports for Swift FFI ───────────────────────────────────

proc nimMonitorsJson*(): cstring {.exportc, dynlib.} =
  refresh()
  let json = monitorsToJson()
  let n = min(json.len, 16383)
  copyMem(addr gJsonBuffer[0], addr json[0], n)
  gJsonBuffer[n] = '\0'
  result = cast[cstring](addr gJsonBuffer[0])

proc nimSetBrightness*(displayId: cuint, level: cuint): cint {.exportc, dynlib.} =
  try:
    writeBrightness(cast[uint32](displayId), cast[uint32](level))
    result = 0
  except DdcError:
    result = -1

proc nimGetBrightness*(displayId: cuint, outLevel: ptr cuint): cint {.exportc, dynlib.} =
  try:
    let b = readBrightness(cast[uint32](displayId))
    if outLevel != nil:
      outLevel[] = cast[cuint](b)
    result = 0
  except DdcError:
    result = -1

proc nimInitialize*(): cint {.exportc, dynlib.} =
  try:
    refresh()
    result = 0
  except:
    result = -1
