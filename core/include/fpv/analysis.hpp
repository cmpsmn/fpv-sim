#pragma once

// Steady-state analysis of a drone spec: the "derived stats" the builder shows (F2).
// Uses the same motor, prop and battery code as the flight, so the two cannot disagree.

#include "fpv/drone.hpp"
#include "fpv/drone_spec.hpp"

namespace fpv {

struct OperatingPoint {
    double duty = 0.0;
    double rpm = 0.0;
    double thrust_n = 0.0;   ///< per motor
    double current_a = 0.0;  ///< bus current per motor
    double bus_v = 0.0;
};

/// Steady state of one motor at `duty` on a battery at `soc`, static air, with the
/// battery sagging under the current of all four motors plus avionics.
OperatingPoint steadyState(const DroneParams& p, double duty, double soc = 1.0);

struct DerivedStats {
    double all_up_mass_kg = 0.0;
    double max_thrust_per_motor_n = 0.0;  ///< full throttle, full pack
    double thrust_to_weight = 0.0;
    double hover_throttle = 0.0;  ///< motor duty 0..1 at 50 % charge
    /// Throttle stick position (0..1) for that duty through Betaflight's throttle curve
    /// and motor idle (ThrottleMap).
    double hover_stick = 0.0;
    double hover_current_a = 0.0; ///< whole quad at 50 % charge
    double hover_rpm = 0.0;
    double max_rpm = 0.0;
    double flight_time_hover_min = 0.0;  ///< using 80 % of capacity
};

/// `throttle` is the Betaflight stick-to-motor mapping used for hover_stick.
DerivedStats deriveStats(const DroneParams& p, const ThrottleMap& throttle = {});

}  // namespace fpv
