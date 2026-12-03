#include "fpv_drone_lab.hpp"

#include <string>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "drone_folder.hpp"
#include "fpv/analysis.hpp"
#include "fpv/drone_spec.hpp"
#include "fpv/presets.hpp"

using namespace godot;

namespace fpv::gd {

namespace {

String str(const std::string& s) { return String::utf8(s.c_str()); }
std::string str(const String& s) { return s.utf8().get_data(); }

PackedStringArray lines(const std::vector<std::string>& v) {
    PackedStringArray out;
    for (const std::string& l : v) {
        out.push_back(str(l));
    }
    return out;
}

}  // namespace

Array FpvDroneLab::presets() {
    Array out;
    const fpv::DroneSpec spec = fpv::pavo20ProII4SSpec();
    std::string cli;
    for (const std::string& l : spec.betaflight_cli) {
        cli += l + "\n";
    }
    Dictionary d;
    d["name"] = str(spec.name);
    d["folder"] = str(droneFolder(spec.name));
    d["json"] = str(fpv::droneSpecToJson(spec));
    d["cli"] = str(cli);
    out.push_back(d);
    return out;
}

Dictionary FpvDroneLab::analyze(const String& drone_json, const String& cli_text) {
    Dictionary d;
    std::string error;
    auto spec = fpv::parseDroneSpec(str(drone_json), error);
    if (!spec) {
        d["ok"] = false;
        d["error"] = str(error);
        return d;
    }
    std::vector<std::string> dropped;
    spec->betaflight_cli = fpv::sitlCliLines(str(cli_text), &dropped);
    std::vector<std::string> notes;
    const fpv::DroneParams p = fpv::buildDrone(*spec, &notes);
    const fpv::ThrottleMap throttle = fpv::throttleMapFromCli(spec->betaflight_cli);
    const fpv::DerivedStats s = fpv::deriveStats(p, throttle);

    d["ok"] = true;
    d["error"] = String();
    d["name"] = str(spec->name);
    d["json"] = str(fpv::droneSpecToJson(*spec));
    d["cli_used"] = lines(spec->betaflight_cli);
    d["cli_dropped"] = lines(dropped);
    d["mass_g"] = s.all_up_mass_kg * 1000.0;
    d["max_thrust_g"] = s.max_thrust_per_motor_n * 4.0 / 9.80665 * 1000.0;
    d["thrust_to_weight"] = s.thrust_to_weight;
    d["hover_duty"] = s.hover_throttle;
    d["hover_stick"] = s.hover_stick;
    d["hover_osd"] = throttle.osdPercent(s.hover_stick);
    d["hover_current_a"] = s.hover_current_a;
    d["hover_rpm"] = s.hover_rpm;
    d["max_rpm"] = s.max_rpm;
    d["flight_time_min"] = s.flight_time_hover_min;
    d["inertia"] = Vector3(static_cast<real_t>(p.inertia_diag.x), static_cast<real_t>(p.inertia_diag.y),
                           static_cast<real_t>(p.inertia_diag.z));
    d["fitted"] = static_cast<int64_t>(spec->advanced.size());
    d["notes"] = lines(notes);
    return d;
}

String FpvDroneLab::folder_name(const String& name) { return str(droneFolder(str(name))); }

void FpvDroneLab::_bind_methods() {
    ClassDB::bind_static_method("FpvDroneLab", D_METHOD("presets"), &FpvDroneLab::presets);
    ClassDB::bind_static_method("FpvDroneLab", D_METHOD("analyze", "drone_json", "cli_text"), &FpvDroneLab::analyze);
    ClassDB::bind_static_method("FpvDroneLab", D_METHOD("folder_name", "name"), &FpvDroneLab::folder_name);
}

}  // namespace fpv::gd
