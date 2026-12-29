#pragma once

// Log replay and fitting (milestone M1.6).
//
// A Betaflight blackbox log, exported to CSV by tools/fpvfit/bbl_decode.py --csv, is
// replayed through the same motor, prop and battery code the flight uses:
//
//   thrust      logged rpm -> prop thrust, against the accelerometer's specific force
//   powertrain  logged motor duty and battery voltage -> motor rpm and battery current
//   battery     logged current -> terminal voltage
//   attitude    logged rpm -> body torques, against the gyro's angular acceleration
//
// Each comparison isolates a few parameters, so they can be fitted one after the other
// (apps/fit). Only flying frames count: armed, throttle above idle, all rpm valid.

#include <array>
#include <functional>
#include <string>
#include <vector>

#include "fpv/drone.hpp"

namespace fpv {

struct LogSample {
    double t = 0.0;                  ///< s
    bool armed = false;
    double throttle_us = 1000.0;     ///< rcCommand[3] after the throttle curve
    Vec3 gyro_dps;                   ///< Betaflight roll, pitch, yaw rates, deg/s (forward-left-up)
    Vec3 acc_g;                      ///< accelerometer, g (z about +1 when level)
    std::array<double, kMotorCount> duty{};  ///< DShot command 0..1, Betaflight motor order
    std::array<double, kMotorCount> rpm{};
    double vbat = 0.0;               ///< V, as the flight controller measured it
    double current = 0.0;            ///< A, as its current sensor read it
    // From here on only in CSVs of the newer decoder (FlightLog::has_attitude).
    Vec3 rc;                         ///< roll, pitch, yaw rcCommand, -500..500
    Quat attitude;                   ///< Betaflight's estimate, converted to body FRD -> world NED
    double baro_m = 0.0;             ///< barometric altitude, m
    bool acro = true;                ///< no levelling mode (ANGLE, HORIZON) on
};

struct FlightLog {
    std::string name;
    std::vector<LogSample> samples;
    bool has_attitude = false;  ///< sticks, attitude and baro columns present
};

/// Air the logs were flown in (default 21 C at sea level, the game's default too): sets the
/// air density of the replays and the starting temperature of motors and battery. In winter a
/// pack usually comes out of a warm bag: `pack_temp_c` is its temperature at take-off.
void setReplayAtmosphere(double temperature_c, double elevation_m);
void setReplayAtmosphere(double temperature_c, double elevation_m, double pack_temp_c);

/// Reads one CSV written by bbl_decode.py --csv. Returns false with `error` set.
bool loadLogCsv(const std::string& path, FlightLog& log, std::string& error);

/// Keeps every `step`-th sample (logs are 1 kHz; the powertrain replay runs at 100 Hz).
FlightLog decimate(const FlightLog& log, int step);

/// True for frames the fits use: armed, throttle above 1150 us, rpm on all motors.
bool isFlying(const LogSample& s);

// ---------------------------------------------------------------------- comparisons

struct ThrustCheck {
    double model_over_measured = 0.0;  ///< mean model thrust / (mass * g * acc_z)
    long samples = 0;
};
/// Static thrust at the logged rpm against the measured specific force along body z.
ThrustCheck checkThrust(const DroneParams& p, const std::vector<FlightLog>& logs);

struct PowertrainCheck {
    double rpm_rms = 0.0;        ///< relative rms error of motor rpm
    double rpm_bias = 0.0;       ///< mean relative error (model - log) / log
    double current_rms = 0.0;    ///< relative rms error of battery current
    double current_bias = 0.0;
    long samples = 0;
};
/// Drives the four motors with the logged duty and battery voltage (static air);
/// compares rpm and battery current (model total vs `current_scale` * logged).
PowertrainCheck checkPowertrain(const DroneParams& p, const std::vector<FlightLog>& logs,
                                double current_scale = 1.0);

struct BatteryCheck {
    double v_rms = 0.0;   ///< V rms of terminal voltage error
    double v_bias = 0.0;  ///< V, mean (model - log)
    long samples = 0;
};
/// Discharges the battery model with the logged current (times `current_scale`) from
/// the state of charge the first frame's voltage implies; compares terminal voltage.
BatteryCheck checkBattery(const DroneParams& p, const std::vector<FlightLog>& logs, double current_scale = 1.0);

/// State of charge at which the pack shows the log's first voltage under its first current.
double initialSoc(const BatteryParams& battery, const LogSample& first, double current_scale = 1.0);

struct AttitudeFit {
    /// Inertia that best explains the logged angular acceleration from the model's
    /// rotor torques, per axis (kg m^2), and how much of the acceleration it explains.
    Vec3 inertia;
    Vec3 r2;
    long samples = 0;
};
/// Least squares per axis of torque(rpm) = I * angular acceleration (gyro, low-passed
/// at `cutoff_hz` and differentiated).
AttitudeFit fitInertia(const DroneParams& p, const std::vector<FlightLog>& logs, double cutoff_hz = 15.0);

// ---------------------------------------------------------------------- minimiser

/// Nelder-Mead simplex: minimises `f` from `x0` with initial steps `step`.
std::vector<double> nelderMead(const std::function<double(const std::vector<double>&)>& f, std::vector<double> x0,
                               const std::vector<double>& step, int max_evals = 400, double tol = 1e-6);

}  // namespace fpv
