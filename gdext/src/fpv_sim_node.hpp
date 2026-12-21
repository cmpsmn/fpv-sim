#pragma once

// FpvSim: the Godot face of the simulator. It owns a SimRunner (physics + Betaflight SITL
// on their own thread) and hands Godot snapshots already converted to Godot's axes.
//
// Axes: the core is NED world / FRD body. Godot is Y up and -Z forward, so
// Godot (x, y, z) = (east, up, south) = (y_ned, -z_ned, -x_ned), and the same mapping takes
// the drone's FRD body axes to Godot's local axes (right = +X, up = +Y, forward = -Z).

#include <memory>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include "fpv/sitl/runner.hpp"

namespace fpv::gd {

class FpvSim : public godot::Node {
    GDCLASS(FpvSim, godot::Node)

public:
    FpvSim() = default;
    ~FpvSim() override;

    /// Starts Betaflight SITL from `sitl_path`, keeping each drone's EEPROM in its own folder
    /// under `workdir`. Flies `drone_json` (drone.json text) with `cli_text` (its
    /// betaflight.txt or a pasted diff, filtered by sitlCliLines), or the built-in Pavo20
    /// when `drone_json` is empty.
    bool start(const godot::String& sitl_path, const godot::String& workdir,
               const godot::String& drone_json = godot::String(), const godot::String& cli_text = godot::String());
    void stop();
    /// 16 RC channels in microseconds, Betaflight AETR order.
    void set_channels(const godot::PackedInt32Array& channels);
    void reset_drone();
    void set_spawn(const godot::Vector3& ground, double yaw_deg);
    /// Pause menu: the flight stands still until unpaused.
    void set_paused(bool paused);
    bool is_paused() const;
    void set_auto_upright(bool on);
    /// Inner faces of walls and ceilings (Godot coordinates; normals point into the room).
    void set_aero_planes(const godot::PackedVector3Array& points, const godot::PackedVector3Array& normals);
    /// phase, message, time, position, quaternion, velocity, armed, on_ground, battery_v,
    /// battery_a, used_mah, motors, slips, lag_events.
    /// Static boxes in Godot world space: centres, half extents in each box's own axes, and
    /// one Quaternion per box.
    void set_collision_boxes(const godot::PackedVector3Array& centers, const godot::PackedVector3Array& half_extents,
                             const godot::Array& rotations, const godot::PackedInt32Array& kinds = {},
                             const godot::PackedVector2Array& radii = {}, const godot::Array& hulls = {});
    godot::Dictionary get_snapshot() const;
    /// Keys (all optional): temperature_c, elevation_m, room_volume_m3 (0 outdoors),
    /// turbulence_ms, turbulence_length_m.
    void set_atmosphere(const godot::Dictionary& air);

    void _notification(int what);

protected:
    static void _bind_methods();

private:
    godot::String drone_name_;
    std::unique_ptr<fpv::sitl::SimRunner> runner_;
    bool auto_upright_ = true;
};

}  // namespace fpv::gd
