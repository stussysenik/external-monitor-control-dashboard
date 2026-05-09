(*
 * test_core.ml — Unit tests for the OCaml core algorithms
 *
 * Tests brightness calculation, easing curves, state machine transitions,
 * and preset values without requiring actual monitor hardware.
 *)

open Brightness

let test_easing () =
  (* Ease-in-out should return 0 at t=0, 1 at t=1 *)
  assert (Float.abs (ease_in_out_cubic 0.0) < 0.001);
  assert (Float.abs (ease_in_out_cubic 1.0 -. 1.0) < 0.001);

  (* Ease-out should return 0 at t=0, 1 at t=1 *)
  assert (Float.abs (ease_out_quad 0.0) < 0.001);
  assert (Float.abs (ease_out_quad 1.0 -. 1.0) < 0.001);

  (* Midpoint should be between 0 and 1 *)
  let mid = ease_out_quad 0.5 in
  assert (mid > 0.0 && mid < 1.0);

  Printf.printf "  Easing functions: OK\n"

let test_presets () =
  (* Each preset should give a valid value in [0, 1] *)
  List.iter (fun p ->
    let v = preset_value p in
    assert (v >= 0.0 && v <= 1.0)
  ) [Dim; Reading; Standard; Bright; Full; Custom 0.42];

  (* Specific known values *)
  assert (Float.abs (preset_value Dim -. 0.20) < 0.001);
  assert (Float.abs (preset_value Standard -. 0.70) < 0.001);
  assert (Float.abs (preset_value Full -. 1.00) < 0.001);

  Printf.printf "  Presets: OK\n"

let test_int_conversion () =
  (* Round-trip: float -> int -> float *)
  let test_roundtrip v =
    let i = float_brightness_to_int v in
    let f = int_brightness_to_float i in
    (* Should be within 1% due to integer rounding *)
    assert (Float.abs (v -. f) <= 0.011)
  in
  test_roundtrip 0.0;
  test_roundtrip 0.5;
  test_roundtrip 0.75;
  test_roundtrip 1.0;
  test_roundtrip 0.33;

  Printf.printf "  Int conversion round-trip: OK\n"

let test_gamma () =
  (* Gamma of 1.0 should be identity *)
  assert (Float.abs (gamma_encode ~gamma:1.0 0.5 -. 0.5) < 0.001);
  assert (Float.abs (gamma_decode ~gamma:1.0 0.5 -. 0.5) < 0.001);

  (* Gamma of 2.2: encoding should brighten midtones *)
  let encoded = gamma_encode ~gamma:2.2 0.5 in
  let decoded = gamma_decode ~gamma:2.2 0.18 in
  assert (encoded > 0.5);  (* encoded is brighter *)
  assert (decoded < 0.18); (* decoded is darker *)

  (* Round-trip: encode then decode should recover original *)
  let rt = gamma_decode ~gamma:2.2 (gamma_encode ~gamma:2.2 0.5) in
  assert (Float.abs (rt -. 0.5) < 0.001);

  Printf.printf "  Gamma correction: OK\n"

let test_transition () =
  (* Create a 1000ms transition to 1.0 *)
  let state = create_transition ~target:1.0 ~duration_ms:1000.0
                                ~easing_fn:ease_out_quad () in
  assert state.active;

  (* At 500ms (halfway), should get intermediate value *)
  let state2, value = step_transition state 500.0 in
  assert state2.active;
  let v = Option.get value in
  assert (v > 0.0 && v < 1.0);

  (* At 1000ms, should complete *)
  let state3, final = step_transition state2 500.0 in
  assert (not state3.active);
  assert (Float.abs (Option.get final -. 1.0) < 0.001);

  Printf.printf "  Smooth transition: OK\n"

let test_vcp_validation () =
  let open Vcp in
  assert (validate_value Brightness 50);
  assert (validate_value Brightness 0);
  assert (validate_value Brightness 100);
  assert (not (validate_value Brightness 101));
  assert (not (validate_value Brightness (-1)));

  assert (validate_value RedGain 128);
  assert (not (validate_value RedGain 256));

  Printf.printf "  VCP validation: OK\n"

let () =
  Printf.printf "Running OCaml Core Tests:\n";
  test_easing ();
  test_presets ();
  test_int_conversion ();
  test_gamma ();
  test_transition ();
  test_vcp_validation ();
  Printf.printf "\nAll core tests passed.\n"
