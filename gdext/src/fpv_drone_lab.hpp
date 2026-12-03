#pragma once

// FpvDroneLab: the builder's view of the model (M1.5). Static helpers that parse a
// drone.json and Betaflight CLI text, derive the stats the builder shows, and hand back the
// built-in presets. Everything goes through the same code the flight uses.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

namespace fpv::gd {

class FpvDroneLab : public godot::RefCounted {
    GDCLASS(FpvDroneLab, godot::RefCounted)

public:
    /// Built-in drones: [{name, folder, json, cli}].
    static godot::Array presets();
    /// Parses drone.json text and Betaflight CLI text (a drone's betaflight.txt or a pasted
    /// diff). Returns {ok, error} and, when ok: name, json (normalised), cli_used,
    /// cli_dropped, mass_g, max_thrust_g, thrust_to_weight, hover_duty, hover_stick,
    /// hover_osd, hover_current_a, hover_rpm, max_rpm, flight_time_min, inertia (Vector3,
    /// FRD, kg m^2), fitted (number of "advanced" values), notes.
    static godot::Dictionary analyze(const godot::String& drone_json, const godot::String& cli_text);
    /// Folder name for a drone name: lower case letters and digits, other runs become '-'.
    static godot::String folder_name(const godot::String& name);

protected:
    static void _bind_methods();
};

}  // namespace fpv::gd
