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
#include <memory>
#include <string>
#include <vector>

#include "fpv/analysis.hpp"
#include "fpv/collision.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"
#include "fpv/sitl/session.hpp"

using namespace fpv;
namespace fs = std::filesystem;

namespace {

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

    const DroneSpec spec = pavo20ProII4SSpec();
    const DroneParams params = buildDrone(spec);
    const ThrottleMap throttle = throttleMapFromCli(spec.betaflight_cli);
    const DerivedStats stats = deriveStats(params, throttle);
#ifdef _WIN32
    // The Windows C runtime has no line buffering (and rejects a zero size for it).
    std::setvbuf(stdout, nullptr, _IONBF, 0);
#else
    std::setvbuf(stdout, nullptr, _IOLBF, 0);
#endif
    std::printf("Drone: %s, %.1f g, T/W %.2f, model hover duty %.3f\n", params.name.c_str(),
                stats.all_up_mass_kg * 1000.0, stats.thrust_to_weight, stats.hover_throttle);

    sitl::LockstepSession session(params, sitl_bin, workdir);
    if (!session.linkOk()) {
        std::fprintf(stderr, "cannot bind UDP ports 9001/9002 (another sim running?)\n");
        return 1;
    }
    // Fly over a map floor (a 20 m slab, top at z = 0), so takeoff goes through the
    // collision queries just like in the game.
    {
        CollisionBox floor;
        floor.center = {0.0, 0.0, 0.5};
        floor.half = {10.0, 10.0, 0.5};
        session.drone().environment().world = std::make_shared<const CollisionWorld>(std::vector<CollisionBox>{floor});
    }
    std::string error;

    // ---- Pass 1: configure Betaflight through the CLI, then "save" (SITL exits) ----
    std::vector<std::string> setup = sitl::defaultSetupCommands(false);
    setup.insert(setup.end(), spec.betaflight_cli.begin(), spec.betaflight_cli.end());
    // The test pilot's own modes, replacing the drone's: ARM on AUX1, ANGLE on AUX2, other
    // mode slots cleared.
    setup.emplace_back("aux 0 0 0 1700 2100 0 0");
    setup.emplace_back("aux 1 1 1 1700 2100 0 0");
    for (int slot = 2; slot < 20; ++slot) {
        setup.push_back("aux " + std::to_string(slot) + " 0 0 900 900 0 0");
    }
    if (!session.ensureConfigured(setup, error)) {
        std::fprintf(stderr, "%s\n", error.c_str());
        return 1;
    }
    std::printf("Configured SITL in %.2f s sim time\n", session.time());
    if (std::getenv("FPV_DEBUG_CLI")) {
        std::printf("%s\n", session.cliTranscript().c_str());
    }

    // ---- Pass 2: arm and hover ----
    if (!session.start(error)) {
        std::fprintf(stderr, "%s\n", error.c_str());
        return 1;
    }
    // FPV_SOC=0.1: start on a nearly flat pack (to see sag and the OSD battery warning).
    if (const char* soc = std::getenv("FPV_SOC")) {
        session.drone().reset(session.drone().state(), std::atof(soc));
    }
    const Drone& drone = session.drone();
    const sitl::MotorOutputs& motors = session.motors();
    sitl::RcChannels stick = sitl::neutralRc();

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
    const long total = static_cast<long>((arm_at + sim_seconds) / sitl::LockstepSession::kDt);
    for (long i = 0; i < total; ++i) {
        // Pilot: angle mode on, arm after the grace time, altitude hold on the throttle.
        stick[5] = 2000;  // AUX2: angle
        const double t_now = session.time();
        if (t_now >= arm_at && t_now < arm_at + 0.5) {
            stick[4] = 2000;  // AUX1: arm, throttle still low (Betaflight refuses otherwise)
            stick[2] = 1000;
        } else if (t_now >= arm_at) {
            stick[4] = 2000;
            const double alt = -drone.state().position.z;
            const double climb = -drone.state().velocity.z;
            const double err = target_alt - alt;
            integ = clamp(integ + err * sitl::LockstepSession::kDt * 0.15, -0.2, 0.2);
            // Work in motor duty and invert the drone's throttle curve, so the loop gain
            // does not depend on its expo or limit.
            const double duty = stats.hover_throttle + 0.5 * (integ + 0.25 * err - 0.15 * climb);
            const double thr = throttle.stickFor(duty);
            stick[2] = us(1000.0 + 1000.0 * thr);
        } else {
            stick[2] = 1000;
            stick[4] = 1000;
        }

        session.step(stick);
        const double t = session.time();
        if (!session.running()) {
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
        if (session.steps() % static_cast<long>(30.0 / sitl::LockstepSession::kDt) == 0) {
            const RigidState& s = drone.state();
            std::printf("t=%6.1f s  alt=%.3f m  pos=(%.2f, %.2f)  tilt=%.1f deg  motors=%.3f %.3f %.3f %.3f  "
                        "vbat=%.2f V  I=%.1f A  slips=%ld\n",
                        t, -s.position.z, s.position.x, s.position.y, tiltDeg(s.attitude), motors.cmd[0],
                        motors.cmd[1], motors.cmd[2], motors.cmd[3], drone.sensors().battery_v,
                        drone.sensors().battery_a, session.slips());
            std::fflush(stdout);
        }
    }
    const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - wall0).count();

    // Ask the firmware what it sees while still hovering: motor RPM through bidirectional
    // DShot telemetry (what the RPM filter runs on) and the battery through its meters.
    sitl::MspClient msp;
    sitl::MspAnalog fw_battery;
    sitl::MspMotorTelemetry fw_motors;
    bool fw_ok = msp.connect(sitl::kPortUart1);
    if (fw_ok) {
        msp.request(sitl::MspClient::kAnalog);
        msp.request(sitl::MspClient::kMotorTelemetry);
        for (long n = 0; n < static_cast<long>(0.5 / sitl::LockstepSession::kDt); ++n) {
            session.step(stick);
            msp.poll();
            if (msp.reply(sitl::MspClient::kAnalog) && msp.reply(sitl::MspClient::kMotorTelemetry)) {
                break;
            }
        }
        fw_ok = msp.reply(sitl::MspClient::kAnalog) && msp.reply(sitl::MspClient::kMotorTelemetry) &&
                sitl::parseMspAnalog(*msp.reply(sitl::MspClient::kAnalog), fw_battery) &&
                sitl::parseMspMotorTelemetry(*msp.reply(sitl::MspClient::kMotorTelemetry), fw_motors);
    }
    double rpm_err = 1.0;
    if (fw_ok && fw_motors.count >= kMotorCount) {
        rpm_err = 0.0;
        for (int m = 0; m < kMotorCount; ++m) {
            const double model = drone.sensors().motor_rpm[static_cast<std::size_t>(m)];
            rpm_err = std::max(rpm_err, std::fabs(fw_motors.rpm[static_cast<std::size_t>(m)] - model) / std::max(model, 1.0));
        }
    }
    // Betaflight's OSD as it would show in the goggles.
    const long osd_draws = session.osd().draws();
    const std::vector<std::string> osd_text = session.osd().text();
    session.stop();
    const double t = session.time();
    const long steps = session.steps();
    const long slips = session.slips();

    const double hover_duty = duty_n ? duty_sum / static_cast<double>(duty_n) : 0.0;
    std::printf("\n--- M0.3 result ---\n");
    std::printf("sim time %.1f s, wall time %.1f s (%.2fx real time), %ld steps\n", t, wall, t / wall, steps);
    std::printf("lockstep slips: %ld\n", slips);
    std::printf("armed: %s (disarmed raw output %.0f)\n", armed_seen ? "yes" : "no", static_cast<double>(disarmed_raw));
    std::printf("after settling: max altitude error %.3f m, max tilt %.2f deg\n", max_alt_err, max_tilt);
    std::printf("mean motor duty in hover %.3f (model analysis %.3f), lowest battery %.2f V, used %.0f mAh\n",
                hover_duty, stats.hover_throttle, min_v, drone.battery().consumedMah());

    if (fw_ok) {
        std::printf("firmware sees: motor RPM %.0f %.0f %.0f %.0f (model %.0f, worst error %.1f %%), "
                    "battery %.2f V %.2f A %.0f mAh\n",
                    fw_motors.rpm[0], fw_motors.rpm[1], fw_motors.rpm[2], fw_motors.rpm[3],
                    drone.sensors().motor_rpm[0], rpm_err * 100.0, fw_battery.voltage, fw_battery.current,
                    fw_battery.mah);
    } else {
        std::printf("firmware telemetry: no MSP reply\n");
    }
    bool osd_ok = false;
    std::printf("OSD (%ld draws):\n", osd_draws);
    for (const std::string& row : osd_text) {
        if (row.find_first_not_of(' ') != std::string::npos) {
            osd_ok = osd_draws > 0;
            std::printf("  |%s|\n", row.c_str());
        }
    }
    const bool rpm_ok = fw_ok && rpm_err < 0.03;
    const bool battery_ok = fw_ok && std::fabs(fw_battery.voltage - drone.sensors().battery_v) < 0.3 &&
                            std::fabs(fw_battery.current - drone.sensors().battery_a) < 1.0;
    const bool pass = slips == 0 && armed_seen && max_alt_err < 0.25 && max_tilt < 10.0 && rpm_ok && battery_ok && osd_ok;
    std::printf("%s\n", pass ? "PASS" : "FAIL");
    return pass ? 0 : 1;
}
