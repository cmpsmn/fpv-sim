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

MotorEsc makeMotor(const DroneParams& p, int i) {
    MotorParams m = p.motor;
    const RotorVariation& v = p.rotor_variation[static_cast<std::size_t>(i)];
    m.kv_rpm_per_v *= v.kv_scale;
    m.resistance_ohm *= v.resistance_scale;
    return MotorEsc(m, p.esc, p.prop);
}

std::array<MotorEsc, kMotorCount> makeMotors(const DroneParams& p) {
    return {makeMotor(p, 0), makeMotor(p, 1), makeMotor(p, 2), makeMotor(p, 3)};
}

/// International standard atmosphere pressure at altitude `h` metres above sea level.
double pressureAtAltitude(double h) { return 101325.0 * std::pow(1.0 - 2.25577e-5 * h, 5.25588); }

/// Unit thrust axis of a rotor in the body (FRD, pointing up = -z), with its tilt.
Vec3 rotorAxis(const RotorVariation& v) {
    const Vec3 a{v.tilt_x, v.tilt_y, -1.0};
    return a / a.norm();
}

int delaySteps(double delay, double dt, int ring) {
    if (dt <= 0.0 || delay <= 0.0) {
        return 0;
    }
    return std::clamp(static_cast<int>(std::lround(delay / dt)), 0, ring - 1);
}

}  // namespace

double airDensity(double temperature_c, double elevation_m) {
    return pressureAtAltitude(elevation_m) / (287.05 * (temperature_c + 273.15));
}

void Drone::setAtmosphere(const Atmosphere& a) {
    env_.atmosphere = a;
    env_.air_density = airDensity(a.temperature_c, a.elevation_m);
    for (auto& m : motors_) {
        m.setAmbient(a.temperature_c);
    }
    p_.battery.ambient_c = a.temperature_c;
    p_.battery.start_temp_c = a.temperature_c;
    battery_.setAmbient(a.temperature_c, battery_.consumedMah() <= 0.0);
}

Drone::Drone(const DroneParams& params, double battery_soc)
    : p_(params), battery_(params.battery, battery_soc), motors_(makeMotors(params)), rng_(params.aero.noise_seed), imu_(params.sensors),
      mass_(params.totalMass()) {
    sensors_.battery_v = battery_.terminalVoltage(0.0);
    if (!p_.collision_parts.empty()) {
        collider_ = std::make_shared<DroneCollider>(p_.collision_parts);
    }
    for (int i = 0; i < kMotorCount; ++i) {
        imu_.setMotorVibrationScale(i, p_.rotor_variation[static_cast<std::size_t>(i)].vibration_scale);
    }
    puffs_.reserve(512);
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
    damage_ = {};
    for (int i = 0; i < kMotorCount; ++i) {
        imu_.setMotorVibrationScale(i, p_.rotor_variation[static_cast<std::size_t>(i)].vibration_scale);
    }
    surface_gain_ = {1.0, 1.0, 1.0, 1.0};
    proximity_ = {};
    for (auto* arr : {&surf_thrust_noise_, &surf_x_noise_, &surf_y_noise_, &wake_noise_}) {
        for (auto& n : *arr) {
            n = {};
        }
    }
    for (auto& rp : rotor_planes_) {
        rp.clear();
    }
    ray_timer_ = 1e9;
    puffs_.clear();
    emit_timer_ = 0.0;
    field_timer_ = 0.0;
    wake_field_ = {};
    room_energy_ = 0.0;
    gust_noise_ = {};
    gust_world_ = {};
    cmd_ring_ = {};
    rpm_ring_ = {};
    ring_pos_ = 0;
    gauss_.reset();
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
        // A hard hit near a rotor nicks its prop (ducts take most hits, but not all).
        if (!was_touching && cp.prop_damage && -v_n > cp.damage_speed) {
            const Vec3 rb = q.rotateInv(r_world);
            const double reach = 0.5 * p_.prop.diameter_m + 0.008;
            int best = -1;
            double best_d = reach;
            for (int i = 0; i < kMotorCount; ++i) {
                const Vec3& rp = p_.rotors[static_cast<std::size_t>(i)].position_body;
                const double d = std::hypot(rb.x - rp.x, rb.y - rp.y);
                if (d < best_d) {
                    best_d = d;
                    best = i;
                }
            }
            if (best >= 0) {
                const auto bi = static_cast<std::size_t>(best);
                damage_[bi] = std::min(cp.damage_max, damage_[bi] + cp.damage_per_speed * (-v_n - cp.damage_speed));
                imu_.setMotorVibrationScale(best, p_.rotor_variation[bi].vibration_scale * (1.0 + 8.0 * damage_[bi]));
            }
        }
    }
    if (!was_touching && approach_max > 1.0) {
        ++impacts_;
        last_impact_speed_ = approach_max;
    }
}

void Drone::castSurfaces() {
    // Rays from each rotor: along the wake (5 rays: the centre and four points 0.6 R out,
    // so a rotor half over a table edge gets half the cushion), against the intake (1) and
    // sideways in the rotor plane (4). The hits become planes for surfaceEffect().
    const CollisionWorld& world = *env_.world;
    const Quat& q = s_.attitude;
    const double radius = 0.5 * p_.prop.diameter_m;
    const double range = p_.aero.surface_range_radii * radius;
    const Vec3 bx = q.rotate({1.0, 0.0, 0.0});
    const Vec3 by = q.rotate({0.0, 1.0, 0.0});
    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        std::vector<AeroPlane>& out = rotor_planes_[idx];
        out.clear();
        const Vec3 axis = q.rotate(rotorAxis(p_.rotor_variation[idx]));  // thrust direction (up)
        const Vec3 origin = s_.position + q.rotate(p_.rotors[idx].position_body);
        // Along the wake.
        {
            const Vec3 dir = axis * -1.0;
            const std::array<Vec3, 5> offsets{Vec3{}, bx * (0.6 * radius), bx * (-0.6 * radius), by * (0.6 * radius),
                                              by * (-0.6 * radius)};
            const std::array<double, 5> share{0.4, 0.15, 0.15, 0.15, 0.15};
            double covered = 0.0;
            double dist_sum = 0.0;
            Vec3 normal_sum;
            for (std::size_t k = 0; k < offsets.size(); ++k) {
                double d = 0.0;
                Vec3 n;
                if (world.rayCast(origin + offsets[k], dir, range, d, n) && d > 0.0) {
                    covered += share[k];
                    dist_sum += share[k] * d;
                    normal_sum += n * share[k];
                }
            }
            if (covered > 0.0 && normal_sum.norm() > 1e-9) {
                const Vec3 n = normal_sum / normal_sum.norm();
                out.push_back({origin + dir * (dist_sum / covered), n, covered});
            }
        }
        // Against the intake and sideways.
        const std::array<Vec3, 5> dirs{axis, bx, bx * -1.0, by, by * -1.0};
        for (const Vec3& dir : dirs) {
            double d = 0.0;
            Vec3 n;
            if (world.rayCast(origin, dir, range, d, n) && d > 0.0) {
                out.push_back({origin + dir * d, n, 1.0});
            }
        }
    }
}

void Drone::updateWake(double dt_f) {
    const AeroParams& a = p_.aero;
    // Advance the puffs: each is a piece of a round jet, whose speed falls as x0 / (x0 + s)
    // with the distance s it has travelled, and whose radius grows about 0.2 s.
    std::size_t keep = 0;
    for (WakePuff& w : puffs_) {
        const double u = w.speed();
        w.s += u * dt_f;
        w.pos += (w.dir * u + env_.wind_world + gust_world_) * dt_f;
        w.age += dt_f;
        const bool alive = w.age < a.wake_life_s && w.speed() > 0.2 && w.pos.z < env_.floor_z;
        if (alive) {
            puffs_[keep++] = w;
        }
    }
    puffs_.resize(keep);
    // Sample the field at each rotor.
    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        const Vec3& p = rotor_world_[idx];
        Vec3 u;
        double sum_w = 0.0;
        for (const WakePuff& w : puffs_) {
            if (w.age < a.wake_min_age_s) {
                continue;
            }
            const double r = w.radius();
            const Vec3 d = p - w.pos;
            const double d2 = d.norm2();
            if (d2 > 4.0 * r * r) {
                continue;
            }
            const double wt = std::exp(-d2 / (r * r));
            u += w.dir * (w.speed() * wt);
            sum_w += wt;
        }
        wake_field_[idx] = u / std::max(1.0, sum_w);
    }
}

void Drone::updateAtmosphere(double induced_power, double dt) {
    const Atmosphere& at = env_.atmosphere;
    Vec3 sigma;
    std::array<double, 3> tau{};
    if (at.room_volume_m3 > 0.0) {
        // Room recirculation: kinetic energy of room-scale air motion, fed by the downwash.
        room_energy_ += dt * (at.room_energy_share * induced_power - room_energy_ / at.room_decay_s);
        const double u_mean = std::sqrt(2.0 * std::max(room_energy_, 0.0) / (env_.air_density * at.room_volume_m3));
        const double g = at.room_gust_share * u_mean;
        sigma = {g, g, 0.5 * g};
        tau = {at.room_gust_tau_s, at.room_gust_tau_s, at.room_gust_tau_s};
    } else if (at.turbulence_ms > 0.0) {
        // Frozen turbulence carried past at the airspeed (Dryden first-order form).
        const Vec3 rel = s_.velocity - env_.wind_world;
        const double v = std::max(rel.norm(), 2.0);
        sigma = {at.turbulence_ms, at.turbulence_ms, 0.6 * at.turbulence_ms};
        const double t_h = at.turbulence_length_m / v;
        tau = {t_h, t_h, 0.5 * t_h};
    } else {
        gust_world_ = {};
        return;
    }
    gust_world_ = {sigma.x * gust_noise_[0].step(tau[0], gauss(), dt), sigma.y * gust_noise_[1].step(tau[1], gauss(), dt),
                   sigma.z * gust_noise_[2].step(tau[2], gauss(), dt)};
}

void Drone::step(const std::array<double, kMotorCount>& motor_cmd_now, double dt) {
    const Quat& q = s_.attitude;
    const Vec3 w = s_.rates;
    const double rho = env_.air_density;
    const AeroParams& aero = p_.aero;

    // --- ESC delays: commands reach the motors, and eRPM the FC, a little late ---
    ring_pos_ = (ring_pos_ + 1) % kDelayRing;
    cmd_ring_[static_cast<std::size_t>(ring_pos_)] = motor_cmd_now;
    const int cmd_delay = delaySteps(p_.esc.command_delay_s, dt, kDelayRing);
    const auto& motor_cmd = cmd_ring_[static_cast<std::size_t>((ring_pos_ - cmd_delay + kDelayRing) % kDelayRing)];

    // --- Air around the quad: wind, room gusts or turbulence ---
    const Vec3 air_world = env_.wind_world + gust_world_;
    const Vec3 v_air_world = s_.velocity - air_world;
    const Vec3 v_air_body = q.rotateInv(v_air_world);

    // --- Electrical: battery voltage from last step's current draw ---
    const double v_bus = battery_.terminalVoltage(bus_current_);

    Vec3 force_body;   // aerodynamic + contact forces, body frame
    Vec3 torque_body;
    Vec3 rotor_momentum_body;  // sum of spinning rotor angular momenta
    double bus_current = p_.avionics_current_a;
    double total_thrust = 0.0;
    double induced_power = 0.0;
    double induced_sum = 0.0;

    const Vec3 up_world = q.rotate({0.0, 0.0, -1.0});  // nominal rotor thrust axis
    const double radius = 0.5 * p_.prop.diameter_m;
    const double disc_area = kPi * radius * radius;
    const double mdot_hover =
        rho * disc_area * inducedVelocity(p_.prop, aero.ducted, mass_ * kGravity / kMotorCount, rho);

    for (int i = 0; i < kMotorCount; ++i) {
        rotor_world_[static_cast<std::size_t>(i)] = s_.position + q.rotate(p_.rotors[static_cast<std::size_t>(i)].position_body);
    }

    // --- Surfaces: ray casts against the map, or the room's planes without one ---
    const bool use_rays = env_.world && !env_.world->empty() && aero.surface_ray_hz > 0.0;
    if (use_rays) {
        ray_timer_ += dt;
        if (ray_timer_ >= 1.0 / aero.surface_ray_hz) {
            ray_timer_ = 0.0;
            castSurfaces();
        }
    } else {
        planes_.clear();
        planes_.push_back({{0.0, 0.0, env_.floor_z}, {0.0, 0.0, -1.0}, 1.0});
        planes_.insert(planes_.end(), env_.surfaces.begin(), env_.surfaces.end());
    }

    // --- Wake puffs ---
    if (aero.wake_particles) {
        field_timer_ += dt;
        if (field_timer_ >= 1.0 / aero.wake_field_hz) {
            updateWake(field_timer_);
            field_timer_ = 0.0;
        }
    }

    const double surf_smooth = std::min(dt / std::max(aero.surface_smooth_tau_s, 1e-6), 1.0);

    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        const RotorLayout& r = p_.rotors[idx];
        const RotorVariation& var = p_.rotor_variation[idx];
        MotorEsc& m = motors_[idx];
        // Reversed (crash flip): the prop blows upward, with the airfoil running backwards.
        const bool reversed = m.omega() < 0.0;
        const double w_abs = std::fabs(m.omega());
        const double n = w_abs / (2.0 * kPi);
        const Vec3 axis_body = rotorAxis(var);  // thrust direction (up), with the motor's tilt
        const Vec3 axis_world = q.rotate(axis_body);

        // Air velocity at the rotor: body translation and rotation, relative to the local
        // air (wind, gusts and the wake puffs this rotor sits in).
        const Vec3 field_body = q.rotateInv(wake_field_[idx]);
        const Vec3 v_rotor = v_air_body - field_body + w.cross(r.position_body);
        // Axial inflow is air arriving from above along the rotor axis, i.e. the rotor
        // moving along its axis relative to the air.
        const double v_axial = v_rotor.dot(axis_body);
        const Vec3 v_inplane = v_rotor - axis_body * v_axial;
        const double v_edge = v_inplane.norm();

        const PropForces pf = propForces(p_.prop, w_abs, reversed ? -v_axial : v_axial, rho);
        const double health = 1.0 - damage_[idx];
        double thrust = pf.thrust_n * (reversed ? kReversedThrust : 1.0) * var.ct_scale * health;
        double load_torque = pf.torque_nm * (reversed ? kReversedTorque : 1.0) * var.cp_scale * (1.0 - 0.5 * damage_[idx]);

        // Edgewise flow: translational lift and torque relief.
        double v_induced = 0.0;
        if (aero.translational_lift) {
            const EdgewiseResult ew = edgewiseFlow(p_.prop, aero.ducted, w_abs, reversed ? -v_axial : v_axial, v_edge);
            const double share = aero.translational_lift_share;
            thrust *= 1.0 + share * (ew.thrust_ratio - 1.0);
            load_torque *= 1.0 + share * (ew.torque_ratio - 1.0);
            v_induced = ew.v_induced > 0.0 ? ew.v_induced : inducedVelocity(p_.prop, aero.ducted, thrust, rho);
        } else {
            v_induced = inducedVelocity(p_.prop, aero.ducted, thrust, rho);
        }

        // Ground, ceiling and wall effect, smoothed; plus the turbulence near surfaces.
        // (Reversed, the rotor blows the other way: no ground cushion or wake to fly into.)
        SurfaceResult sr;
        if (!reversed) {
            sr = surfaceEffect(aero, radius, rotor_world_[idx], axis_world, thrust,
                               use_rays ? rotor_planes_[idx] : planes_);
        }
        surface_gain_[idx] += (sr.thrust_gain - surface_gain_[idx]) * surf_smooth;
        proximity_[idx] += (sr.proximity - proximity_[idx]) * surf_smooth;
        thrust *= surface_gain_[idx];
        Vec3 turb_side;
        {
            const double nt = surf_thrust_noise_[idx].step(aero.surface_turb_tau_s, gauss(), dt);
            const double nx = surf_x_noise_[idx].step(aero.surface_turb_tau_s, gauss(), dt);
            const double ny = surf_y_noise_[idx].step(aero.surface_turb_tau_s, gauss(), dt);
            if (aero.surface_turbulence && proximity_[idx] > 1e-4) {
                const double prox = proximity_[idx];
                turb_side = Vec3{nx, ny, 0.0} * (aero.surface_turb_side * prox * thrust);
                thrust *= std::max(0.0, 1.0 + aero.surface_turb_thrust * prox * nt);
            }
        }

        // Vortex ring state and propwash: the rotor pushes air along -axis; moving along
        // that (lagged) wake at about the induced velocity re-ingests it.
        RotorWake& wake = wakes_[idx];
        const Vec3 v_rotor_air_world = q.rotate(v_rotor);
        const double vrs = wake.update(aero, axis_world * -1.0, v_induced, v_rotor_air_world, dt);
        const double xi = wake.noise(aero, rng_, dt);
        if (aero.vortex_ring && vrs > 0.0 && !reversed) {
            const double fluct = aero.vrs_thrust_noise * vrs * xi;
            thrust *= std::max(0.0, (1.0 - aero.vrs_thrust_loss * vrs) * (1.0 + fluct));
            load_torque *= std::max(0.0, 1.0 + 0.5 * fluct);
        }
        // Older wake puffs: turbulent air from where the quad was a moment ago.
        {
            const double nw = wake_noise_[idx].step(aero.vrs_noise_tau_s, gauss(), dt);
            const double strength = wake_field_[idx].norm();
            if (aero.wake_particles && strength > 0.05 && !reversed) {
                const double inten = std::min(1.0, strength / 3.0);
                thrust *= std::max(0.0, 1.0 + aero.wake_turbulence * inten * nw);
            }
        }
        rotor_thrust_[idx] = thrust;
        total_thrust += thrust;
        if (!reversed) {
            induced_power += thrust * v_induced;
            induced_sum += v_induced;
        }

        const Vec3 thrust_vec = axis_body * (reversed ? -thrust : thrust);
        force_body += thrust_vec + turb_side;
        torque_body += r.position_body.cross(thrust_vec + turb_side);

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
            double flow = mdot * v_edge;
            if (aero.lip_moment_speed_ms > 0.0) {
                flow = std::sqrt(mdot * mdot_hover) * v_edge /
                       (1.0 + std::hypot(v_edge, v_axial) / aero.lip_moment_speed_ms);
            }
            const double lift = aero.lip_moment_coeff * flow;
            Vec3 m_lip = (windward * radius).cross(axis_body * lift);
            m_lip.x *= aero.lip_moment_side_share;
            torque_body += m_lip;
        }

        // Wall pull.
        if (sr.force_world.norm2() > 0.0) {
            const Vec3 f = q.rotateInv(sr.force_world);
            force_body += f;
            torque_body += r.position_body.cross(f);
        }

        // Reaction of the motor's shaft torque on the frame (yaw), about the rotor axis.
        torque_body += axis_body * (static_cast<double>(r.spin) * m.shaftTorque());

        rotor_momentum_body += axis_body * (-static_cast<double>(r.spin) * m.totalInertia() * m.omega());

        // Advance the motor with the aero load of this step.
        m.step(motor_cmd[idx], v_bus, load_torque, dt);
        bus_current += m.busCurrent();
    }
    last_total_thrust_ = total_thrust;
    mean_induced_ = induced_sum / kMotorCount;

    // Drop a wake puff: the quad's combined downwash (about two rotor radii across).
    if (aero.wake_particles) {
        emit_timer_ += dt;
        if (emit_timer_ >= aero.wake_emit_interval_s) {
            emit_timer_ = 0.0;
            if (mean_induced_ > 0.5 && puffs_.size() < 2000) {
                WakePuff pf;
                pf.dir = up_world * -1.0;
                pf.u0 = mean_induced_;
                pf.r0 = 2.0 * radius;
                pf.x0 = 6.0 * (2.0 * pf.r0);
                pf.pos = s_.position + pf.dir * radius;
                puffs_.push_back(pf);
            }
        }
    }

    updateAtmosphere(induced_power, dt);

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
    sensors_.pressure_pa = pressureAtAltitude(env_.atmosphere.elevation_m - s_.position.z);
    sensors_.battery_v = imu_.batteryVoltage(battery_.terminalVoltage(bus_current_), dt);
    sensors_.battery_a = imu_.batteryCurrent(bus_current_, dt);
    auto& rpm_now = rpm_ring_[static_cast<std::size_t>(ring_pos_)];
    for (int i = 0; i < kMotorCount; ++i) {
        rpm_now[static_cast<std::size_t>(i)] = radSToRpm(omegas[static_cast<std::size_t>(i)]);
    }
    const int rpm_delay = delaySteps(p_.esc.telemetry_delay_s, dt, kDelayRing);
    sensors_.motor_rpm = rpm_ring_[static_cast<std::size_t>((ring_pos_ - rpm_delay + kDelayRing) % kDelayRing)];
}

}  // namespace fpv
