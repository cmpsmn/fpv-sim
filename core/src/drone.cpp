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

std::array<MotorEsc, kMotorCount> makeMotors(const DroneParams& p) {
    return {MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop),
            MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop)};
}

/// International standard atmosphere pressure at altitude `h` metres above sea level.
double pressureAtAltitude(double h) { return 101325.0 * std::pow(1.0 - 2.25577e-5 * h, 5.25588); }

}  // namespace

Drone::Drone(const DroneParams& params, double battery_soc)
    : p_(params), battery_(params.battery, battery_soc), motors_(makeMotors(params)),
      mass_(params.totalMass()) {
    sensors_.battery_v = battery_.terminalVoltage(0.0);
}

void Drone::reset(const RigidState& s, double battery_soc) {
    s_ = s;
    battery_ = Battery(p_.battery, battery_soc);
    for (auto& m : motors_) {
        m.reset();
    }
    bus_current_ = 0.0;
    t_ = 0.0;
    sensors_ = {};
    sensors_.battery_v = battery_.terminalVoltage(0.0);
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

    const Vec3 up_body = q.rotateInv({0.0, 0.0, -1.0});

    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        const RotorLayout& r = p_.rotors[idx];
        MotorEsc& m = motors_[idx];

        // Air velocity at the rotor (body translation plus rotation about the CoM).
        const Vec3 v_rotor = v_air_body + w.cross(r.position_body);
        // Rotor axis points up in the body (-z FRD); axial inflow is air coming from above,
        // i.e. the rotor moving upward relative to the air.
        const double v_axial = -v_rotor.z;  // FRD z down: moving up gives v.z < 0
        const PropForces pf = propForces(p_.prop, m.omega(), v_axial, rho);

        // Ground effect (Cheeseman-Bennett): rotor height above the floor, measured
        // straight down in the world.
        double thrust = pf.thrust_n;
        if (p_.aero.ground_effect && up_body.z < -0.5) {  // only while roughly upright
            const Vec3 rotor_world = s_.position + q.rotate(r.position_body);
            const double h = env_.floor_z - rotor_world.z;
            const double radius = 0.5 * p_.prop.diameter_m;
            if (h > 0.0) {
                const double k = radius / (4.0 * h);
                const double gain = k < 0.999 ? 1.0 / (1.0 - k * k) : p_.aero.ground_effect_max_gain;
                thrust *= std::min(gain, p_.aero.ground_effect_max_gain);
            }
        }
        total_thrust += thrust;

        const Vec3 thrust_vec{0.0, 0.0, -thrust};
        force_body += thrust_vec;
        torque_body += r.position_body.cross(thrust_vec);

        // Rotor H-force: blades in edgewise flow drag the rotor along with the air.
        const double n = m.omega() / (2.0 * kPi);
        const Vec3 v_inplane{v_rotor.x, v_rotor.y, 0.0};
        const Vec3 h_force = v_inplane * (-p_.aero.rotor_drag_coeff * n);
        force_body += h_force;
        torque_body += r.position_body.cross(h_force);

        // Reaction of the motor's shaft torque on the frame (yaw), about body z.
        torque_body += Vec3{0.0, 0.0, -static_cast<double>(r.spin) * m.shaftTorque()};

        rotor_momentum_body += Vec3{0.0, 0.0, static_cast<double>(r.spin) * m.totalInertia() * m.omega()};

        // Advance the motor with the aero load of this step.
        m.step(motor_cmd[idx], v_bus, pf.torque_nm, dt);
        bus_current += m.busCurrent();
    }
    last_total_thrust_ = total_thrust;

    // Body drag.
    const Vec3 v = v_air_body;
    const Vec3 v_abs{std::fabs(v.x), std::fabs(v.y), std::fabs(v.z)};
    force_body -= p_.aero.drag_linear.mul(v) + p_.aero.drag_quadratic.mul(v_abs.mul(v));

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

    // --- Sensors (ideal for now) ---
    sensors_.gyro = s_.rates;
    sensors_.accel = force_body / mass_;  // specific force: everything except gravity
    sensors_.pressure_pa = pressureAtAltitude(-s_.position.z);
    sensors_.battery_v = battery_.terminalVoltage(bus_current_);
    sensors_.battery_a = bus_current_;
    for (int i = 0; i < kMotorCount; ++i) {
        sensors_.motor_rpm[static_cast<std::size_t>(i)] = radSToRpm(motors_[static_cast<std::size_t>(i)].omega());
    }
}

}  // namespace fpv
