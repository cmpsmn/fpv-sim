class_name RadioPresets
extends RefCounted
## Known radios: how each one's USB joystick reaches the same Betaflight channels as its
## receiver link on a real quad, so the setup only has to ask for what isn't known.
##
## DJI FPV Remote Controller 3 ("DJI Virtual Joystick", USB 2ca3:1021). On a real quad the
## O4 air unit sends the sticks as AETR and the controls in a fixed order that the goggles
## can't change (oscarliang.com/setup-dji-rc3-o4-betaflight):
##   AUX1 top-left 3-position switch (M/S/N), AUX2 top-right 3-position switch,
##   AUX3 top-left push button (return to home), AUX4 top-right push button (start/stop),
##   AUX5 C1 button.
## Over USB the RC3 is a joystick with 5 axes and 24 buttons. Button numbers below are
## Godot's (from 0); macOS HID tools count from 1, so add one to compare (b0 here is HID
## button 1). Each 3-position switch is two held buttons, one combination per position
## (measured on Simon's RC3, 2026-12-03/04):
##   left  switch: up b7, middle none, down b6
##   right switch: up none, middle b4, down b5
## and the push buttons are momentary: top-left b2, top-right b3, C1 b0, back bottom-right
## b1 (not an AUX channel through the O4, so left free). The back-left wheel sends nothing
## over USB. Sticks: axis 0 roll, 1 pitch, 2 throttle (-1 bottom, +1 top), 3 yaw, centres
## about -0.05; axis 4 and buttons 8-23 are never used (full inventory, 2026-12-04).
##
## EdgeTX / OpenTX radios (Radiomaster, Jumper, TBS, FrSky..., USB 1209:4f54) in the
## default "Classic" joystick mode send their mixer's channel outputs: CH1..CH8 as the
## first eight axes and CH9 on as buttons (manual.edgetx.org, "Joystick mapping information
## for game developers"). Those are the very values the receiver gets, switches included,
## so with the usual AETR channel order the radio needs no setup at all.

const DJI_RC3 := "dji-rc3"
const EDGETX := "edgetx"


## Which preset fits a joystick, from its name (and USB ids where Godot has them).
static func identify(joy_name: String, info: Dictionary = {}) -> String:
	var vid := int(info.get("vendor_id", 0))
	var pid := int(info.get("product_id", 0))
	var n := joy_name.to_lower()
	if (vid == 0x2ca3 and pid == 0x1021) or n.contains("dji virtual joystick"):
		return DJI_RC3
	if (vid == 0x1209 and pid == 0x4f54) or n.contains("edgetx") or n.contains("opentx"):
		return EDGETX
	return ""


static func title(preset: String) -> String:
	return {DJI_RC3: "DJI FPV Remote Controller 3", EDGETX: "EdgeTX / OpenTX radio"}.get(preset, "")


## The mapping a preset knows (RcInput.map format). Sticks are left out where the radio's
## axis directions aren't known yet; the stick setup (F1) fills them in.
static func mapping(preset: String) -> Dictionary:
	var m := {}
	match preset:
		DJI_RC3:
			# Up is low (1000), as on EdgeTX radios; Simon arms with the right switch down
			# (AUX2 high). The switch setup (F3) can turn a switch around.
			m["aux1"] = {"kind": "buttons", "buttons": [6, 7], "table": {"7": 1000, "": 1500, "6": 2000}}
			m["aux2"] = {"kind": "buttons", "buttons": [4, 5], "table": {"": 1000, "4": 1500, "5": 2000}}
			# Push buttons: high while pressed, as the O4 sends them.
			for b in [["aux3", 2], ["aux4", 3], ["aux5", 0]]:
				m[b[0]] = {"kind": "button", "index": b[1], "rest": 0.0, "full": 1.0, "toggle": false}
		EDGETX:
			var axis := func(i: int, rest: float) -> Dictionary:
				return {"kind": "axis", "index": i, "rest": rest, "full": 1.0, "toggle": false}
			m["roll"] = axis.call(0, 0.0)
			m["pitch"] = axis.call(1, 0.0)
			m["throttle"] = axis.call(2, -1.0)
			m["yaw"] = axis.call(3, 0.0)
			for i in 4:
				m["aux%d" % (i + 1)] = axis.call(4 + i, -1.0)
	return m


## What the setup screen says about a preset.
static func note(preset: String) -> String:
	match preset:
		DJI_RC3:
			return "Switches as on a real quad with the O4: left switch AUX1, right switch AUX2, top-left button AUX3, top-right button AUX4, C1 AUX5."
		EDGETX:
			return "Channels 1-8 as your radio sends them to the receiver (AETR, AUX1-4 on CH5-8)."
	return ""
