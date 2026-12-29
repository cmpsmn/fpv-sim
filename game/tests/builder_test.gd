extends SceneTree
## Headless test of the drone builder (M1.5 exit): build the Pavo20 from scratch in the
## form, check the model sees the same drone as the built-in preset, save it, read it back.
##
##   godot --headless --path game -s res://tests/builder_test.gd
## Exits 0 on PASS, 1 on FAIL.

var b: DroneBuilder
var frames := 0


func _initialize() -> void:
	b = DroneBuilder.new()
	root.add_child(b)


func _process(_d: float) -> bool:
	frames += 1
	if frames < 2:
		return false  # let the builder build its form
	var fails := []
	b.open("")
	var preset: Dictionary = b.last.duplicate()
	b._on_new()
	if b.last.ok:
		fails.append("a new drone without a dry weight should not be valid")
	var vals := {"name": "Pavo from scratch", "frame.size_mm": 93.9, "frame.ducts": "whoop_pa12",
		"weight.dry_g": 116.95, "weight.avionics_g": 30.0, "motor.stator": "1104", "motor.kv": 5500,
		"motor.mass_g": 5.3, "prop.diameter_mm": 55.88, "prop.pitch_in": 1.5, "prop.blades": 3,
		"prop.mass_g": 0.95, "battery.cells": 4, "battery.chemistry": "lihv", "battery.capacity_mah": 650,
		"battery.mass_g": 71.55, "battery.connector": "xt30", "battery.length_mm": 57,
		"battery.width_mm": 31, "battery.height_mm": 26, "camera.uptilt_deg": 25, "avionics_current_a": 0.4}
	for k in vals:
		var c = b._inputs[k]
		if c is LineEdit:
			c.text = vals[k]
			c.text_changed.emit(c.text)
		elif c is OptionButton:
			for i in c.item_count:
				if c.get_item_text(i) == vals[k]:
					c.select(i)
					c.item_selected.emit(i)
		else:
			c.value = vals[k]
	b._cli.text = DroneStore.list()[0].cli
	b._cli.text_changed.emit()
	var built: Dictionary = b.last
	if not built.ok:
		fails.append("built drone invalid: " + built.error)
	else:
		if absf(built.mass_g - preset.mass_g) > 0.01:
			fails.append("mass %.2f g, preset %.2f g" % [built.mass_g, preset.mass_g])
		# The preset's own inertia is fitted to flight logs: compare the estimates from the parts.
		var first: Dictionary = DroneStore.list()[0]
		var doc: Dictionary = JSON.parse_string(first.json)
		if not doc.advanced.erase("inertia_kgm2"):
			fails.append("the preset has no fitted inertia")
		var parts: Dictionary = FpvDroneLab.analyze(JSON.stringify(doc), first.cli)
		if not parts.ok or not built.inertia.is_equal_approx(parts.inertia):
			fails.append("inertia %s, preset from parts %s" % [built.inertia, parts.get("inertia")])
		if built.fitted != 0 or preset.fitted == 0:
			fails.append("only the preset should carry fitted values")
		if built.cli_used.size() != preset.cli_used.size():
			fails.append("Betaflight lines %d, preset %d" % [built.cli_used.size(), preset.cli_used.size()])
	var saved := b._save()
	if saved.is_empty() or saved.key != "user:pavo-from-scratch":
		fails.append("save failed: " + b._status.text)
	else:
		var back := DroneStore.find(saved.key)
		var again := FpvDroneLab.analyze(back.json, back.cli)
		if not again.ok or absf(again.mass_g - built.mass_g) > 1e-6:
			fails.append("saved drone reads back differently")
		DroneStore.remove(saved.key)
	print("preset %.1f g, T/W %.1f, hover %.0f %%; from scratch T/W %.1f, hover %.0f %%" % [
		preset.mass_g, preset.thrust_to_weight, preset.hover_duty * 100.0,
		built.get("thrust_to_weight", 0.0), built.get("hover_duty", 0.0) * 100.0])
	print("FAIL: " + "; ".join(fails) if fails else "PASS")
	quit(1 if fails else 0)
	return true
