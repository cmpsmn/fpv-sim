#include "fpv_sim_node.hpp"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <filesystem>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/utility_functions.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "drone_folder.hpp"
#include "fpv/collision.hpp"
#include "fpv/presets.hpp"

using namespace godot;

namespace fpv::gd {

namespace {

Vector3 toGodot(const fpv::Vec3& v) {
    return {static_cast<real_t>(v.y), static_cast<real_t>(-v.z), static_cast<real_t>(-v.x)};
}

fpv::Vec3 fromGodot(const Vector3& v) { return {-v.z, v.x, -v.y}; }

// The axis mapping is a proper rotation, so a quaternion maps by its vector part.
Quaternion toGodot(const fpv::Quat& q) {
    const Vector3 v = toGodot(fpv::Vec3{q.x, q.y, q.z});
    return {v.x, v.y, v.z, static_cast<real_t>(q.w)};
}

String phaseName(fpv::sitl::RunnerPhase p) {
    switch (p) {
        case fpv::sitl::RunnerPhase::Stopped:
            return "stopped";
        case fpv::sitl::RunnerPhase::Configuring:
            return "configuring";
        case fpv::sitl::RunnerPhase::Booting:
            return "booting";
        case fpv::sitl::RunnerPhase::Running:
            return "running";
        case fpv::sitl::RunnerPhase::Failed:
            return "failed";
    }
    return "unknown";
}

}  // namespace

FpvSim::~FpvSim() { stop(); }

bool FpvSim::start(const String& sitl_path, const String& workdir, const String& drone_json,
                   const String& cli_text) {
    stop();
    const std::filesystem::path bin(sitl_path.utf8().get_data());
    if (!std::filesystem::exists(bin)) {
        UtilityFunctions::push_error("FpvSim: SITL binary not found: ", sitl_path);
        return false;
    }
    fpv::DroneSpec spec;
    if (drone_json.is_empty()) {
        spec = fpv::pavo20ProII4SSpec();
    } else {
        std::string error;
        auto parsed = fpv::parseDroneSpec(drone_json.utf8().get_data(), error);
        if (!parsed) {
            UtilityFunctions::push_error("FpvSim: invalid drone: ", String::utf8(error.c_str()));
            return false;
        }
        spec = *parsed;
        spec.betaflight_cli = fpv::sitlCliLines(cli_text.utf8().get_data());
    }
    // Each drone keeps its own Betaflight EEPROM, like its own flight controller.
    const std::filesystem::path base(workdir.utf8().get_data());
    const std::filesystem::path dir = base / droneFolder(spec.name);
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    if (std::filesystem::exists(base / "eeprom.bin") && !std::filesystem::exists(dir / "eeprom.bin")) {
        std::filesystem::rename(base / "eeprom.bin", dir / "eeprom.bin", ec);  // from the single-drone layout
    }
    drone_name_ = String::utf8(spec.name.c_str());
    runner_ = std::make_unique<fpv::sitl::SimRunner>(fpv::buildDrone(spec), spec.betaflight_cli, bin.string(), dir);
    runner_->setAutoUpright(auto_upright_);
    runner_->start();
    return true;
}

void FpvSim::stop() {
    if (runner_) {
        runner_->stop();
        runner_.reset();
    }
}

void FpvSim::set_channels(const PackedInt32Array& channels) {
    if (!runner_) {
        return;
    }
    fpv::sitl::RcChannels rc = fpv::sitl::neutralRc();
    const int64_t n = std::min<int64_t>(channels.size(), static_cast<int64_t>(rc.size()));
    for (int64_t i = 0; i < n; ++i) {
        rc[static_cast<std::size_t>(i)] = static_cast<uint16_t>(std::clamp<int32_t>(channels[i], 1000, 2000));
    }
    runner_->setRc(rc);
}

void FpvSim::reset_drone() {
    if (runner_) {
        runner_->requestReset();
    }
}

void FpvSim::set_spawn(const Vector3& ground, double yaw_deg) {
    if (runner_) {
        // Godot yaw turns counter-clockwise seen from above; NED heading clockwise.
        runner_->setSpawn(fromGodot(ground), -yaw_deg * 3.14159265358979323846 / 180.0);
    }
}

void FpvSim::set_paused(bool paused) {
    if (runner_) {
        runner_->setPaused(paused);
    }
}

bool FpvSim::is_paused() const {
    return runner_ && runner_->paused();
}

void FpvSim::set_auto_upright(bool on) {
    auto_upright_ = on;
    if (runner_) {
        runner_->setAutoUpright(on);
    }
}

void FpvSim::set_aero_planes(const PackedVector3Array& points, const PackedVector3Array& normals) {
    if (!runner_) {
        return;
    }
    std::vector<fpv::AeroPlane> planes;
    const int64_t n = std::min(points.size(), normals.size());
    for (int64_t i = 0; i < n; ++i) {
        const fpv::Vec3 nrm = fromGodot(normals[i]);
        const double len = nrm.norm();
        if (len < 1e-9) {
            continue;
        }
        planes.push_back({fromGodot(points[i]), nrm / len});
    }
    runner_->setSurfaces(std::move(planes));
}

void FpvSim::set_collision_boxes(const PackedVector3Array& centers, const PackedVector3Array& half_extents,
                                 const Array& rotations, const PackedInt32Array& kinds,
                                 const PackedVector2Array& radii, const Array& hulls) {
    if (!runner_) {
        return;
    }
    std::vector<fpv::CollisionBox> boxes;
    const int64_t n = std::min({centers.size(), half_extents.size(), rotations.size()});
    boxes.reserve(static_cast<std::size_t>(n));
    for (int64_t i = 0; i < n; ++i) {
        fpv::CollisionBox b;
        b.center = fromGodot(centers[i]);
        // Box axes map like world axes: NED x, y, z are Godot -z, x, -y.
        const Vector3 h = half_extents[i];
        b.half = {std::fabs(h.z), std::fabs(h.x), std::fabs(h.y)};
        const Quaternion q = rotations[i];
        b.rotation = {q.w, -q.z, q.x, -q.y};
        // Kinds: 0 box, 1 cylinder or cone (radii: top, bottom), 2 sphere (radii.x).
        if (i < kinds.size() && i < radii.size()) {
            const int kind = kinds[i];
            const Vector2 r = radii[i];
            if (kind == 1) {
                b.kind = fpv::CollisionBox::Kind::Cylinder;
                b.radius_top = r.x;
                b.radius_bottom = r.y;
            } else if (kind == 2) {
                b.kind = fpv::CollisionBox::Kind::Sphere;
                b.radius_top = r.x;
            } else if (kind == 3 && i < hulls.size()) {
                // Convex hull: points in the shape's own axes, relative to its centre.
                const PackedVector3Array pts = hulls[i];
                b.kind = fpv::CollisionBox::Kind::Hull;
                b.points.reserve(static_cast<std::size_t>(pts.size()));
                for (int64_t k = 0; k < pts.size(); ++k) {
                    b.points.push_back(fromGodot(pts[k]));
                }
            }
        }
        boxes.push_back(b);
    }
    runner_->setCollisionWorld(boxes.empty() ? nullptr : std::make_shared<const fpv::CollisionWorld>(boxes));
}

void FpvSim::set_atmosphere(const Dictionary& air) {
    if (!runner_) {
        return;
    }
    fpv::Atmosphere a;
    a.temperature_c = air.get("temperature_c", a.temperature_c);
    a.elevation_m = air.get("elevation_m", a.elevation_m);
    a.room_volume_m3 = air.get("room_volume_m3", a.room_volume_m3);
    a.turbulence_ms = air.get("turbulence_ms", a.turbulence_ms);
    a.turbulence_length_m = air.get("turbulence_length_m", a.turbulence_length_m);
    runner_->setAtmosphere(a);
}

Dictionary FpvSim::get_snapshot() const {
    Dictionary d;
    if (!runner_) {
        d["phase"] = "stopped";
        return d;
    }
    const fpv::sitl::SimSnapshot s = runner_->snapshot();
    d["phase"] = phaseName(s.phase);
    d["drone"] = drone_name_;
    d["message"] = String(s.message.c_str());
    d["time"] = s.sim_time;
    d["position"] = toGodot(s.state.position);
    d["quaternion"] = toGodot(s.state.attitude);
    d["velocity"] = toGodot(s.state.velocity);
    d["armed"] = s.armed;
    d["on_ground"] = s.on_ground;
    d["battery_v"] = s.battery_v;
    d["battery_a"] = s.battery_a;
    d["used_mah"] = s.used_mah;
    PackedFloat32Array motors;
    for (double m : s.motors) {
        motors.push_back(static_cast<float>(m));
    }
    d["motors"] = motors;
    d["slips"] = static_cast<int64_t>(s.slips);
    d["lag_events"] = static_cast<int64_t>(s.lag_events);
    d["propwash"] = s.propwash;
    d["gust"] = s.gust;
    d["motor_temp_c"] = s.motor_temp_c;
    d["battery_temp_c"] = s.battery_temp_c;
    d["prop_damage"] = s.prop_damage;
    d["contacts"] = s.contacts;
    d["impacts"] = static_cast<int64_t>(s.impacts);
    d["last_impact_speed"] = s.last_impact_speed;
    PackedStringArray osd;
    for (const std::string& row : s.osd) {
        osd.push_back(String::utf8(row.c_str()));
    }
    d["osd"] = osd;
    d["osd_draws"] = static_cast<int64_t>(s.osd_draws);
    d["app_clients"] = static_cast<int64_t>(s.app_clients);
    d["reboots"] = static_cast<int64_t>(s.reboots);
    d["log_path"] = String::utf8(s.log_path.c_str());
    return d;
}

void FpvSim::_notification(int what) {
    if (what == NOTIFICATION_PREDELETE || what == NOTIFICATION_EXIT_TREE) {
        stop();
    }
}

void FpvSim::_bind_methods() {
    ClassDB::bind_method(D_METHOD("start", "sitl_path", "workdir", "drone_json", "cli_text"), &FpvSim::start,
                         DEFVAL(String()), DEFVAL(String()));
    ClassDB::bind_method(D_METHOD("stop"), &FpvSim::stop);
    ClassDB::bind_method(D_METHOD("set_channels", "channels"), &FpvSim::set_channels);
    ClassDB::bind_method(D_METHOD("reset_drone"), &FpvSim::reset_drone);
    ClassDB::bind_method(D_METHOD("set_spawn", "ground", "yaw_deg"), &FpvSim::set_spawn);
    ClassDB::bind_method(D_METHOD("set_paused", "paused"), &FpvSim::set_paused);
    ClassDB::bind_method(D_METHOD("is_paused"), &FpvSim::is_paused);
    ClassDB::bind_method(D_METHOD("set_auto_upright", "on"), &FpvSim::set_auto_upright);
    ClassDB::bind_method(D_METHOD("set_aero_planes", "points", "normals"), &FpvSim::set_aero_planes);
    ClassDB::bind_method(D_METHOD("set_collision_boxes", "centers", "half_extents", "rotations", "kinds", "radii", "hulls"),
                         &FpvSim::set_collision_boxes, DEFVAL(PackedInt32Array()), DEFVAL(PackedVector2Array()),
                         DEFVAL(Array()));
    ClassDB::bind_method(D_METHOD("get_snapshot"), &FpvSim::get_snapshot);
    ClassDB::bind_method(D_METHOD("set_atmosphere", "air"), &FpvSim::set_atmosphere);
}

}  // namespace fpv::gd
