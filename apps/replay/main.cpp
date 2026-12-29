// fpv-replay: flies a blackbox log again in the sim, through Betaflight.
//
//   fpv-replay <betaflight_SITL> <drone.json> <log.csv> <out.csv> [options]
//
// The logged sticks go into SITL in lockstep with the drone model, starting at take-off
// with the charge the log's first voltage implies. The output has the log's columns, one
// row per millisecond, so the same comparison runs on both (tools/fpvfit/compare.py).
//
// Small rate errors add up, so after a minute an open-loop flight would point somewhere
// else than the real one. The sim's attitude is therefore pulled slowly (time constant
// --leash seconds, default 0.5; 0 = off) towards the logged one. Rates, motors and
// velocity are never touched.
//
// Options: --cli "command"  extra Betaflight CLI line, e.g. "rateprofile 1" (repeatable)
//          --temp-c C, --elevation-m M, --pack-temp-c C, --turbulence V (rms m/s), --wind-n V, --wind-e V
//          --from S, --to S  part of the log (starts at take-off by default)
//          --leash S, --workdir DIR

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "fpv/drone_spec.hpp"
#include "fpv/replay.hpp"
#include "fpv/sitl/session.hpp"

using namespace fpv;

namespace {

uint16_t us(double v) { return static_cast<uint16_t>(std::lround(clamp(v, 1000.0, 2000.0))); }

/// Turns `q` towards `target` by the share `k` of the angle between them.
Quat towards(const Quat& q, const Quat& target, double k) {
    Quat e = q.conj() * target;
    if (e.w < 0.0) {
        e = {-e.w, -e.x, -e.y, -e.z};
    }
    const Vec3 v{e.x, e.y, e.z};
    const double s = v.norm();
    if (s < 1e-9) {
        return q;
    }
    return (q * Quat::fromAxisAngle(v / s, k * 2.0 * std::atan2(s, e.w))).normalized();
}

}  // namespace

int main(int argc, char** argv) {
    std::vector<std::string> paths;
    std::vector<std::string> cli;
    std::string workdir = "/tmp/fpv-replay";
    Atmosphere air;
    Vec3 wind;
    double leash = 0.5;
    double pack_temp = -1000.0;
    double from = -1.0;
    double to = 1e9;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        const bool more = i + 1 < argc;
        if (a == "--cli" && more) cli.emplace_back(argv[++i]);
        else if (a == "--temp-c" && more) air.temperature_c = std::atof(argv[++i]);
        else if (a == "--elevation-m" && more) air.elevation_m = std::atof(argv[++i]);
        else if (a == "--pack-temp-c" && more) pack_temp = std::atof(argv[++i]);
        else if (a == "--turbulence" && more) air.turbulence_ms = std::atof(argv[++i]);
        else if (a == "--wind-n" && more) wind.x = std::atof(argv[++i]);
        else if (a == "--wind-e" && more) wind.y = std::atof(argv[++i]);
        else if (a == "--leash" && more) leash = std::atof(argv[++i]);
        else if (a == "--from" && more) from = std::atof(argv[++i]);
        else if (a == "--to" && more) to = std::atof(argv[++i]);
        else if (a == "--workdir" && more) workdir = argv[++i];
        else paths.push_back(a);
    }
    if (paths.size() != 4) {
        std::fprintf(stderr, "usage: %s <betaflight_SITL> <drone.json> <log.csv> <out.csv> [options]\n", argv[0]);
        return 2;
    }
    std::ifstream f(paths[1]);
    std::stringstream ss;
    ss << f.rdbuf();
    std::string error;
    auto spec = parseDroneSpec(ss.str(), error);
    if (!spec) {
        std::fprintf(stderr, "invalid drone file: %s\n", error.c_str());
        return 1;
    }
    {
        std::ifstream bf(std::filesystem::path(paths[1]).parent_path() / "betaflight.txt");
        std::stringstream text;
        text << bf.rdbuf();
        spec->betaflight_cli = sitlCliLines(text.str());
    }
    FlightLog log;
    if (!loadLogCsv(paths[2], log, error) || !log.has_attitude) {
        std::fprintf(stderr, "%s\n", error.empty() ? "the log has no sticks or attitude: decode it again" : error.c_str());
        return 1;
    }
    const auto& in = log.samples;
    std::size_t k = 0;
    while (k + 1 < in.size() && (from >= 0.0 ? in[k].t < from : !isFlying(in[k]))) {
        ++k;
    }
    if (k + 1 >= in.size()) {
        std::fprintf(stderr, "the log never takes off\n");
        return 1;
    }

    std::filesystem::remove_all(workdir);
    const DroneParams params = buildDrone(*spec);
    sitl::LockstepSession session(params, std::filesystem::absolute(paths[0]).string(), workdir);
    if (!session.linkOk()) {
        std::fprintf(stderr, "cannot bind UDP ports 9001/9002 (another sim running?)\n");
        return 1;
    }
    std::vector<std::string> setup = sitl::defaultSetupCommands(false);
    setup.insert(setup.end(), spec->betaflight_cli.begin(), spec->betaflight_cli.end());
    setup.insert(setup.end(), cli.begin(), cli.end());
    setup.emplace_back("aux 0 0 0 1700 2100 0 0");  // ARM on AUX1, no other modes: acro
    for (int slot = 1; slot < 20; ++slot) {
        setup.push_back("aux " + std::to_string(slot) + " 0 0 900 900 0 0");
    }
    if (!session.ensureConfigured(setup, error) || !session.start(error)) {
        std::fprintf(stderr, "%s\n", error.c_str());
        return 1;
    }
    Drone& drone = session.drone();
    air.turbulence_length_m = 20.0;
    drone.environment().floor_z = 1e6;  // open sky: no ground to hit
    drone.environment().wind_world = wind;
    drone.setAtmosphere(air);
    if (pack_temp > -300.0) {
        drone.setPackTemperature(pack_temp);
    }

    RigidState start;
    start.position = {0.0, 0.0, -100.0};
    start.attitude = in[k].attitude;
    BatteryParams bp = drone.params().battery;
    const double soc = initialSoc(bp, in.front());
    double used = 0.0;
    for (std::size_t j = 0; j < k; ++j) {
        used += in[j].current * clamp(in[j + 1].t - in[j].t, 0.0, 0.05) / 3.6;
    }
    drone.reset(start, soc - used / bp.capacity_mah);

    std::ofstream out(paths[3]);
    out << "t_s,armed,throttle_us,setpoint_r,setpoint_p,setpoint_y,gyro_r,gyro_p,gyro_y,acc_x,acc_y,acc_z,"
           "duty0,duty1,duty2,duty3,rpm0,rpm1,rpm2,rpm3,vbat_v,current_a,vel_x,vel_y,vel_z,alt_m,prop_wash,err_deg\n";
    sitl::RcChannels rc = sitl::neutralRc();
    constexpr double kDt = sitl::LockstepSession::kDt;
    auto hold = [&](double seconds) {
        for (int i = 0; i < static_cast<int>(seconds / kDt); ++i) {
            drone.mutableState() = start;
            session.step(rc);
        }
    };
    hold(4.0);      // boot and gyro calibration
    rc[4] = 2000;   // arm
    hold(0.5);
    const double t0 = in[k].t;
    long bad = session.slips();
    long n = 0;
    char row[600];
    for (; k + 1 < in.size() && in[k].t < to; ++n) {
        const double t = t0 + static_cast<double>(n) * kDt;
        while (k + 1 < in.size() && in[k + 1].t <= t) {
            ++k;
        }
        const LogSample& s = in[k];
        rc[0] = us(1500.0 + s.rc.x);
        rc[1] = us(1500.0 + s.rc.y);
        rc[3] = us(1500.0 - s.rc.z);  // Betaflight logs yaw left as positive
        // rcCommand 1000..2000 covers the stick above min_check (1050).
        rc[2] = us(s.throttle_us <= 1000.0 ? 1000.0 : 1050.0 + 0.95 * (s.throttle_us - 1000.0));
        if (!session.step(rc) && !session.running()) {
            std::fprintf(stderr, "SITL stopped at %.2f s\n", t);
            return 1;
        }
        RigidState& st = drone.mutableState();
        const Quat e = st.attitude.conj() * s.attitude;
        if (leash > 0.0) {
            st.attitude = towards(st.attitude, s.attitude, kDt / leash);
        }
        if (n % 8 == 0) {
            const SensorReadings& r = drone.sensors();
            const Vec3 g = r.gyro * (180.0 / kPi);
            const Vec3 a = r.accel / kGravity;
            const auto& c = session.motors().cmd;
            const Vec3 vb = st.attitude.rotateInv(st.velocity);
            std::snprintf(row, sizeof(row),
                          "%.4f,1,%.0f,0,0,0,%.1f,%.1f,%.1f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.0f,%.0f,%.0f,%.0f,%.3f,%.2f,"
                          "%.2f,%.2f,%.2f,%.2f,%.2f,%.2f\n",
                          t, s.throttle_us, g.x, -g.y, -g.z, a.x, -a.y, -a.z, c[0], c[1], c[2], c[3], r.motor_rpm[0],
                          r.motor_rpm[1], r.motor_rpm[2], r.motor_rpm[3], r.battery_v, r.battery_a, vb.x, vb.y, vb.z,
                          -st.position.z, drone.vortexRing(0),
                          2.0 * std::acos(clamp(std::fabs(e.w), 0.0, 1.0)) * 180.0 / kPi);
            out << row;
        }
    }
    std::printf("%s: %.1f s replayed, start charge %.0f %%, used %.0f mAh, %ld slips\n", log.name.c_str(),
                static_cast<double>(n) * kDt, soc * 100.0, drone.battery().consumedMah(), session.slips() - bad);
    return 0;
}
