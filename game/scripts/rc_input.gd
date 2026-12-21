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
var preset := ""  # RadioPresets id of the radio, "" when it isn't a known one
## function -> {kind: "axis"|"button", index: int, rest: float, full: float, toggle: bool}
## or, for a switch reported as held buttons (the DJI RC3's switches: each position is a
## combination of buttons), {kind: "buttons", buttons: [int], table: {"5,6": us, ...}}.
var map := {}
var _last_us := {}

## Stand-in inputs for tests and screenshots without a radio: "a0".. and "b0".. as from
## sample_all. Empty: read the real device.
var fake := {}

var _toggle_state := {}
var _last_on := {}


## Picks the radio to fly with: the first connected one with a saved setup, else the first.
func pick_device() -> bool:
	if not fake.is_empty():
		return device >= 0
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		device = -1
		device_name = ""
		preset = ""
		return false
	device = pads[0]
	for p in pads:
		if FileAccess.file_exists(profile_path(Input.get_joy_name(p))):
			device = p
			break
	device_name = Input.get_joy_name(device)
	preset = RadioPresets.identify(device_name, Input.get_joy_info(device))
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
	var loaded := cfg.load(path) == OK
	if not loaded:
		# The setup of an older version belonged to whichever radio was plugged in; it is
		# taken over by the first radio that loads it.
		loaded = cfg.load(LEGACY_MAP_PATH) == OK
		legacy = loaded
	for f in cfg.get_sections() if loaded else []:
		if not (f in REQUIRED or f in SWITCHES):
			continue  # "arm" and "angle" of older versions: switches are AUX channels now
		if cfg.get_value(f, "kind", "") == "buttons":
			map[f] = {"kind": "buttons", "buttons": Array(cfg.get_value(f, "buttons", [])),
				"table": Dictionary(cfg.get_value(f, "table", {}))}
			continue
		var m := {
			"kind": cfg.get_value(f, "kind", "axis"),
			"index": int(cfg.get_value(f, "index", 0)),
			"rest": float(cfg.get_value(f, "rest", 0.0)),
			"full": float(cfg.get_value(f, "full", 1.0)),
			"toggle": bool(cfg.get_value(f, "toggle", false)),
		}
		# A mapping whose "on" value equals its rest value can never switch (saved by an
		# older wizard for buttons that read pressed at rest): set it up again.
		if absf(m.full - m.rest) < 0.3:
			push_warning("radio mapping for %s cannot switch; set it up again" % f)
			continue
		map[f] = m
	_add_preset()
	if not is_complete():
		return false
	if legacy:
		save_map()
		DirAccess.remove_absolute(LEGACY_MAP_PATH)
	return true


## What the radio's preset knows and the setup doesn't (yet).
func _add_preset() -> void:
	var pm := RadioPresets.mapping(preset)
	for f in pm:
		if not map.has(f):
			map[f] = pm[f].duplicate(true)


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
		s["a%d" % i] = axis(i)
	for i in BUTTONS:
		s["b%d" % i] = 1.0 if button(i) else 0.0
	return s


func axis(i: int) -> float:
	if not fake.is_empty():
		return float(fake.get("a%d" % i, 0.0))
	return Input.get_joy_axis(device, i)


func button(i: int) -> bool:
	if not fake.is_empty():
		return float(fake.get("b%d" % i, 0.0)) > 0.5
	return Input.is_joy_button_pressed(device, i)


func _raw(m: Dictionary) -> float:
	if m.kind == "axis":
		return axis(m.index)
	return 1.0 if button(m.index) else 0.0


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


## The sticks as Mode 2 shows them, each -1..1: [left (yaw, throttle), right (roll, pitch)].
## Before the sticks are set up, a known radio's raw axes (the RC3: 0 roll, 1 pitch,
## 2 throttle, 3 yaw).
func stick_view() -> Array:
	if device < 0:
		return [Vector2(0, -1), Vector2.ZERO]
	if is_complete():
		var ch := channels()
		var f := func(us: int) -> float: return (us - 1500) / 500.0
		return [Vector2(f.call(ch[3]), f.call(ch[2])), Vector2(f.call(ch[0]), f.call(ch[1]))]
	var a := func(i: int) -> float: return Input.get_joy_axis(device, i)
	return [Vector2(a.call(3), a.call(2)), Vector2(a.call(0), -a.call(1))]


## The stick the setup step is about ("throttle", "yaw", "roll", "pitch"), else "".
func wizard_stick() -> String:
	if not wizard_active():
		return ""
	var key: String = _steps()[wizard_step][0]
	return key if key in REQUIRED else ""


## One AUX channel: a button is low or high; an axis (two- or three-position switch, or a
## slider) goes from 1000 at its rest position to 2000 at the position the wizard saw.
func aux_us(f: String) -> int:
	if not map.has(f):
		return 1000
	var m: Dictionary = map[f]
	if m.kind == "buttons":
		# The position whose buttons are held now; between two (a switch in motion) the
		# last one stays.
		var key := held_key(m.buttons, _sample_buttons())
		if m.table.has(key):
			_last_us[f] = int(m.table[key])
		return _last_us.get(f, 1000)
	if m.kind == "button" or m.toggle:
		return 2000 if _switch_on(f) else 1000
	return int(round(1000.0 + 1000.0 * clampf(_norm(m), 0.0, 1.0)))


func _sample_buttons() -> Dictionary:
	var s := {}
	if device >= 0:
		for i in BUTTONS:
			s["b%d" % i] = 1.0 if button(i) else 0.0
	return s


## "5,6" for buttons 5 and 6 held (of `buttons`), "" for none.
static func held_key(buttons: Array, sample: Dictionary) -> String:
	var held := []
	for b in buttons:
		if float(sample.get("b%d" % int(b), 0.0)) > 0.5:
			held.append(str(int(b)))
	return ",".join(held)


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
const AUX_STEPS := [
	["low", "AUX%d (channel %d): put the switch you use for it in its LOW position (the one your\nreal quad's Receiver tab shows near 1000), then press Enter. For a push button, just press Enter.\nEsc when you are done; the rest stay unassigned."],
	["high", "AUX%d (channel %d): now its HIGH position (near 2000), then press Enter.\nA push button: press and release it, then press Enter."],
	["mid", "AUX%d (channel %d): now its MIDDLE position, then press Enter.\nNo middle position: press Enter (or Space) without moving it."],
]

var wizard_step := -1
var _baseline := {}
var _peak := {}
var _new_map := {}
var _switch_mode := false
var _samples := {}       # AUX step -> raw inputs at that position
var _switch_peak := {}   # largest movement of each input during this switch's steps


func wizard_active() -> bool:
	return wizard_step >= 0


## Wizard steps: the sticks (F1), or one per AUX channel (F3).
func _steps() -> Array:
	if not _switch_mode:
		return WIZARD_STEPS
	var steps := [SWITCH_REST]
	for i in AUX_COUNT:
		for a in AUX_STEPS:
			var text: String = a[1] % [i + 1, i + 5]
			if a[0] == "low":
				text += "\nYour real quad's Modes tab shows which AUX does what."
				if i == arm_aux:
					text += "\nWithout an arm switch the sim arms by itself when the throttle is down."
			steps.append([SWITCHES[i] + ":" + a[0], text])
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
	var head := "Radio setup (%d/%d)  -  %s\n" % [wizard_step + 1, _steps().size(),
		device_name if device >= 0 else "NO CONTROLLER SEEN"]
	if preset != "":
		head += "Known radio: %s. %s\n" % [RadioPresets.title(preset), RadioPresets.note(preset)]
	return head + "\n" + _steps()[wizard_step][1] + "\n\n" + live_inputs() + "\n" + channels_text()


## The channels Betaflight gets now, as its Receiver tab shows them.
func channels_text() -> String:
	if not is_complete():
		return ""
	var ch := channels()
	var names := ["Roll", "Pitch", "Throttle", "Yaw"]
	var parts := []
	for i in 4 + AUX_COUNT:
		if i < 4 or map.has(SWITCHES[i - 4]):
			parts.append("%s %d" % [names[i] if i < 4 else "AUX%d" % (i - 3), ch[i]])
	return "Betaflight gets  " + "  ".join(parts)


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
		if dev > _switch_peak.get(k, 0.0):
			_switch_peak[k] = dev


## The current step's id: "rest", "throttle", "roll", "pitch", "yaw", or for the switch
## setup "aux2:low" and so on.
func wizard_key() -> String:
	return _steps()[wizard_step][0] if wizard_active() else ""


func wizard_count() -> int:
	return _steps().size()


func wizard_switch_mode() -> bool:
	return _switch_mode


## The current step's instructions (wizard_text without the header and live values).
func wizard_hint() -> String:
	return _steps()[wizard_step][1] if wizard_active() else ""


## Stick positions for drawing the radio: roll, pitch and yaw from -1 to 1, throttle from 0
## (down) to 1. During the stick setup, from what it has found so far. Sticks not known
## yet are left out.
func stick_values() -> Dictionary:
	var src: Dictionary = _new_map if wizard_active() and not _switch_mode else map
	var v := {}
	if device < 0:
		return v
	for f in REQUIRED:
		if src.has(f) and src[f].kind != "buttons":
			var x := _norm(src[f])
			v[f] = clampf(x, 0.0, 1.0) if f == "throttle" else clampf(x, -1.0, 1.0)
	# The stick the current step asks for, before it is known: how far the input that moves
	# most has gone, towards full deflection.
	var key := wizard_key()
	if key in REQUIRED and not _switch_mode and not v.has(key) and _hold_input != "":
		var dev := absf(axis(int(_hold_input.substr(1))) - float(_baseline.get(_hold_input, 0.0)))
		v[key] = clampf(dev / maxf(dev, float(_peak.get(_hold_input, dev))), 0.0, 1.0)
	return v


# Holding a stick at full deflection for a moment confirms the step by itself, so nobody
# has to let go of a stick to reach the keyboard.
const HOLD_S := 0.8          # held this long, steady
const HOLD_MIN := 0.5        # at least this far from where it rested
const HOLD_STEADY := 0.04    # moves less than this while held
var hold_progress := 0.0     ## 0..1, for the screen
var _hold_input := ""
var _hold_value := 0.0


## Call every frame during the stick setup with the radio's raw inputs. Returns true once
## a stick has been held at full deflection long enough: then call wizard_confirm.
func wizard_hold(s: Dictionary, dt: float) -> bool:
	var key := wizard_key()
	if not key in REQUIRED or _baseline.is_empty():
		hold_progress = 0.0
		return false
	var used := _used()
	var best := ""
	var best_dev := 0.0
	for k in s:
		if not k.begins_with("a") or used.has(k):
			continue
		var dev := absf(float(s[k]) - float(_baseline.get(k, 0.0)))
		if dev > best_dev:
			best_dev = dev
			best = k
	# Most of the way the input has gone during this step, so a stick stopped halfway
	# doesn't count.
	if best == "" or best_dev < HOLD_MIN or best_dev < 0.9 * float(_peak.get(best, 0.0)):
		_hold_input = ""
		hold_progress = 0.0
		return false
	if best != _hold_input or absf(float(s[best]) - _hold_value) > HOLD_STEADY:
		_hold_input = best
		_hold_value = float(s[best])
		hold_progress = 0.0
		return false
	hold_progress = minf(1.0, hold_progress + dt / HOLD_S)
	if hold_progress >= 1.0:
		hold_progress = 0.0
		_hold_input = ""
		return true
	return false


## Returns an error to show, or "" when the step was accepted.
func wizard_confirm() -> String:
	var key: String = _steps()[wizard_step][0]
	var s := sample_all()
	if key == "rest":
		_baseline = s
		_advance()
		return ""
	if key.contains(":"):
		return _switch_confirm(key, s)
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


## Inputs already taken by the sticks or by switches set up before.
func _used() -> Dictionary:
	var used := {}
	for f in _new_map:
		var m: Dictionary = _new_map[f]
		if m.kind == "buttons":
			for b in m.buttons:
				used["b%d" % int(b)] = true
		else:
			used["%s%d" % ["a" if m.kind == "axis" else "b", m.index]] = true
	return used


## One position of a switch. After its last position, works out what the switch is:
## held buttons whose combination differs per position (the RC3), an axis, or a push
## button (high while pressed). A push button needs no middle step, and a middle that
## looks like LOW or HIGH means a two-position switch.
func _switch_confirm(key: String, s: Dictionary) -> String:
	var f := key.get_slice(":", 0)
	var pos := key.get_slice(":", 1)
	if pos == "low":
		_samples.clear()
		_switch_peak.clear()
	_samples[pos] = s
	if pos == "low":
		_advance()
		return ""
	var used := _used()
	var low: Dictionary = _samples["low"]
	var high: Dictionary = _samples["high"]
	if pos == "high":
		# A position that differs from the low one is needed (or a button pressed between).
		var moved := false
		for k in s:
			if not used.has(k) and absf(float(s[k]) - float(low[k])) > 0.3:
				moved = true
		if not moved:
			var pressed := false
			for k in _switch_peak:
				if k.begins_with("b") and not used.has(k) and _switch_peak[k] > 0.5:
					pressed = true
			if not pressed:
				return "Nothing changed between LOW and this position. Move the switch, then press Enter."
			# Pressed and released: a push button, which has no middle.
			_samples.erase("mid")
			return _finish_switch(f, used)
		_advance()
		return ""
	# A "middle" that looks like LOW or HIGH: the switch has two positions.
	for other in [low, high]:
		var same := true
		for k in s:
			if not used.has(k) and absf(float(s[k]) - float(other[k])) > 0.3:
				same = false
		if same:
			_samples.erase("mid")
			break
	return _finish_switch(f, used)


## Space on the MIDDLE step: a two-position switch. Returns an error to show, or "".
func wizard_no_middle() -> String:
	if not wizard_active() or not _steps()[wizard_step][0].ends_with(":mid"):
		return ""
	_samples.erase("mid")
	return _finish_switch(_steps()[wizard_step][0].get_slice(":", 0), _used())


func _finish_switch(f: String, used: Dictionary) -> String:
	var low: Dictionary = _samples["low"]
	var high: Dictionary = _samples["high"]
	var positions := [[low, 1000], [high, 2000]]
	if _samples.has("mid"):
		positions.append([_samples["mid"], 1500])
	# Held buttons that differ between the positions.
	var buttons := []
	for k in low:
		if not k.begins_with("b") or used.has(k):
			continue
		for p in positions:
			if absf(float(p[0][k]) - float(low[k])) > 0.5:
				buttons.append(int(k.substr(1)))
				break
	if not buttons.is_empty():
		var table := {}
		for p in positions:
			var hk := held_key(buttons, p[0])
			if table.has(hk) and table[hk] != p[1]:
				return "Two positions look the same to the game. Start this switch again with Esc and F3."
			table[hk] = p[1]
		_new_map[f] = {"kind": "buttons", "buttons": buttons, "table": table}
	else:
		# An axis that moves between LOW and HIGH (a switch reported as an axis, a slider).
		var best := ""
		var best_dev := 0.0
		for k in low:
			if k.begins_with("a") and not used.has(k):
				var dev := absf(float(high[k]) - float(low[k]))
				if dev > best_dev:
					best_dev = dev
					best = k
		if best_dev > 0.3:
			_new_map[f] = {"kind": "axis", "index": int(best.substr(1)), "rest": low[best],
				"full": high[best], "toggle": false}
		else:
			# A push button pressed and released: high while pressed, as a radio sends it.
			best = ""
			best_dev = 0.0
			for k in _switch_peak:
				if k.begins_with("b") and not used.has(k) and _switch_peak[k] > best_dev:
					best_dev = _switch_peak[k]
					best = k
			if best_dev < 0.5:
				return "No movement found. Move the switch, then press Enter."
			_new_map[f] = {"kind": "button", "index": int(best.substr(1)), "rest": float(low[best]),
				"full": 1.0 - float(low[best]), "toggle": false}
	# On to the next AUX channel.
	while wizard_active() and not _steps()[wizard_step][0].ends_with(":mid"):
		wizard_step += 1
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
	# Keep the switches finished so far; a switch half set up is dropped.
	var f: String = _steps()[wizard_step][0].get_slice(":", 0)
	_new_map.erase(f)
	wizard_step = _steps().size() - 1
	_advance()
	return true


func _advance() -> void:
	_peak.clear()
	wizard_step += 1
	if wizard_step >= _steps().size():
		wizard_step = -1
		map = _new_map.duplicate(true)
		save_map()  # only what was set up; the preset stays the preset
		_add_preset()
		_last_us.clear()
		clear_toggles()


## One line per function, for the HUD.
func describe() -> String:
	var lines := []
	for f in ["roll", "pitch", "throttle", "yaw"] + SWITCHES:
		if map.has(f):
			var m: Dictionary = map[f]
			if m.kind == "buttons":
				lines.append("%s: buttons %s" % [f, m.table])
			else:
				lines.append("%s: %s %d%s" % [f, m.kind, m.index, " (toggle)" if m.toggle else ""])
	return "\n".join(lines)
