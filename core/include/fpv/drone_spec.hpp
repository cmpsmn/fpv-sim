#pragma once

// Drone file (drone.json) and the model builder (requirements F1 to F4).
//
// A DroneSpec holds what a pilot knows about a quad: frame size, motor stator and KV,
// prop size, battery, weights. buildDrone() derives every physics value from it (prop
// coefficients by blade element, motor resistance from the stator, inertia and centre of
// mass from the component layout). Anything under "advanced" in the file overrides the
// derived value, and the fit to blackbox logs (M1.6) writes its results there too.

#include <map>
#include <optional>
#include <string>
#include <vector>

#include "fpv/drone.hpp"

namespace fpv {

struct DroneSpec {
    int schema = 1;
    std::string name;

    struct Frame {
        double size_mm = 90.0;        ///< motor-to-motor diagonal
        std::string layout = "quad_x";
        std::string ducts = "none";   ///< "none" or a duct type, e.g. "whoop_pa12"
        double duct_tip_gap_mm = 0.75; ///< gap between prop tips and duct wall
    } frame;

    struct Weight {
        double dry_g = 0.0;           ///< everything except the battery
        double avionics_g = 20.0;     ///< FC, ESC, receiver, VTX and camera
    } weight;

    struct Motor {
        std::string stator = "1104";  ///< diameter and height in mm, as printed on the motor
        double kv = 5500.0;
        double mass_g = 5.0;
        int poles = 12;               ///< magnets (Betaflight motor_poles)
    } motor;

    struct Prop {
        double diameter_mm = 50.8;
        double pitch_in = 1.5;
        int blades = 2;
        double mass_g = 1.0;
        /// Blade width relative to a typical small prop (1 = chord 22 % of the radius at
        /// the root, 12 % at the tip). Whoop props run about 1.3.
        double chord_scale = 1.0;
    } prop;

    struct Battery {
        int cells = 1;
        std::string chemistry = "lipo";  ///< lipo, lihv or liion
        double capacity_mah = 450.0;
        double mass_g = 12.0;
        std::string connector = "xt30";
        double length_mm = 0.0;  ///< pack size; 0 = estimated from capacity and cells
        double width_mm = 0.0;
        double height_mm = 0.0;
    } battery;

    struct Camera {
        double uptilt_deg = 20.0;
        double fov_deg = 150.0;
    } camera;

    double avionics_current_a = 0.35;

    /// Betaflight CLI lines for this drone (drone folder's betaflight.txt), applied to
    /// SITL before flight. Comments and blank lines are already stripped.
    std::vector<std::string> betaflight_cli;

    /// Overrides by name, e.g. "motor_resistance_ohm". See kAdvancedKeys.
    std::map<std::string, std::vector<double>> advanced;
};

/// Names accepted under "advanced" (scalars unless noted).
inline const std::vector<std::string> kAdvancedKeys = {
    "motor_kv_scale",         // real Kv / the Kv on the label
    "motor_resistance_ohm", "motor_no_load_current_a", "motor_rotor_inertia",
    "prop_ct_scale", "prop_cp_scale", "prop_inertia",
    "battery_r_cell_ohm", "battery_r_wiring_ohm", "battery_rc_r_ohm_per_cell", "battery_rc_tau_s",
    "battery_r_low_soc_gain",
    "esc_dead_duty",          // duty lost to ESC dead time (motor sees command - this)
    "inertia_kgm2",           // [x, y, z] about FRD axes
    "rotor_height_mm",        // props above the centre of mass
    "drag_linear", "drag_quadratic",  // [x, y, z]
    "rotor_drag_coeff",
    "duct_gain",              // static thrust added by each duct, fraction of prop thrust
    "ram_drag_factor",        // share of the disc flow's in-plane momentum removed (1 ducted)
    "lip_moment_coeff",       // duct lip / flapping moment in edgewise flow
    "lip_moment_speed_ms",    // speed where that moment levels off (0 = never)
    "lip_moment_side_share",  // sideways flight relative to forward flight
    "translational_lift_share",  // 0..1, how much of the open-rotor gain in forward flight
    "vrs_thrust_loss", "vrs_thrust_noise",  // vortex ring state / propwash
    "ceiling_effect_coeff", "wall_effect_coeff",
    "vibration_scale",        // multiplies all gyro and accel vibration amplitudes
    "frame_resonance_hz",
    "build_seed",             // draws this build's part-to-part spread (motors, props, CoM, IMU)
    "variation_scale",        // multiplies that spread; 0 = four identical, perfect powertrains
    "com_offset_mm",          // [x, y, z] centre of mass offset (FRD), added to the drawn one
    "motor_inductance_uh",    // phase-to-phase; default from a 60 us L/R time constant
    "motor_no_load_speed_share",  // share of the no-load current that grows with speed
    "ground_effect_kb",       // multirotor ground effect body factor
    "esc_command_delay_us",   // motor command to duty change
};

/// Parses drone.json text. On error returns nullopt and sets `error`.
std::optional<DroneSpec> parseDroneSpec(const std::string& json_text, std::string& error);
/// Writes a spec back to JSON (pretty, stable key order).
std::string droneSpecToJson(const DroneSpec& spec);

/// Keeps the command lines of a Betaflight CLI file (drops comments and blank lines).
std::vector<std::string> parseCliLines(const std::string& text);

/// Turns a pasted `diff all` (or any CLI text) into the lines that are safe to apply to
/// SITL: "set" lines, profile selections, mode assignments ("aux") and "simplified_tuning
/// apply". Board, resource, timer, DMA, serial, feature
/// and LED lines are dropped, and so are settings for hardware the sim replaces
/// (receiver, board alignment, sensor scales, motor protocol, displayport). `dropped`
/// (optional) receives every line left out.
std::vector<std::string> sitlCliLines(const std::string& text, std::vector<std::string>* dropped = nullptr);

/// Betaflight's throttle path from stick to motor output (rateprofile thr_mid/thr_expo,
/// then motor_idle). Defaults are Betaflight's.
struct ThrottleMap {
    double idle = 0.055;     ///< motor_idle / 10000
    double mid = 0.5;        ///< thr_mid / 100: stick point of the hover point
    double hover = 0.5;      ///< thr_hover / 100: throttle at that point
    double expo = 0.0;       ///< thr_expo / 100: flattens the curve around the hover point
    double mincheck = 0.05;  ///< (min_check - 1000) / 1000: stick below this is zero throttle
    enum class Limit { Off, Scale, Clip };
    Limit limit_type = Limit::Off;  ///< throttle_limit_type
    double limit = 1.0;             ///< throttle_limit_percent / 100

    /// Throttle 0..1 after Betaflight 2025.12's curve (rc.c initRcProcessing: two
    /// quadratic Bezier segments through (thr_mid, thr_hover)) for a stick 0..1 that has
    /// already been mapped from min_check.
    [[nodiscard]] double curve(double x) const;
    /// Motor output (0..1, as the ESC command) for a throttle channel position (0..1,
    /// 1000 to 2000 us), as rc.c and mixer.c compute it.
    [[nodiscard]] double motorOutput(double stick) const;
    /// Inverse of motorOutput.
    [[nodiscard]] double stickFor(double motor_output) const;
    /// The throttle number Betaflight's OSD shows for a channel position (0..1).
    [[nodiscard]] double osdPercent(double stick) const;
};
/// Reads motor_idle, min_check and the throttle curve and limit (thr_mid, thr_hover,
/// thr_expo, throttle_limit_type, throttle_limit_percent) of the rate profile selected last, as a
/// diff all leaves it ("rateprofile N" lines switch profiles).
ThrottleMap throttleMapFromCli(const std::vector<std::string>& lines);

/// Mass properties derived from the component layout.
struct MassProperties {
    double total_kg = 0.0;
    Vec3 com_from_plate;   ///< m, FRD, centre of mass relative to the frame plate centre
    Vec3 inertia_diag;     ///< kg m^2 about the centre of mass
    double rotor_height_m = 0.0;  ///< prop plane above the centre of mass
};
MassProperties estimateMassProperties(const DroneSpec& spec);

/// Derives the full physics parameter set. `notes` (optional) receives one line per
/// derived or overridden value, for the builder UI and for review.
DroneParams buildDrone(const DroneSpec& spec, std::vector<std::string>* notes = nullptr);

}  // namespace fpv
