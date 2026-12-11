#include "fpv/drone.hpp"

#include <algorithm>
#include <cmath>

namespace fpv {

double DroneParams::totalMass() const { return mass_dry_kg + battery.mass_kg; }

std::array<RotorLayout, kMotorCount> quadXLayout(double diagonal_m, double rotor_height_m) {
    const double a = diagonal_m / (2.0 * std::sqrt(2.0));
    const double z = -rotor_height_m;  // FRD: up is -z
    return {{
        {{-a, +a, z}, +1},  // 1 rear-right, CW
        {{+a, +a, z}, -1},  // 2 front-right, CCW
        {{-a, -a, z}, -1},  // 3 rear-left, CCW
        {{+a, -a, z}, +1},  // 4 front-left, CW
    }};
}

namespace {

// A prop spun backwards (crash flip) runs its airfoils from the trailing edge: about half
// the thrust for the same rpm, while its drag torque stays about the same.
constexpr double kReversedThrust = 0.5;
constexpr double kReversedTorque = 1.0;

std::array<MotorEsc, kMotorCount> makeMotors(const DroneParams& p) {
    return {MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop),
            MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop)};
}

/// International standard atmosphere pressure at altitude `h` metres above sea level.
double pressureAtAltitude(double h) { return 101325.0 * std::pow(1.0 - 2.25577e-5 * h, 5.25588); }

}  // namespace

Drone::Drone(const DroneParams& params, double battery_soc)
    : p_(params), battery_(params.battery, battery_soc), motors_(makeMotors(params)), rng_(params.aero.noise_seed), imu_(params.sensors),
      mass_(params.totalMass()) {
    sensors_.battery_v = battery_.terminalVoltage(0.0);
    if (!p_.collision_parts.empty()) {
        collider_ = std::make_shared<DroneCollider>(p_.collision_parts);
    }
}

void Drone::reset(const RigidState& s, double battery_soc) {
    s_ = s;
    battery_ = Battery(p_.battery, battery_soc);
    for (auto& m : motors_) {
        m.reset();
    }
    for (auto& w : wakes_) {
        w.reset();
    }
    rotor_thrust_ = {};
    contacts_.clear();
    impacts_ = 0;
    last_impact_speed_ = 0.0;
    rng_.seed(p_.aero.noise_seed);
    imu_.reset();
    bus_current_ = 0.0;
    t_ = 0.0;
    sensors_ = {};
    sensors_.battery_v = battery_.terminalVoltage(0.0);
}

double Drone::lowestPoint() const {
    double z = 0.0;
    for (const Vec3& c : p_.contact_points) {
        z = std::max(z, c.z);
    }
    for (const CollisionPart& c : p_.collision_parts) {
        z = std::max(z, c.center.z + c.half.z);
    }
    return z;
}

void Drone::collideWithMap(Vec3& force_body, Vec3& torque_body) {
    const Quat& q = s_.attitude;
    const bool was_touching = !contacts_.empty();
    contacts_.clear();
    collider_->collide(*env_.world, s_.position, q, contacts_);
    on_ground_ = false;
    if (contacts_.empty()) {
        return;
    }
    // Spring-damper per contact. The damping gives the restitution with the mass shared
    // over the touching contacts: zeta = -ln(e) / sqrt(pi^2 + ln(e)^2).
    const ContactParams& cp = p_.contact;
    const double k = cp.collision_stiffness;
    const double ln_e = std::log(clamp(cp.restitution, 0.01, 0.99));
    const double zeta = -ln_e / std::sqrt(kPi * kPi + ln_e * ln_e);
    double overlaps = 0.0;
    for (const Contact& ct : contacts_) {
        overlaps += ct.weight;
    }
    const double c = 2.0 * zeta * std::sqrt(k * mass_ / std::max(overlaps, 1.0));
    double approach_max = 0.0;
    for (const Contact& ct : contacts_) {
        const Vec3 r_world = ct.point - s_.position;
        const Vec3 v_point = s_.velocity + q.rotate(s_.rates.cross(q.rotateInv(r_world)));
        const double v_n = v_point.dot(ct.normal);  // < 0 while closing
        approach_max = std::max(approach_max, -v_n);
        double normal = ct.weight * (k * ct.depth - c * v_n);
        if (normal <= 0.0) {
            continue;  // separating faster than the spring pushes: contacts never pull
        }
        const Vec3 v_t = v_point - ct.normal * v_n;
        const double speed_t = v_t.norm();
        const double mu = cp.collision_friction * normal / std::max(speed_t, cp.slip_velocity);
        const Vec3 f_world = ct.normal * normal - v_t * mu;
        const Vec3 f_body = q.rotateInv(f_world);
        force_body += f_body;
        torque_body += q.rotateInv(r_world).cross(f_body);
        if (ct.normal.z < -0.7) {
            on_ground_ = true;  // resting on something below
        }
    }
    if (!was_touching && approach_max > 1.0) {
        ++impacts_;
        last_impact_speed_ = approach_max;
    }
}

void Drone::step(const std::array<double, kMotorCount>& motor_cmd, double dt) {
    const Quat& q = s_.attitude;
    const Vec3 w = s_.rates;
    const double rho = env_.air_density;

    // Air velocity relative to the body, in body axes.
    const Vec3 v_air_body = q.rotateInv(s_.velocity - env_.wind_world);

    // --- Electrical: battery voltage from last step's current draw ---
    const double v_bus = battery_.terminalVoltage(bus_current_);

    Vec3 force_body;   // aerodynamic + contact forces, body frame
    Vec3 torque_body;
    Vec3 rotor_momentum_body;  // sum of spinning rotor angular momenta
    double bus_current = p_.avionics_current_a;
    double total_thrust = 0.0;

    const AeroParams& aero = p_.aero;
    const Vec3 up_world = q.rotate({0.0, 0.0, -1.0});  // rotor thrust axis
    const Vec3 v_air_world = s_.velocity - env_.wind_world;
    const double radius = 0.5 * p_.prop.diameter_m;
    const double disc_area = kPi * radius * radius;

    planes_.clear();
    planes_.push_back({{0.0, 0.0, env_.floor_z}, {0.0, 0.0, -1.0}});
    planes_.insert(planes_.end(), env_.surfaces.begin(), env_.surfaces.end());

    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        const RotorLayout& r = p_.rotors[idx];
        MotorEsc& m = motors_[idx];
        // Reversed (crash flip): the prop blows upward, with the airfoil running backwards.
        const bool reversed = m.omega() < 0.0;
        const double w_abs = std::fabs(m.omega());
        const double n = w_abs / (2.0 * kPi);

        // Air velocity at the rotor (body translation plus rotation about the CoM).
        const Vec3 v_rotor = v_air_body + w.cross(r.position_body);
        // Rotor axis points up in the body (-z FRD); axial inflow is air coming from above,
        // i.e. the rotor moving upward relative to the air.
        const double v_axial = -v_rotor.z;  // FRD z down: moving up gives v.z < 0
        const Vec3 v_inplane{v_rotor.x, v_rotor.y, 0.0};
        const double v_edge = v_inplane.norm();

        const PropForces pf = propForces(p_.prop, w_abs, reversed ? -v_axial : v_axial, rho);
        double thrust = pf.thrust_n * (reversed ? kReversedThrust : 1.0);
        double load_torque = pf.torque_nm * (reversed ? kReversedTorque : 1.0);

        // Edgewise flow: translational lift and torque relief.
        double v_induced = 0.0;
        if (aero.translational_lift) {
            const EdgewiseResult ew = edgewiseFlow(p_.prop, aero.ducted, w_abs, reversed ? -v_axial : v_axial, v_edge);
            thrust *= ew.thrust_ratio;
            load_torque *= ew.torque_ratio;
            v_induced = ew.v_induced > 0.0 ? ew.v_induced : inducedVelocity(p_.prop, aero.ducted, thrust, rho);
        } else {
            v_induced = inducedVelocity(p_.prop, aero.ducted, thrust, rho);
        }

        // Ground, ceiling and wall effect.
        const Vec3 rotor_world = s_.position + q.rotate(r.position_body);
        // (Reversed, the rotor blows the other way: no ground cushion or wake to fly into.)
        const SurfaceResult sr = reversed ? SurfaceResult{} : surfaceEffect(aero, radius, rotor_world, up_world, thrust, planes_);
        if (!reversed) {
            thrust *= sr.thrust_gain;
        }

        // Vortex ring state and propwash: the rotor pushes air along -axis; moving along
        // that (lagged) wake at about the induced velocity re-ingests it.
        RotorWake& wake = wakes_[idx];
        const Vec3 v_rotor_air_world = v_air_world + q.rotate(w.cross(r.position_body));
        const double vrs = wake.update(aero, -up_world, v_induced, v_rotor_air_world, dt);
        const double xi = wake.noise(aero, rng_, dt);
        if (aero.vortex_ring && vrs > 0.0 && !reversed) {
            const double fluct = aero.vrs_thrust_noise * vrs * xi;
            thrust *= std::max(0.0, (1.0 - aero.vrs_thrust_loss * vrs) * (1.0 + fluct));
            load_torque *= std::max(0.0, 1.0 + 0.5 * fluct);
        }
        rotor_thrust_[idx] = thrust;
        total_thrust += thrust;

        const Vec3 thrust_vec{0.0, 0.0, reversed ? thrust : -thrust};
        force_body += thrust_vec;
        torque_body += r.position_body.cross(thrust_vec);

        // In-plane drag: ram drag of the air the rotor turns to its axis, plus blade
        // profile drag (H-force).
        const double mdot = rho * disc_area * (std::max(v_axial, 0.0) + v_induced);
        const Vec3 drag = v_inplane * (-(aero.ram_drag_factor * mdot + aero.rotor_drag_coeff * n));
        force_body += drag;
        torque_body += r.position_body.cross(drag);

        // Lip (or flapping) moment: the windward side lifts more, tilting the rotor away
        // from the airflow.
        if (v_edge > 1e-3 && aero.lip_moment_coeff > 0.0) {
            const Vec3 windward = v_inplane / v_edge;
            const double lift = aero.lip_moment_coeff * mdot * v_edge;
            torque_body += (windward * radius).cross(Vec3{0.0, 0.0, -lift});
        }

        // Wall pull.
        if (sr.force_world.norm2() > 0.0) {
            const Vec3 f = q.rotateInv(sr.force_world);
            force_body += f;
            torque_body += r.position_body.cross(f);
        }

        // Reaction of the motor's shaft torque on the frame (yaw), about body z.
        torque_body += Vec3{0.0, 0.0, -static_cast<double>(r.spin) * m.shaftTorque()};

        rotor_momentum_body += Vec3{0.0, 0.0, static_cast<double>(r.spin) * m.totalInertia() * m.omega()};

        // Advance the motor with the aero load of this step.
        m.step(motor_cmd[idx], v_bus, load_torque, dt);
        bus_current += m.busCurrent();
    }
    last_total_thrust_ = total_thrust;

    // Body drag.
    const Vec3 v = v_air_body;
    const Vec3 v_abs{std::fabs(v.x), std::fabs(v.y), std::fabs(v.z)};
    force_body -= p_.aero.drag_linear.mul(v) + p_.aero.drag_quadratic.mul(v_abs.mul(v));

    if (env_.world && collider_) {
        collideWithMap(force_body, torque_body);
    } else {
        // Floor contact: spring-damper per contact point with regularised Coulomb friction.
        on_ground_ = false;
        for (const Vec3& c : p_.contact_points) {
            const Vec3 c_world = s_.position + q.rotate(c);
            const double pen = c_world.z - env_.floor_z;  // > 0 when below the floor
            if (pen <= 0.0) {
                continue;
            }
            on_ground_ = true;
            const Vec3 v_c_world = s_.velocity + q.rotate(w.cross(c));
            // Moving down (v.z > 0) compresses the contact, so damping adds to the push.
            double normal = p_.contact.stiffness * pen + p_.contact.damping * v_c_world.z;
            if (normal < 0.0) {
                normal = 0.0;  // contacts push, never pull
            }
            const Vec3 v_t{v_c_world.x, v_c_world.y, 0.0};
            const double speed_t = v_t.norm();
            const double mu = p_.contact.friction * normal / std::max(speed_t, p_.contact.slip_velocity);
            const Vec3 f_world = Vec3{0.0, 0.0, -normal} - v_t * mu;
            const Vec3 f_body = q.rotateInv(f_world);
            force_body += f_body;
            torque_body += c.cross(f_body);
        }
    }

    // Gyroscopic torque of the spinning rotors.
    torque_body -= w.cross(rotor_momentum_body);

    // --- Rigid body (semi-implicit Euler) ---
    const Vec3 force_world = q.rotate(force_body);
    const Vec3 accel_world = force_world / mass_ + Vec3{0.0, 0.0, kGravity};
    s_.velocity += accel_world * dt;
    s_.position += s_.velocity * dt;

    const Vec3& inertia = p_.inertia_diag;
    const Vec3 iw = inertia.mul(w);
    const Vec3 w_dot = (torque_body - w.cross(iw)).mul({1.0 / inertia.x, 1.0 / inertia.y, 1.0 / inertia.z});
    s_.rates += w_dot * dt;
    s_.attitude = s_.attitude.integrated(s_.rates, dt);

    // --- Battery ---
    bus_current_ = bus_current;
    battery_.step(bus_current, dt);
    t_ += dt;

    // --- Sensors ---
    std::array<double, kMotorCount> omegas{};
    for (int i = 0; i < kMotorCount; ++i) {
        omegas[static_cast<std::size_t>(i)] = std::fabs(motors_[static_cast<std::size_t>(i)].omega());
    }
    // Specific force: everything except gravity.
    imu_.sample(s_.rates, force_body / mass_, omegas, dt, sensors_.gyro, sensors_.accel);
    sensors_.pressure_pa = pressureAtAltitude(-s_.position.z);
    sensors_.battery_v = battery_.terminalVoltage(bus_current_);
    sensors_.battery_a = bus_current_;
    for (int i = 0; i < kMotorCount; ++i) {
        sensors_.motor_rpm[static_cast<std::size_t>(i)] = radSToRpm(std::fabs(motors_[static_cast<std::size_t>(i)].omega()));
    }
}

}  // namespace fpv
