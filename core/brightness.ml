(*
 * brightness.ml — Brightness Control Algorithms
 *
 * Core brightness manipulation logic:
 *   - Smooth transitions (easing curves)
 *   - Gamma correction mapping
 *   - Preset management
 *   - Adaptive ambient response (future)
 *
 * This module operates on abstract brightness values (0.0–1.0) and
 * converts to/from the integer 0-100 range used by DDC/CI hardware.
 *)

(* ── Helpers ───────────────────────────────────────────────────────────── *)

let clamp ~min ~max x =
  if x < min then min else if x > max then max else x

let int_brightness_to_float (v : int) : float =
  Float.of_int v /. 100.0

let float_brightness_to_int (v : float) : int =
  int_of_float (v *. 100.0 +. 0.5) |> max 0 |> min 100

(* ── Monitor type ──────────────────────────────────────────────────────── *)

type monitor = {
  id           : int;
  name         : string;
  is_builtin   : bool;
  supports_ddc : bool;
}

type brightness = {
  current : float;
  max     : float;
  raw     : int;
}

(* ── Easing functions for smooth transitions ───────────────────────────── *)

let ease_in_out_cubic (t : float) : float =
  if t < 0.5 then
    4.0 *. t *. t *. t
  else
    let f = t -. 1.0 in
    1.0 +. 4.0 *. f *. f *. f

let ease_out_quad (t : float) : float =
  1.0 -. (1.0 -. t) *. (1.0 -. t)

let linear (t : float) : float = t

(* ── Smooth brightness transition state machine ────────────────────────── *)

type transition_state = {
  target_brightness : float;
  elapsed_ms        : float;
  duration_ms       : float;
  easing_fn         : float -> float;
  active            : bool;
}

let create_transition ~target ~duration_ms ~easing_fn () =
  {
    target_brightness = target;
    elapsed_ms        = 0.0;
    duration_ms       = duration_ms;
    easing_fn         = easing_fn;
    active            = true;
  }

let step_transition (state : transition_state) (dt_ms : float)
    : transition_state * float option =
  if not state.active then
    (state, None)
  else
    let elapsed = state.elapsed_ms +. dt_ms in
    if elapsed >= state.duration_ms then
      ( { state with active = false; elapsed_ms = state.duration_ms },
        Some state.target_brightness )
    else
      let t = elapsed /. state.duration_ms in
      let eased = state.easing_fn t in
      let value = eased *. state.target_brightness in
      ( { state with elapsed_ms = elapsed }, Some value )

(* ── Gamma correction for perceptual brightness ────────────────────────── *)

let gamma_encode ~(gamma : float) (linear : float) : float =
  if gamma <= 0.0 then linear
  else linear ** (1.0 /. gamma)

let gamma_decode ~(gamma : float) (perceptual : float) : float =
  if gamma <= 0.0 then perceptual
  else perceptual ** gamma

(* ── Brightness presets ───────────────────────────────────────────────── *)

type preset =
  | Dim
  | Reading
  | Standard
  | Bright
  | Full
  | Custom of float

let preset_value = function
  | Dim        -> 0.20
  | Reading    -> 0.45
  | Standard   -> 0.70
  | Bright     -> 0.90
  | Full       -> 1.00
  | Custom v   -> clamp ~min:0.0 ~max:1.0 v

(* ── Adaptive brightness (placeholder) ─────────────────────────────────── *)

let ambient_to_brightness (lux : float) : float =
  let clamped_lux = clamp ~min:0.0 ~max:10000.0 lux in
  let normalized = clamped_lux /. 10000.0 in
  0.05 +. 0.95 *. (Float.log10 (1.0 +. 9.0 *. normalized) /. 1.0)
