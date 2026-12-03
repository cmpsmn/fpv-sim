#pragma once

// Rigid-body quadcopter built from the battery, ESC, motor and prop models.
//
// 6-DOF body, full electrical chain, blade-element prop table, the rotor and body
// aerodynamics of aero.hpp (edgewise flow, ram drag, duct lip moment, ground, ceiling
// and wall effect, vortex ring state and propwash) and a spring-damper floor contact.
// Sensor noise and Jolt collisions follow in M1.3.

#include <array>
#include <string>

#include <random>
#include <vector>

#include "fpv/aero.hpp"
#include "fpv/battery.hpp"
#include "fpv/math.hpp"
#include "fpv/powertrain.hpp"

namespace fpv {

inline constexpr int kMotorCount = 4;

/// One rotor: where it sits and which way it spins.
struct RotorLayout {
    Vec3 position_body;  ///< m, FRD, relative to the centre of mass
    int spin = 1;        ///< +1 = clockwise seen from above (rotation about +z down), -1 = CCW
};

struct ContactParams {
    double stiffness = 1500.0;  ///< N/m per contact point
    double damping = 6.0;       ///< N/(m/s) per contact point
    double friction = 0.6;      ///< Coulomb coefficient
    double slip_velocity = 0.02;  ///< m/s, regularises friction near zero speed
};

struct DroneParams {
    std::string name = "unnamed";
    double mass_dry_kg = 0.116;  ///< everything except the battery
    Vec3 inertia_diag{1.5e-4, 1.5e-4, 2.6e-4};  ///< kg m^2 about FRD axes, with battery
    std::array<RotorLayout, kMotorCount> rotors{};  ///< Betaflight motor order
    MotorParams motor;
    EscParams esc;
    PropParams prop;
    BatteryParams battery;
    AeroParams aero;
    ContactParams contact;
    double avionics_current_a = 0.35;  ///< FC, receiver, VTX and camera
    /// Contact points in body FRD (duct bottoms, battery strap...).
    std::array<Vec3, 5> contact_points{};

    [[nodiscard]] double totalMass() const;
};

/// Places motors for a Quad X of `diagonal_m` motor-to-motor diagonal in Betaflight
/// order (1 rear-right, 2 front-right, 3 rear-left, 4 front-left) with the default
/// "props in" directions (1 and 4 clockwise, 2 and 3 counter-clockwise).
std::array<RotorLayout, kMotorCount> quadXLayout(double diagonal_m, double rotor_height_m = 0.0);

struct RigidState {
    Vec3 position;          ///< m, world NED
    Vec3 velocity;          ///< m/s, world NED
    Quat attitude;          ///< body -> world
    Vec3 rates;             ///< rad/s, body FRD
};

/// What the flight controller's sensors see. Ideal values for now.
struct SensorReadings {
    Vec3 gyro;              ///< rad/s, body FRD
    Vec3 accel;             ///< specific force, m/s^2, body FRD (reads -g on z when resting level)
    double pressure_pa = 101325.0;
    double battery_v = 0.0;
    double battery_a = 0.0;
    std::array<double, kMotorCount> motor_rpm{};
};

struct Environment {
    double air_density = kAirDensitySeaLevel;
    double floor_z = 0.0;   ///< world z of the floor (NED, so the floor is at z = 0)
    Vec3 wind_world;        ///< m/s
    /// Walls and ceilings for the aero surface effects (the floor is always included).
    std::vector<AeroPlane> surfaces;
};

class Drone {
public:
    explicit Drone(const DroneParams& params, double battery_soc = 1.0);

    /// Advance the simulation by `dt` with motor commands 0..1 in Betaflight motor order.
    void step(const std::array<double, kMotorCount>& motor_cmd, double dt);

    void reset(const RigidState& s, double battery_soc = 1.0);

    [[nodiscard]] const RigidState& state() const { return s_; }
    [[nodiscard]] RigidState& mutableState() { return s_; }
    [[nodiscard]] const SensorReadings& sensors() const { return sensors_; }
    [[nodiscard]] const DroneParams& params() const { return p_; }
    [[nodiscard]] const Battery& battery() const { return battery_; }
    [[nodiscard]] const MotorEsc& motor(int i) const { return motors_[static_cast<std::size_t>(i)]; }
    [[nodiscard]] Environment& environment() { return env_; }
    [[nodiscard]] double time() const { return t_; }
    [[nodiscard]] double totalThrust() const { return last_total_thrust_; }
    [[nodiscard]] bool onGround() const { return on_ground_; }
    /// Vortex ring / propwash intensity 0..1 of rotor `i` in the last step.
    [[nodiscard]] double vortexRing(int i) const { return wakes_[static_cast<std::size_t>(i)].intensity(); }
    /// Thrust of rotor `i` in the last step, N.
    [[nodiscard]] double rotorThrust(int i) const { return rotor_thrust_[static_cast<std::size_t>(i)]; }

private:
    DroneParams p_;
    Environment env_;
    Battery battery_;
    std::array<MotorEsc, kMotorCount> motors_;
    std::array<RotorWake, kMotorCount> wakes_{};
    std::array<double, kMotorCount> rotor_thrust_{};
    std::vector<AeroPlane> planes_;
    std::mt19937 rng_;
    RigidState s_;
    SensorReadings sensors_;
    double mass_;
    double bus_current_ = 0.0;
    double last_total_thrust_ = 0.0;
    bool on_ground_ = false;
    double t_ = 0.0;
};

}  // namespace fpv
