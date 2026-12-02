// fpv-headless: Phase 0 lockstep test (milestone M0.3).
//
// Launches Betaflight SITL, configures it through the CLI (arm on AUX1, angle mode on
// AUX2), then flies the Pavo20 model with a simple altitude-holding "pilot" that only
// moves the throttle stick. It hovers at 1 m for the requested sim time and reports
// lockstep slips, altitude and attitude error, hover throttle and speed versus real time.
//
// usage: fpv-headless <path-to-betaflight_SITL> [sim_seconds=300] [workdir=/tmp/fpv-headless]

#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <string>

#include "fpv/analysis.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"
#include "fpv/sitl/link.hpp"

using namespace fpv;
namespace fs = std::filesystem;

namespace {

constexpr double kDt = 1.0 / 8000.0;  // physics and Betaflight gyro/PID rate
constexpr int kRcDivider = 16;        // RC packets at 500 Hz

struct Stick {
    std::array<uint16_t, 16> ch{};
    Stick() {
        ch.fill(1000);
        ch[0] = ch[1] = ch[3] = 1500;  // AETR: roll, pitch centred, yaw centred
    }
};

uint16_t us(double v) { return static_cast<uint16_t>(std::lround(clamp(v, 1000.0, 2000.0))); }

double tiltDeg(const Quat& q) {
    const Vec3 down = q.rotate({0.0, 0.0, 1.0});
    return std::acos(clamp(down.z, -1.0, 1.0)) * 180.0 / kPi;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s <betaflight_SITL> [sim_seconds] [workdir]\n", argv[0]);
        return 2;
    }
    const std::string sitl_bin = fs::absolute(argv[1]).string();
    const double sim_seconds = argc > 2 ? std::atof(argv[2]) : 300.0;
    const fs::path workdir = argc > 3 ? fs::path(argv[3]) : fs::path("/tmp/fpv-headless");
    fs::remove_all(workdir);
    fs::create_directories(workdir);
    const std::string log = (workdir / "sitl.log").string();

    sitl::SitlLink link;
    if (!link.ok()) {
        std::fprintf(stderr, "cannot bind UDP ports 9001/9002 (another sim running?)\n");
        return 1;
    }

    const DroneParams params = pavo20ProII4S();
    const DerivedStats stats = deriveStats(params);
    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    std::printf("Drone: %s, %.1f g, T/W %.2f, model hover duty %.3f\n", params.name.c_str(),
                stats.all_up_mass_kg * 1000.0, stats.thrust_to_weight, stats.hover_throttle);

    Drone drone(params, 1.0);
    RigidState rest;
    rest.position = {0.0, 0.0, -0.015};
    drone.reset(rest, 1.0);

    double t = 0.0;
    long steps = 0;
    long slips = 0;
    sitl::MotorOutputs motors;
    Stick stick;

    // Until SITL's main loop runs it ignores FDM packets. Keep offering the first packet
    // without advancing time until it answers, so boot does not count as slips.
    auto waitForSitl = [&](sitl::SitlProcess& p) {
        for (int i = 0; i < 2000 && p.running(); ++i) {  // up to about 10 s
            link.sendRc(t + kDt, stick.ch);
            if (link.exchange(sitl::makeFdmPacket(drone, t + kDt), motors, 5)) {
                t += kDt;
                drone.step(motors.cmd, kDt);
                ++steps;
                return true;
            }
        }
        return false;
    };

    auto stepOnce = [&](int timeout_ms) {
        t += kDt;
        if (steps % kRcDivider == 0) {
            link.sendRc(t, stick.ch);
        }
        if (!link.exchange(sitl::makeFdmPacket(drone, t), motors, timeout_ms)) {
            ++slips;
        }
        drone.step(motors.cmd, kDt);
        ++steps;
    };

    // ---- Pass 1: configure Betaflight through the CLI, then "save" (SITL exits) ----
    {
        sitl::SitlProcess proc;
        if (!proc.start(sitl_bin, workdir.string(), log)) {
            std::fprintf(stderr, "failed to start SITL\n");
            return 1;
        }
        if (!waitForSitl(proc)) {
            std::fprintf(stderr, "SITL did not answer\n");
            return 1;
        }
        sitl::CliSession cli;
        cli.begin(sitl::kPortUart1, {
                                        "aux 0 0 0 1700 2100 0 0",  // ARM on AUX1
                                        "aux 1 1 1 1700 2100 0 0",  // ANGLE on AUX2
                                        "save",
                                    });
        const long limit = static_cast<long>(30.0 / kDt);
        long n = 0;
        // While it saves, the firmware stops answering; a short timeout keeps this quick.
        while (!cli.done() && proc.running() && n++ < limit) {
            stepOnce(2);
            cli.poll();
        }
        if (!cli.done()) {
            std::fprintf(stderr, "CLI configuration did not finish\n%s\n", cli.transcript().c_str());
            return 1;
        }
        proc.waitExit(2000);
        if (std::getenv("FPV_DEBUG_CLI")) std::printf("%s\n", cli.transcript().c_str());
        std::printf("Configured SITL in %.2f s sim time\n", t);
    }

    // ---- Pass 2: arm and hover ----
    drone.reset(rest, 1.0);
    t = 0.0;
    steps = 0;
    slips = 0;
    sitl::SitlProcess proc;
    proc.start(sitl_bin, workdir.string(), log);
    if (!waitForSitl(proc)) {
        std::fprintf(stderr, "SITL did not answer after reboot\n");
        return 1;
    }

    const double arm_at = 6.0;       // after Betaflight's boot grace time
    const double target_alt = 1.0;   // m
    const double settle_at = arm_at + 10.0;
    double integ = 0.0;
    double max_alt_err = 0.0;
    double max_tilt = 0.0;
    double duty_sum = 0.0;
    long duty_n = 0;
    double min_v = 1e9;
    bool armed_seen = false;
    float disarmed_raw = 0.0f;

    const auto wall0 = std::chrono::steady_clock::now();
    const long total = static_cast<long>((arm_at + sim_seconds) / kDt);
    for (long i = 0; i < total; ++i) {
        // Pilot: angle mode on, arm after the grace time, altitude hold on the throttle.
        stick.ch[5] = 2000;  // AUX2: angle
        if (t >= arm_at && t < arm_at + 0.5) {
            stick.ch[4] = 2000;  // AUX1: arm, throttle still low (Betaflight refuses otherwise)
            stick.ch[2] = 1000;
        } else if (t >= arm_at) {
            stick.ch[4] = 2000;
            const double alt = -drone.state().position.z;
            const double climb = -drone.state().velocity.z;
            const double err = target_alt - alt;
            integ = clamp(integ + err * kDt * 0.15, -0.3, 0.3);
            const double thr = 0.35 + integ + 0.25 * err - 0.15 * climb;
            stick.ch[2] = us(1000.0 + 1000.0 * thr);
        } else {
            stick.ch[2] = 1000;
            stick.ch[4] = 1000;
        }

        stepOnce(50);
        if (!proc.running()) {
            std::fprintf(stderr, "SITL exited unexpectedly at t=%.3f\n", t);
            return 1;
        }

        if (t < arm_at) {
            disarmed_raw = motors.raw[0];
        } else if (motors.raw[0] > disarmed_raw + 1.0f) {
            armed_seen = true;
        }
        if (t >= settle_at) {
            const double alt = -drone.state().position.z;
            max_alt_err = std::max(max_alt_err, std::fabs(alt - target_alt));
            max_tilt = std::max(max_tilt, tiltDeg(drone.state().attitude));
            for (double c : motors.cmd) {
                duty_sum += c;
            }
            duty_n += kMotorCount;
            min_v = std::min(min_v, drone.sensors().battery_v);
        }
        if (steps % static_cast<long>(30.0 / kDt) == 0) {
            const RigidState& s = drone.state();
            std::printf("t=%6.1f s  alt=%.3f m  pos=(%.2f, %.2f)  tilt=%.1f deg  motors=%.3f %.3f %.3f %.3f  "
                        "vbat=%.2f V  I=%.1f A  slips=%ld\n",
                        t, -s.position.z, s.position.x, s.position.y, tiltDeg(s.attitude), motors.cmd[0],
                        motors.cmd[1], motors.cmd[2], motors.cmd[3], drone.sensors().battery_v,
                        drone.sensors().battery_a, slips);
            std::fflush(stdout);
        }
    }
    const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - wall0).count();
    proc.stop();

    const double hover_duty = duty_n ? duty_sum / static_cast<double>(duty_n) : 0.0;
    std::printf("\n--- M0.3 result ---\n");
    std::printf("sim time %.1f s, wall time %.1f s (%.2fx real time), %ld steps\n", t, wall, t / wall, steps);
    std::printf("lockstep slips: %ld\n", slips);
    std::printf("armed: %s (disarmed raw output %.0f)\n", armed_seen ? "yes" : "no", static_cast<double>(disarmed_raw));
    std::printf("after settling: max altitude error %.3f m, max tilt %.2f deg\n", max_alt_err, max_tilt);
    std::printf("mean motor duty in hover %.3f (model analysis %.3f), lowest battery %.2f V, used %.0f mAh\n",
                hover_duty, stats.hover_throttle, min_v, drone.battery().consumedMah());

    const bool pass = slips == 0 && armed_seen && max_alt_err < 0.25 && max_tilt < 10.0;
    std::printf("%s\n", pass ? "PASS" : "FAIL");
    return pass ? 0 : 1;
}
