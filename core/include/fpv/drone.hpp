#pragma once

// Rigid-body quadcopter built from the battery, ESC, motor and prop models.
//
// 6-DOF body, full electrical chain, blade-element prop table, the rotor and body
// aerodynamics of aero.hpp (edgewise flow, ram drag, duct lip moment, ground, ceiling
// and wall effect, vortex ring state and propwash) and a spring-damper floor contact.
// Gyro and accel go through the IMU model (noise, bias, motor vibration, frame
// resonance). Jolt collisions follow in M1.3.

#include <array>
#include <string>

#include <memory>
#include <random>
#include <vector>

#include "fpv/aero.hpp"
#include "fpv/battery.hpp"
#include "fpv/collision.hpp"
#include "fpv/math.hpp"
#include "fpv/powertrain.hpp"
#include "fpv/sensors.hpp"

namespace fpv {

inline constexpr int kMotorCount = 4;

/// One rotor: where it sits and which way it spins.
struct RotorLayout {
    Vec3 position_body;  ///< m, FRD, relative to the centre of mass
    int spin = 1;        ///< +1 = clockwise seen from above (rotation about +z down), -1 = CCW
};

/// How one rotor's parts differ from the nominal ones (manufacturing spread, a bent motor
/// mount). Drawn per build from a seed (drone_spec.cpp); all ones by default.
struct RotorVariation {
    double kv_scale = 1.0;
    double resistance_scale = 1.0;
    double ct_scale = 1.0;
    double cp_scale = 1.0;
    double vibration_scale = 1.0;  ///< prop and bell imbalance
    /// Tilt of the thrust axis in the body (x, y components of a unit axis around body -z).
    double tilt_x = 0.0;
    double tilt_y = 0.0;
};

struct ContactParams {
    double stiffness = 1500.0;  ///< N/m per contact point
    double damping = 6.0;       ///< N/(m/s) per contact point
    double friction = 0.6;      ///< Coulomb coefficient
    double slip_velocity = 0.02;  ///< m/s, regularises friction near zero speed
    /// Map collisions (collision.hpp): stiff enough that a 10 m/s hit sinks in about a
    /// centimetre, damped for the given coefficient of restitution.
    double collision_stiffness = 1.0e5;  ///< N/m per contact
    double restitution = 0.35;           ///< PA12 ducts and TPU bumpers
    double collision_friction = 0.5;
    /// Prop damage: an impact faster than this near a rotor nicks its prop (less thrust,
    /// more vibration) until the next reset.
    bool prop_damage = true;
    double damage_speed = 4.0;         ///< m/s
    double damage_per_speed = 0.03;    ///< thrust loss per m/s above damage_speed
    double damage_max = 0.3;
};

struct DroneParams {
    std::string name = "unnamed";
    double mass_dry_kg = 0.116;  ///< everything except the battery
    Vec3 inertia_diag{1.5e-4, 1.5e-4, 2.6e-4};  ///< kg m^2 about FRD axes, with battery
    std::array<RotorLayout, kMotorCount> rotors{};  ///< Betaflight motor order
    std::array<RotorVariation, kMotorCount> rotor_variation{};
    MotorParams motor;
    EscParams esc;
    PropParams prop;
    BatteryParams battery;
    AeroParams aero;
    ContactParams contact;
    SensorParams sensors;
    double avionics_current_a = 0.35;  ///< FC, receiver, VTX and camera
    /// Contact points in body FRD (duct bottoms, battery strap...) for the plain floor
    /// used when there is no collision map.
    std::array<Vec3, 5> contact_points{};
    /// Shape for map collisions; empty means floor contacts only.
    std::vector<CollisionPart> collision_parts;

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

/// What the flight controller's sensors see (gyro and accel through the IMU model).
struct SensorReadings {
    Vec3 gyro;              ///< rad/s, body FRD
    Vec3 accel;             ///< specific force, m/s^2, body FRD (reads -g on z when resting level)
    double pressure_pa = 101325.0;
    double battery_v = 0.0;
    double battery_a = 0.0;
    std::array<double, kMotorCount> motor_rpm{};  ///< as the ESC telemetry reports it (delayed)
};

/// Air density from temperature and elevation (ISA pressure at elevation, dry air).
double airDensity(double temperature_c, double elevation_m);

/// The air the quad flies in, beyond a constant wind.
struct Atmosphere {
    double temperature_c = 21.0;
    double elevation_m = 0.0;
    /// Indoors: the room's volume. The quad's downwash sets the room air moving; the gusts it
    /// meets grow with the power it puts into the air and fade over room_decay_s. 0 = outdoors.
    double room_volume_m3 = 0.0;
    double room_energy_share = 0.05;  ///< share of the induced power that becomes room-scale motion
    double room_decay_s = 10.0;
    double room_gust_share = 0.5;     ///< felt gust rms / mean room air speed
    double room_gust_tau_s = 1.5;
    /// Outdoors: Dryden-type turbulence, rms m/s (horizontal; vertical is 0.6 of it), with
    /// its length scale. 0 = calm.
    double turbulence_ms = 0.0;
    double turbulence_length_m = 20.0;
};

struct Environment {
    double air_density = airDensity(21.0, 0.0);  ///< set from the atmosphere by Drone::setAtmosphere
    Atmosphere atmosphere;
    double floor_z = 0.0;   ///< world z of the floor (NED, so the floor is at z = 0)
    Vec3 wind_world;        ///< m/s
    /// Walls and ceilings for the aero surface effects (the floor is always included).
    std::vector<AeroPlane> surfaces;
    /// Static map for collisions. Without one, the floor at floor_z is the only contact.
    std::shared_ptr<const CollisionWorld> world;
};

class Drone {
public:
    explicit Drone(const DroneParams& params, double battery_soc = 1.0);

    /// Advance the simulation by `dt` with motor commands 0..1 in Betaflight motor order.
    void step(const std::array<double, kMotorCount>& motor_cmd, double dt);

    void reset(const RigidState& s, double battery_soc = 1.0);

    [[nodiscard]] const RigidState& state() const { return s_; }
    [[nodiscard]] RigidState& mutableState() { return s_; }
    /// Puts rotor `i` at speed `w` (rad/s) with shaft torque `tau` (Nm) for the next step, for
    /// log replays that take the rpm from the log.
    void setMotorState(int i, double w, double tau) { motors_[static_cast<std::size_t>(i)].setState(w, tau); }
    [[nodiscard]] const SensorReadings& sensors() const { return sensors_; }
    [[nodiscard]] const DroneParams& params() const { return p_; }
    [[nodiscard]] const Battery& battery() const { return battery_; }
    [[nodiscard]] const MotorEsc& motor(int i) const { return motors_[static_cast<std::size_t>(i)]; }
    [[nodiscard]] Environment& environment() { return env_; }
    /// Sets temperature, elevation (air density), room or outdoor turbulence; motors and
    /// battery take the air temperature.
    void setAtmosphere(const Atmosphere& a);
    /// Temperature the pack starts with at the next reset (a pack kept warm in winter).
    void setPackTemperature(double c) { p_.battery.start_temp_c = c; }
    /// Gust velocity of the air around the quad (room recirculation or outdoor turbulence), world.
    [[nodiscard]] const Vec3& gust() const { return gust_world_; }
    /// Wake-puff air velocity at rotor `i`, world.
    [[nodiscard]] const Vec3& wakeField(int i) const { return wake_field_[static_cast<std::size_t>(i)]; }
    /// Surface proximity 0..1 of rotor `i` (turbulence near floors, walls, furniture).
    [[nodiscard]] double surfaceProximity(int i) const { return proximity_[static_cast<std::size_t>(i)]; }
    /// Surface thrust gain of rotor `i` (ground, ceiling effect), smoothed.
    [[nodiscard]] double surfaceGain(int i) const { return surface_gain_[static_cast<std::size_t>(i)]; }
    /// Damage 0..1 of prop `i`.
    [[nodiscard]] double propDamage(int i) const { return damage_[static_cast<std::size_t>(i)]; }
    [[nodiscard]] std::size_t wakePuffs() const { return puffs_.size(); }
    [[nodiscard]] double time() const { return t_; }
    [[nodiscard]] double totalThrust() const { return last_total_thrust_; }
    [[nodiscard]] bool onGround() const { return on_ground_; }
    /// Lowest point of the drone below the centre of mass when level (body z, m).
    [[nodiscard]] double lowestPoint() const;
    /// Contacts with the map in the last step.
    [[nodiscard]] const std::vector<Contact>& contacts() const { return contacts_; }
    /// Impacts so far (a contact starting at more than 1 m/s) and the last one's speed.
    [[nodiscard]] long impacts() const { return impacts_; }
    [[nodiscard]] double lastImpactSpeed() const { return last_impact_speed_; }
    /// Vortex ring / propwash intensity 0..1 of rotor `i` in the last step.
    [[nodiscard]] double vortexRing(int i) const { return wakes_[static_cast<std::size_t>(i)].intensity(); }
    /// Thrust of rotor `i` in the last step, N.
    [[nodiscard]] double rotorThrust(int i) const { return rotor_thrust_[static_cast<std::size_t>(i)]; }

private:
    struct WakePuff {
        Vec3 pos;         ///< world
        Vec3 dir;         ///< unit direction of the jet (world)
        double u0 = 0.0;  ///< speed relative to the ambient air at emission
        double x0 = 0.1;  ///< jet decay length
        double r0 = 0.05;
        double s = 0.0;   ///< distance travelled
        double age = 0.0;
        [[nodiscard]] double speed() const { return u0 * x0 / (x0 + s); }
        [[nodiscard]] double radius() const { return r0 + 0.2 * s; }
    };

    void collideWithMap(Vec3& force_body, Vec3& torque_body);
    void updateAtmosphere(double induced_power, double dt);
    void castSurfaces();
    void updateWake(double dt_field);
    void damageProps();
    double gauss() { return gauss_(rng_); }

    DroneParams p_;
    Environment env_;
    Battery battery_;
    std::array<MotorEsc, kMotorCount> motors_;
    std::array<RotorWake, kMotorCount> wakes_{};
    std::array<double, kMotorCount> rotor_thrust_{};
    std::vector<AeroPlane> planes_;
    std::array<std::vector<AeroPlane>, kMotorCount> rotor_planes_;
    std::array<double, kMotorCount> surface_gain_{1.0, 1.0, 1.0, 1.0};
    std::array<double, kMotorCount> proximity_{};
    std::array<OuNoise, kMotorCount> surf_thrust_noise_{}, surf_x_noise_{}, surf_y_noise_{}, wake_noise_{};
    double ray_timer_ = 1e9;
    std::vector<WakePuff> puffs_;
    double emit_timer_ = 0.0;
    double field_timer_ = 0.0;
    double mean_induced_ = 0.0;
    std::array<Vec3, kMotorCount> wake_field_{};
    std::array<Vec3, kMotorCount> rotor_world_{};
    double room_energy_ = 0.0;
    std::array<OuNoise, 3> gust_noise_{};
    Vec3 gust_world_;
    std::array<double, kMotorCount> damage_{};
    /// Motor commands and rpm telemetry in flight (ring buffers for the ESC delays).
    static constexpr int kDelayRing = 64;
    std::array<std::array<double, kMotorCount>, kDelayRing> cmd_ring_{};
    std::array<std::array<double, kMotorCount>, kDelayRing> rpm_ring_{};
    int ring_pos_ = 0;
    std::normal_distribution<double> gauss_{0.0, 1.0};
    std::mt19937 rng_;
    ImuModel imu_;
    std::shared_ptr<const DroneCollider> collider_;
    std::vector<Contact> contacts_;
    long impacts_ = 0;
    double last_impact_speed_ = 0.0;
    RigidState s_;
    SensorReadings sensors_;
    double mass_;
    double bus_current_ = 0.0;
    double last_total_thrust_ = 0.0;
    bool on_ground_ = false;
    double t_ = 0.0;
};

}  // namespace fpv
