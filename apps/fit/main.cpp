// fpv-fit: fits a drone's "advanced" values to Betaflight blackbox logs (M1.6).
//
//   python3 tools/fpvfit/bbl_decode.py LOG.BBL --csv logs/
//   fpv-fit drones/<drone>/drone.json logs/log02.csv logs/log04.csv ...
//
// Replays the logs through the drone's model (fpv/replay.hpp), prints how well it
// matches before and after, and the fitted values to paste into drone.json "advanced".
// Options: --current-scale K  multiplies the logged current (a miscalibrated sensor).
//          --temp-c C, --elevation-m M  the air the logs were flown in (default 21 C, 0 m,
//          the same as the game's default, so a fit carries over to the game unchanged).
//          --pack-temp-c C  the battery's temperature at take-off, if not the air's.

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "fpv/drone_spec.hpp"
#include "fpv/replay.hpp"

using namespace fpv;

namespace {

void report(const char* label, const DroneParams& p, const std::vector<FlightLog>& full,
            const std::vector<FlightLog>& fast, double current_scale) {
    const ThrustCheck t = checkThrust(p, full);
    const PowertrainCheck pt = checkPowertrain(p, fast, current_scale);
    const BatteryCheck b = checkBattery(p, full, current_scale);
    std::printf("%s\n", label);
    std::printf("  thrust     model / measured %.3f              (%ld frames)\n", t.model_over_measured, t.samples);
    std::printf("  rpm        bias %+5.1f %%, rms %4.1f %%           (%ld frames)\n", pt.rpm_bias * 100.0,
                pt.rpm_rms * 100.0, pt.samples);
    std::printf("  current    bias %+5.1f %%, rms %4.1f %%\n", pt.current_bias * 100.0, pt.current_rms * 100.0);
    std::printf("  voltage    bias %+5.2f V, rms %4.2f V\n", b.v_bias, b.v_rms);
}

}  // namespace

int main(int argc, char** argv) {
    std::vector<std::string> paths;
    double current_scale = 1.0;
    double temp_c = 21.0;
    double elevation_m = 0.0;
    double pack_temp_c = -1000.0;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--current-scale" && i + 1 < argc) {
            current_scale = std::atof(argv[++i]);
        } else if (a == "--temp-c" && i + 1 < argc) {
            temp_c = std::atof(argv[++i]);
        } else if (a == "--elevation-m" && i + 1 < argc) {
            elevation_m = std::atof(argv[++i]);
        } else if (a == "--pack-temp-c" && i + 1 < argc) {
            pack_temp_c = std::atof(argv[++i]);
        } else {
            paths.push_back(a);
        }
    }
    if (paths.size() < 2) {
        std::fprintf(stderr, "usage: %s <drone.json> <log.csv>... [--current-scale K] [--temp-c C] [--elevation-m M] "
                     "[--pack-temp-c C]\n",
                     argv[0]);
        return 2;
    }
    setReplayAtmosphere(temp_c, elevation_m, pack_temp_c > -300.0 ? pack_temp_c : temp_c);
    std::printf("air: %.1f C, %.0f m (density %.3f kg/m^3)\n", temp_c, elevation_m, airDensity(temp_c, elevation_m));
    std::ifstream f(paths[0]);
    if (!f) {
        std::fprintf(stderr, "cannot open %s\n", paths[0].c_str());
        return 1;
    }
    std::stringstream ss;
    ss << f.rdbuf();
    std::string error;
    const auto spec = parseDroneSpec(ss.str(), error);
    if (!spec) {
        std::fprintf(stderr, "invalid drone file: %s\n", error.c_str());
        return 1;
    }
    std::vector<FlightLog> logs;
    for (std::size_t i = 1; i < paths.size(); ++i) {
        FlightLog log;
        if (!loadLogCsv(paths[i], log, error)) {
            std::fprintf(stderr, "%s\n", error.c_str());
            return 1;
        }
        long flying = 0;
        for (const LogSample& s : log.samples) {
            flying += isFlying(s) ? 1 : 0;
        }
        if (flying < 1000) {
            std::printf("skipping %s (%ld flying frames)\n", log.name.c_str(), flying);
            continue;
        }
        logs.push_back(std::move(log));
    }
    if (logs.empty()) {
        std::fprintf(stderr, "no log with enough flying frames\n");
        return 1;
    }
    std::vector<FlightLog> fast;  // 100 Hz for the powertrain replay
    for (const FlightLog& l : logs) {
        fast.push_back(decimate(l, 10));
    }

    const DroneParams start = buildDrone(*spec);
    DroneParams p = start;
    std::printf("%s, %zu logs, %.1f g, current scale %.2f\n\n", p.name.c_str(), logs.size(), p.totalMass() * 1000.0,
                current_scale);
    report("Before", p, logs, fast, current_scale);

    // 1. Thrust: the props must carry what the accelerometer says, at the logged rpm.
    const ThrustCheck t = checkThrust(p, logs);
    p.prop.ct_scale /= t.model_over_measured;

    // 2. Powertrain: ESC dead time, prop power and motor no-load current against rpm and
    //    current, with a weak pull towards the starting values.
    auto powertrainCost = [&](const std::vector<double>& x) {
        DroneParams q = p;
        q.esc.dead_duty = x[0];
        q.prop.cp_scale = x[1];
        q.motor.no_load_current_a = x[2];
        if (x[0] < 0.0 || x[0] > 0.2 || x[1] < 0.3 || x[2] < 0.0) {
            return 1e9;
        }
        const PowertrainCheck c = checkPowertrain(q, fast, current_scale);
        const double prior = 0.01 * std::pow(x[2] / start.motor.no_load_current_a - 1.0, 2.0);
        return c.rpm_rms * c.rpm_rms + c.current_rms * c.current_rms + prior;
    };
    const std::vector<double> xp =
        nelderMead(powertrainCost, {p.esc.dead_duty, p.prop.cp_scale, p.motor.no_load_current_a}, {0.02, 0.2, 0.1}, 150);
    p.esc.dead_duty = xp[0];
    p.prop.cp_scale = xp[1];
    p.motor.no_load_current_a = xp[2];

    // 3. Battery: resistance, polarisation and how resistance grows as the pack empties.
    auto batteryCost = [&](const std::vector<double>& x) {
        if (x[0] <= 0.002 || x[1] < 0.0 || x[2] < 0.0 || x[2] > 6.0) {
            return 1e9;
        }
        DroneParams q = p;
        q.battery.r_cell_ohm = x[0];
        q.battery.rc_r_ohm_per_cell = x[1];
        q.battery.r_low_soc_gain = x[2];
        const BatteryCheck c = checkBattery(q, logs, current_scale);
        return c.v_rms * c.v_rms;
    };
    const std::vector<double> xb = nelderMead(
        batteryCost, {p.battery.r_cell_ohm, p.battery.rc_r_ohm_per_cell, p.battery.r_low_soc_gain}, {0.004, 0.003, 0.5}, 120);
    p.battery.r_cell_ohm = xb[0];
    p.battery.rc_r_ohm_per_cell = xb[1];
    p.battery.r_low_soc_gain = xb[2];

    std::printf("\n");
    report("After", p, logs, fast, current_scale);

    // 4. Inertia from the attitude response (needs flips and rolls to be meaningful).
    const AttitudeFit in = fitInertia(p, logs);
    std::printf("\nInertia from the gyro (kg m^2; how much of the motion the model explains)\n");
    const char* axes[] = {"roll ", "pitch", "yaw  "};
    const double model_i[] = {p.inertia_diag.x, p.inertia_diag.y, p.inertia_diag.z};
    const double fit_i[] = {in.inertia.x, in.inertia.y, in.inertia.z};
    const double r2[] = {in.r2.x, in.r2.y, in.r2.z};
    bool inertia_ok = true;
    for (int a = 0; a < 3; ++a) {
        std::printf("  %s model %.3g, fit %.3g, R^2 %.2f\n", axes[a], model_i[a], fit_i[a], r2[a]);
        inertia_ok = inertia_ok && r2[a] > 0.5 && fit_i[a] > 0.0;
    }
    if (!inertia_ok) {
        std::printf("  not used: the logs do not move the quad enough (fly flips and rolls for this)\n");
    }

    std::printf("\nFitted values for drone.json \"advanced\":\n");
    std::printf("    \"prop_ct_scale\": %.3f,\n", p.prop.ct_scale);
    std::printf("    \"prop_cp_scale\": %.3f,\n", p.prop.cp_scale);
    std::printf("    \"esc_dead_duty\": %.4f,\n", p.esc.dead_duty);
    std::printf("    \"motor_no_load_current_a\": %.3f,\n", p.motor.no_load_current_a);
    std::printf("    \"battery_r_cell_ohm\": %.4f,\n", p.battery.r_cell_ohm);
    std::printf("    \"battery_rc_r_ohm_per_cell\": %.4f,\n", p.battery.rc_r_ohm_per_cell);
    std::printf("    \"battery_r_low_soc_gain\": %.2f", p.battery.r_low_soc_gain);
    if (inertia_ok) {
        std::printf(",\n    \"inertia_kgm2\": [%.3g, %.3g, %.3g]", fit_i[0], fit_i[1], fit_i[2]);
    }
    std::printf("\n");
    return 0;
}
