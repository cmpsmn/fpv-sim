class_name RcInput
extends RefCounted
## Reads a USB radio (RC3, any HID joystick) and turns it into Betaflight RC channels.
##
## Each function (roll, pitch, ...) maps to one joystick axis or button, with the value at
## rest and the value at full deflection captured by the setup wizard. Nothing assumes a
## particular axis layout, so any radio that shows up as a joystick works.
##
## Each radio keeps its own setup (user://radios/<name>.cfg), so switching between radios,
## or plugging one in while the game runs, needs the setup only once per radio.
##
## The setup (F1) asks only for the sticks. Switches are optional (F3). Without an arm
## switch the sim arms by itself once the throttle is down (see auto_arm_update).

const PROFILE_DIR := "user://radios"
const LEGACY_MAP_PATH := "user://rc_input.cfg"  # the single setup of older versions
const AXES := 10      # JOY_AXIS_MAX
const BUTTONS := 40
const STICKS := ["roll", "pitch", "yaw"]   # centred sticks
## Switches go out as plain AUX channels, like a receiver: AUX1 is channel 5. Which switch
## arms or selects a mode is Betaflight's business (its Modes tab, or the drone's aux lines).
const AUX_COUNT := 8
const SWITCHES := ["aux1", "aux2", "aux3", "aux4", "aux5", "aux6", "aux7", "aux8"]

var device := -1
var device_name := ""
## function -> {kind: "axis"|"button", index: int, rest: float, full: float, toggle: bool}
var map := {}

var _toggle_state := {}
var _last_on := {}


## Picks the radio to fly with: the first connected one with a saved setup, else the first.
func pick_device() -> bool:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		device = -1
		device_name = ""
		return false
	device = pads[0]
	for p in pads:
		if FileAccess.file_exists(profile_path(Input.get_joy_name(p))):
			device = p
			break
	device_name = Input.get_joy_name(device)
	return true


static func profile_path(joy_name: String) -> String:
	var safe := ""
	for c in joy_name.to_lower():
		safe += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "-"
	while safe.contains("--"):
		safe = safe.replace("--", "-")
	safe = safe.trim_prefix("-").trim_suffix("-")
	return PROFILE_DIR.path_join((safe if safe != "" else "radio") + ".cfg")


const REQUIRED := ["roll", "pitch", "throttle", "yaw"]


func is_complete() -> bool:
	for f in REQUIRED:
		if not map.has(f):
			return false
	return true


## Loads the setup of the current radio. Returns false when it has none (run the wizard).
func load_map() -> bool:
	map.clear()
	if device < 0:
		return false
	var cfg := ConfigFile.new()
	var path := profile_path(device_name)
	var legacy := false
	if cfg.load(path) != OK:
		# The setup of an older version belonged to whichever radio was plugged in; it is
		# taken over by the first radio that loads it.
		if cfg.load(LEGACY_MAP_PATH) != OK:
			return false
		legacy = true
	map.clear()
	for f in cfg.get_sections():
		if not (f in REQUIRED or f in SWITCHES):
			continue  # "arm" and "angle" of older versions: switches are AUX channels now
		map[f] = {
			"kind": cfg.get_value(f, "kind", "axis"),
			"index": int(cfg.get_value(f, "index", 0)),
			"rest": float(cfg.get_value(f, "rest", 0.0)),
			"full": float(cfg.get_value(f, "full", 1.0)),
			"toggle": bool(cfg.get_value(f, "toggle", false)),
		}
	# A mapping whose "on" value equals its rest value can never switch (saved by an
	# older wizard for buttons that read pressed at rest). Ask for the wizard again.
	for f in map.keys():
		if absf(float(map[f].full) - float(map[f].rest)) < 0.3:
			push_warning("radio mapping for %s cannot switch; run the radio setup again" % f)
			map.clear()
			return false
	if not is_complete():
		map.clear()
		return false
	if legacy:
		save_map()
		DirAccess.remove_absolute(LEGACY_MAP_PATH)
	return true


func save_map() -> void:
	var cfg := ConfigFile.new()
	for f in map:
		for k in map[f]:
			cfg.set_value(f, k, map[f][k])
	DirAccess.make_dir_recursive_absolute(PROFILE_DIR)
	cfg.save(profile_path(device_name))


## All raw inputs of the device: "a0".."a9" for axes, "b0".. for buttons.
func sample_all() -> Dictionary:
	var s := {}
	if device < 0:
		return s
	for i in AXES:
		s["a%d" % i] = Input.get_joy_axis(device, i)
	for i in BUTTONS:
		s["b%d" % i] = 1.0 if Input.is_joy_button_pressed(device, i) else 0.0
	return s


func _raw(m: Dictionary) -> float:
	if m.kind == "axis":
		return Input.get_joy_axis(device, m.index)
	return 1.0 if Input.is_joy_button_pressed(device, m.index) else 0.0


## 0 at rest, 1 at full deflection (can go negative for centred sticks).
func _norm(m: Dictionary) -> float:
	var span: float = m.full - m.rest
	if absf(span) < 1e-3:
		return 0.0
	return (_raw(m) - m.rest) / span


func _switch_on(f: String) -> bool:
	if not map.has(f):
		return false
	var m: Dictionary = map[f]
	var on := _norm(m) > 0.5
	if not m.toggle:
		return on
	# Momentary button: each press flips the state.
	var was: bool = _last_on.get(f, false)
	_last_on[f] = on
	if on and not was:
		_toggle_state[f] = not _toggle_state.get(f, false)
	return _toggle_state.get(f, false)


## Betaflight channels (AETR, then AUX1 to AUX8) in microseconds.
func channels() -> PackedInt32Array:
	var ch := PackedInt32Array()
	ch.resize(16)
	ch.fill(1000)
	ch[0] = 1500
	ch[1] = 1500
	ch[3] = 1500
	if device < 0 or not is_complete():
		return ch
	var idx := {"roll": 0, "pitch": 1, "yaw": 3}
	for f in STICKS:
		ch[idx[f]] = int(round(1500.0 + 500.0 * clampf(_norm(map[f]), -1.0, 1.0)))
	ch[2] = int(round(1000.0 + 1000.0 * clampf(_norm(map["throttle"]), 0.0, 1.0)))
	for i in AUX_COUNT:
		ch[4 + i] = aux_us(SWITCHES[i])
	if auto_arm_active():
		ch[4 + arm_aux] = arm_us if _auto_arm_high else 1000
	return ch


## One AUX channel: a button is low or high; an axis (two- or three-position switch, or a
## slider) goes from 1000 at its rest position to 2000 at the position the wizard saw.
func aux_us(f: String) -> int:
	if not map.has(f):
		return 1000
	var m: Dictionary = map[f]
	if m.kind == "button" or m.toggle:
		return 2000 if _switch_on(f) else 1000
	return int(round(1000.0 + 1000.0 * clampf(_norm(m), 0.0, 1.0)))


## Releases a momentary arm toggle (used on reset and after the wizard).
func clear_toggles() -> void:
	_toggle_state.clear()
	_last_on.clear()
	auto_arm_reset()


# ---------------------------------------------------------------- automatic arming

## The AUX channel (0 = AUX1) and value that arm the drone, from its aux lines.
var arm_aux := 0
var arm_us := 1900
var _auto_arm_high := false
var _low_for := 0.0
var _high_for := 0.0
const ARM_AFTER_S := 0.5     # throttle down this long, then arm
const RETRY_AFTER_S := 1.0   # not armed this long after flipping the arm channel: try again
const THROTTLE_LOW_US := 1050


## Reads which AUX channel arms the drone (mode 0, ARM) from Betaflight aux lines.
## Without one, Betaflight's sim default applies: AUX1 from 1700 to 2100.
func set_arm_from_cli(cli: String) -> void:
	arm_aux = 0
	arm_us = 1900
	for line in cli.split("\n"):
		var w := line.strip_edges().split(" ", false)
		if w.size() >= 6 and w[0] == "aux" and w[2] == "0" and int(w[5]) > int(w[4]):
			arm_aux = clampi(int(w[3]), 0, AUX_COUNT - 1)
			arm_us = clampi(int((int(w[4]) + int(w[5])) / 2.0), 1000, 2000)
			# The last line wins, as in Betaflight's CLI.


## True when no switch is mapped to the arm channel, so the sim arms by itself.
func auto_arm_active() -> bool:
	return not map.has(SWITCHES[arm_aux])


## Call every frame with Betaflight's arm state. Arms once the throttle has been down for
## ARM_AFTER_S; if Betaflight refuses (or disarms later), drops the channel and starts over.
func auto_arm_update(armed: bool, throttle_us: int, dt: float) -> void:
	if not auto_arm_active():
		_auto_arm_high = false
		return
	if not _auto_arm_high:
		_low_for = _low_for + dt if throttle_us < THROTTLE_LOW_US else 0.0
		if _low_for >= ARM_AFTER_S:
			_auto_arm_high = true
			_high_for = 0.0
		return
	if armed:
		_high_for = 0.0
		return
	_high_for += dt
	if _high_for >= RETRY_AFTER_S:
		_auto_arm_high = false  # channel low again: Betaflight wants to see the switch off
		_low_for = 0.0


## Disarms (reset, new drone). The sim arms again once the throttle is down.
func auto_arm_reset() -> void:
	_auto_arm_high = false
	_low_for = 0.0
	_high_for = 0.0


# ---------------------------------------------------------------- setup wizard

const WIZARD_STEPS := [
	["rest", "Centre roll, pitch and yaw, throttle fully DOWN, every switch OFF.\nThen press Enter."],
	["throttle", "Hold the THROTTLE stick fully UP, then press Enter."],
	["roll", "Hold ROLL fully RIGHT, then press Enter."],
	["pitch", "Hold PITCH fully UP (forward), then press Enter."],
	["yaw", "Hold YAW fully RIGHT, then press Enter."],
]
const SWITCH_REST := ["rest", "Switch setup (optional).\nPut every switch in its OFF position, sticks centred, throttle down.\nThen press Enter. Esc keeps the switches you have."]
const AUX_HINT := "\n(If the switch has three positions, move it to the far one.)\nPress Esc when you are done; the rest stay unassigned."

var wizard_step := -1
var _baseline := {}
var _peak := {}
var _new_map := {}
var _switch_mode := false


func wizard_active() -> bool:
	return wizard_step >= 0


## Wizard steps: the sticks (F1), or one per AUX channel (F3).
func _steps() -> Array:
	if not _switch_mode:
		return WIZARD_STEPS
	var steps := [SWITCH_REST]
	for i in AUX_COUNT:
		var first := "Flip the switch you use for AUX%d (channel %d) away from its rest position, or press a button once, then press Enter.\nYour real quad's Modes tab shows which AUX does what.%s" % [
			i + 1, i + 5, "\nWithout an arm switch the sim arms by itself when the throttle is down." if i == arm_aux else ""]
		steps.append([SWITCHES[i], first + AUX_HINT])
	return steps


## Starts the stick setup, or with `switches` the optional switch setup (which needs
## the sticks done first).
func wizard_start(switches := false) -> void:
	_switch_mode = switches and is_complete()
	wizard_step = 0
	_peak.clear()
	_new_map.clear()
	if _switch_mode:
		# Sticks stay; the switches are set up again from scratch.
		for f in REQUIRED:
			_new_map[f] = map[f].duplicate()


func wizard_text() -> String:
	if not wizard_active():
		return ""
	var head := "Radio setup (%d/%d)  -  %s\n\n" % [wizard_step + 1, _steps().size(),
		device_name if device >= 0 else "NO CONTROLLER SEEN"]
	return head + _steps()[wizard_step][1] + "\n\n" + live_inputs()


## Raw axes and pressed buttons, so a mapping problem is visible on screen.
func live_inputs() -> String:
	if device < 0:
		var pads := Input.get_connected_joypads()
		return "Godot sees %d controller(s)." % pads.size()
	var axes := []
	for i in AXES:
		axes.append("%+.2f" % Input.get_joy_axis(device, i))
	var pressed := []
	for i in BUTTONS:
		if Input.is_joy_button_pressed(device, i):
			pressed.append(str(i))
	return "axes  " + "  ".join(axes) + "\nbuttons  " + (", ".join(pressed) if pressed else "-")


## Call every frame while the wizard runs.
func wizard_update() -> void:
	if not wizard_active() or wizard_step == 0:
		return
	var s := sample_all()
	for k in s:
		var dev := absf(s[k] - _baseline.get(k, 0.0))
		if dev > _peak.get(k, 0.0):
			_peak[k] = dev


## Returns an error to show, or "" when the step was accepted.
func wizard_confirm() -> String:
	var key: String = _steps()[wizard_step][0]
	var s := sample_all()
	if key == "rest":
		_baseline = s
		_advance()
		return ""
	var used := {}
	for f in _new_map:
		used["%s%d" % ["a" if _new_map[f].kind == "axis" else "b", _new_map[f].index]] = true
	var best := ""
	var best_dev := 0.0
	for k in s:
		if used.has(k):
			continue
		var dev := absf(s[k] - _baseline[k])
		if dev > best_dev:
			best_dev = dev
			best = k
	var toggle := false
	if best_dev < 0.3:
		if key in SWITCHES:
			# Nothing held now: a button that was pressed and released is a momentary toggle.
			best = ""
			best_dev = 0.0
			for k in _peak:
				if k.begins_with("b") and not used.has(k) and _peak[k] > best_dev:
					best_dev = _peak[k]
					best = k
			if best_dev < 0.5:
				return "No movement found. Try again, then press Enter."
			toggle = true
		else:
			return "No stick movement found. Hold the stick at full deflection while you press Enter."
	var kind := "axis" if best.begins_with("a") else "button"
	# A toggle button's "pressed" value is the opposite of what it read at rest.
	var full: float = s[best] if not toggle else 1.0 - float(_baseline[best])
	_new_map[key] = {
		"kind": kind,
		"index": int(best.substr(1)),
		"rest": _baseline[best],
		"full": full,
		"toggle": toggle,
	}
	_advance()
	return ""


## Esc during the setup. Stick setup: back to the old setup if there is one (returns
## false when there is none, so the game can't fly). Switch setup: on the rest step keeps the
## old switches, on an AUX step keeps what was set up so far.
func wizard_skip() -> bool:
	if not wizard_active():
		return false
	if not _switch_mode:
		if not load_map():
			return false
		wizard_step = -1
		return true
	if wizard_step == 0:
		wizard_step = -1
		return true
	wizard_step = _steps().size() - 1
	_advance()
	return true


func _advance() -> void:
	_peak.clear()
	wizard_step += 1
	if wizard_step >= _steps().size():
		wizard_step = -1
		map = _new_map.duplicate(true)
		clear_toggles()
		save_map()


## One line per function, for the HUD.
func describe() -> String:
	var lines := []
	for f in ["roll", "pitch", "throttle", "yaw"] + SWITCHES:
		if map.has(f):
			var m: Dictionary = map[f]
			lines.append("%s: %s %d%s" % [f, m.kind, m.index, " (toggle)" if m.toggle else ""])
	return "\n".join(lines)
