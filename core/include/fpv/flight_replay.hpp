#pragma once

// Replay of a whole flight through the drone's aerodynamics (needs a log with attitude and
// barometer, FlightLog::has_attitude).
//
// Attitude and body rates come from the log, so nothing drifts away; the rotors turn at the
// logged rpm, or (drive_motors) at the rpm the motor model reaches from the logged duty and
// voltage. The velocity is the model's own: thrust and drag of drone.hpp integrated over the
// flight. That gives the airspeed no sensor on the quad measures, and with it the inflow
// that takes thrust and torque off the props in fast flight. Compared with the log:
//
//   accelerometer   thrust along z, drag along x and y (below kAccMaxRpm only)
//   barometer       climb over kClimbWindow seconds
//   gyro            angular acceleration from the rotor and aero torques
//   rpm, current    with drive_motors
//
// Above about 45k rpm the Pavo20's accelerometer reads close to 0 g while the barometer
// shows a steady 20 m/s climb: vibration beyond what the sensor can average out. Fits that
// trust it there make punch-outs far too weak.

#include <array>
#include <vector>

#include "fpv/drone.hpp"
#include "fpv/replay.hpp"

namespace fpv {

struct FlightFrame {
    double t = 0.0;
    bool use = false;       ///< flying, settled after take-off
    Vec3 acc_model, acc_log;      ///< specific force, g, body FRD
    Vec3 ang_acc_model, ang_acc_log;  ///< rad/s^2, body FRD (model: with the model's inertia)
    double alt_model = 0.0, alt_log = 0.0;  ///< m
    double rpm_model = 0.0, rpm_log = 0.0;  ///< mean of the four motors
    double duty = 0.0;
    double current_model = 0.0, current_log = 0.0;  ///< A
    double airspeed = 0.0;  ///< m/s
    double v_axial = 0.0;   ///< m/s along the thrust axis (climb positive)
};

/// Replays at `dt` steps (the logs' 1 kHz is decimated to it).
std::vector<FlightFrame> replayFlight(const DroneParams& p, const FlightLog& log, const Atmosphere& air,
                                      bool drive_motors, const Vec3& wind = {}, double dt = 0.002);

struct FlightCheck {
    double acc_rms_xy = 0.0, acc_rms_z = 0.0, acc_bias_z = 0.0;  ///< g, below 4 Hz
    double climb_rms = 0.0, climb_bias = 0.0;  ///< m over kClimbWindow
    double rpm_rms = 0.0, rpm_bias = 0.0;      ///< relative
    double current_rms = 0.0, current_bias = 0.0;  ///< A
    double balance_rms = 0.0;  ///< rad/s^2 below 2 Hz, roll and pitch: torques that should cancel
    double seconds = 0.0;
};

inline constexpr double kAccMaxRpm = 40000.0;
inline constexpr double kClimbWindow = 1.5;  // s

/// `baro_speed_error`: metres the barometer reads high per (m/s)^2 of airspeed. The air rushing
/// past the open frame changes the pressure at the sensor (at 15 m/s the dynamic pressure is
/// worth 11 m of altitude), so a fit has to allow for it.
FlightCheck checkFlight(const std::vector<FlightFrame>& f, double current_scale = 1.0, double baro_speed_error = 0.0);

/// Joins the checks of several flights, weighted by their length.
FlightCheck combine(const std::vector<FlightCheck>& parts);

}  // namespace fpv
