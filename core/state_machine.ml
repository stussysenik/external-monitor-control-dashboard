(*
 * state_machine.ml — Monitor State Machine
 *
 * Manages the lifecycle of each connected monitor:
 *   Connected → Polling → Synced → Degraded → Disconnected
 *
 * Features:
 *   - State transition logic
 *   - Error recovery with exponential backoff
 *   - Batch monitor registry management
 *)

open Brightness

(* ── Monitor connection state ──────────────────────────────────────────── *)

type connection_state =
  | Connected
  | Polling
  | Synced
  | Degraded
  | Disconnected
  | Error of string

type monitor_state = {
  monitor      : monitor;
  connection   : connection_state;
  brightness   : brightness option;
  target       : float option;
  error_count  : int;
  backoff_ms   : float;
  last_poll_ms : float;
}

(* ── State machine core ────────────────────────────────────────────────── *)

let initial_state (m : monitor) : monitor_state =
  {
    monitor = m;
    connection = Connected;
    brightness = None;
    target = None;
    error_count = 0;
    backoff_ms = 500.0;
    last_poll_ms = 0.0;
  }

let max_errors = 3
let backoff_multiplier = 2.0
let max_backoff_ms = 30000.0

let clamp_backoff (ms : float) : float =
  let m = min ms max_backoff_ms in
  max m 500.0

(* ── State transitions ─────────────────────────────────────────────────── *)

let on_ddc_success (state : monitor_state) : monitor_state =
  { state with
    connection  = Synced;
    error_count = 0;
    backoff_ms  = 500.0;
  }

let on_ddc_failure (state : monitor_state) : monitor_state =
  let new_count = state.error_count + 1 in
  let new_backoff = clamp_backoff (state.backoff_ms *. backoff_multiplier) in
  if new_count >= max_errors then
    { state with connection = Degraded; error_count = new_count; backoff_ms = new_backoff }
  else
    { state with connection = Polling; error_count = new_count; backoff_ms = new_backoff }

let on_disconnect (state : monitor_state) : monitor_state =
  { state with connection = Disconnected }

let on_reconnect (state : monitor_state) (m : monitor) : monitor_state =
  { state with monitor = m; connection = Connected; error_count = 0; backoff_ms = 500.0 }

(* ── Polling logic ─────────────────────────────────────────────────────── *)

let should_poll (state : monitor_state) (elapsed_ms : float) : bool =
  match state.connection with
  | Disconnected | Error _ -> false
  | Degraded -> elapsed_ms >= state.last_poll_ms +. state.backoff_ms
  | _ -> true

(* ── Batch state management ────────────────────────────────────────────── *)

module MonitorRegistry = Map.Make(Int)

type registry = monitor_state MonitorRegistry.t

let create_registry () : registry = MonitorRegistry.empty

(* Update registry with a set of discovered monitors.
   The caller provides a function to discover monitors. *)
let sync_registry (registry : registry) (discovered : monitor list) : registry =
  let discovered_ids = List.map (fun m -> m.id) discovered in

  let registry =
    MonitorRegistry.mapi (fun id state ->
      if List.mem id discovered_ids then state
      else on_disconnect state
    ) registry
  in

  List.fold_left (fun reg m ->
    match MonitorRegistry.find_opt m.id reg with
    | Some state when state.connection = Disconnected ->
        MonitorRegistry.add m.id (on_reconnect state m) reg
    | Some _ -> reg
    | None -> MonitorRegistry.add m.id (initial_state m) reg
  ) registry discovered

let update_brightness (registry : registry) (id : int)
    (b : brightness) : registry =
  match MonitorRegistry.find_opt id registry with
  | None -> registry
  | Some state ->
      MonitorRegistry.add id
        (on_ddc_success { state with brightness = Some b }) registry

let mark_error (registry : registry) (id : int) : registry =
  match MonitorRegistry.find_opt id registry with
  | None -> registry
  | Some state ->
      MonitorRegistry.add id (on_ddc_failure state) registry

let mark_disconnected (registry : registry) (id : int) : registry =
  match MonitorRegistry.find_opt id registry with
  | None -> registry
  | Some state ->
      MonitorRegistry.add id (on_disconnect state) registry
