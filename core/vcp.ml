(*
 * vcp.ml — VESA VCP (Virtual Control Panel) Protocol
 *
 * Defines standard VCP opcodes and provides type-safe encoders/decoders
 * for the DDC/CI command protocol used to control monitor settings.
 *
 * Reference: VESA Monitor Control Command Set (MCCS) Standard
 *)

(* ── VCP Opcodes (subset of MCCS 2.2) ──────────────────────────────────── *)

type vcp_code =
  | Brightness         (* 0x10 - Luminance *)
  | Contrast           (* 0x12 - Contrast *)
  | RedGain            (* 0x16 - Red video gain *)
  | GreenGain          (* 0x18 - Green video gain *)
  | BlueGain           (* 0x1A - Blue video gain *)
  | InputSource        (* 0x60 - Input source selection *)
  | Volume             (* 0x62 - Audio volume *)
  | PowerMode          (* 0xD6 - Power mode *)
  | ColorPreset        (* 0xDC - Color preset *)

(* ── VCP Value Types ───────────────────────────────────────────────────── *)

type vcp_value =
  | Continuous of int       (* Continuous value (e.g. 0-100) *)
  | Discrete of int         (* Discrete selection (e.g. input: 0x0F=DP) *)
  | Table of int list       (* Table of supported values *)
  | Unknown                 (* Unrecognized format *)

(* ── Type-safe DDC/CI Message ──────────────────────────────────────────── *)

type ddc_command =
  | GetVCP of vcp_code
  | SetVCP of vcp_code * int
  | Reply of vcp_code * vcp_value

let vcp_code_to_byte = function
  | Brightness  -> 0x10
  | Contrast    -> 0x12
  | RedGain     -> 0x16
  | GreenGain   -> 0x18
  | BlueGain    -> 0x1A
  | InputSource -> 0x60
  | Volume      -> 0x62
  | PowerMode   -> 0xD6
  | ColorPreset -> 0xDC

let vcp_code_of_byte = function
  | 0x10 -> Brightness
  | 0x12 -> Contrast
  | 0x16 -> RedGain
  | 0x18 -> GreenGain
  | 0x1A -> BlueGain
  | 0x60 -> InputSource
  | 0x62 -> Volume
  | 0xD6 -> PowerMode
  | 0xDC -> ColorPreset
  | _    -> Brightness  (* default — should not happen *)

(* ── Input Source mapping ──────────────────────────────────────────────── *)

type input_source =
  | VGA_1 | VGA_2
  | DVI_1 | DVI_2
  | HDMI_1 | HDMI_2
  | DisplayPort_1 | DisplayPort_2
  | USBC_1 | USBC_2
  | UnknownInput

let input_source_of_int = function
  | 0x01 -> VGA_1         | 0x02 -> VGA_2
  | 0x03 -> DVI_1         | 0x04 -> DVI_2
  | 0x11 -> HDMI_1        | 0x12 -> HDMI_2
  | 0x0F -> DisplayPort_1 | 0x10 -> DisplayPort_2
  | 0x1B -> USBC_1        | 0x1C -> USBC_2
  | _    -> UnknownInput

(* ── Power mode ────────────────────────────────────────────────────────── *)

type power_mode =
  | On
  | Standby
  | Suspend
  | OffSoft
  | OffHard

let power_mode_of_int = function
  | 0x01 -> On
  | 0x02 -> Standby
  | 0x03 -> Suspend
  | 0x04 -> OffSoft
  | 0x05 -> OffHard
  | _    -> On  (* default *)

(* ── Nice-to-have: command validation ──────────────────────────────────── *)

(* Validate that a VCP value is in the legal range for the given code *)
let validate_value (code : vcp_code) (value : int) : bool =
  match code with
  | Brightness | Contrast | Volume ->
      value >= 0 && value <= 100
  | RedGain | GreenGain | BlueGain ->
      value >= 0 && value <= 255
  | InputSource | PowerMode | ColorPreset ->
      true  (* validated by specific mapping functions *)
