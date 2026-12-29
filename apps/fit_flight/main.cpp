// fpv-fit-flight: fits a drone to whole flights with punch-outs, rolls and fast flying.
//
//   python3 tools/fpvfit/bbl_decode.py LOG.BBL --csv logs/
//   fpv-fit-flight drone.json --train logs/log02.csv --test logs/log03.csv --temp-c 4 --elevation-m 1350
//
// Uses the flight replay (fpv/flight_replay.hpp), which works out the airspeed fpv-fit does
// not know. In order, each step on the result of the one before:
//
//   air      logged rpm -> accelerometer and barometer: thrust, drag, forward-flight lift
//   balance  logged rpm -> gyro: the moment that pushes the nose up in fast flight
//   motors   logged duty and voltage -> rpm and current: Kv, resistance, losses, prop power
//
// The test logs are never fitted: they show whether the values carry over to another flight.
// Inertia and battery are not fitted here (see tools/fpvfit/README.md).
//
// Options: --steps air,balance,motors  --current-scale K  --temp-c C  --elevation-m M  --evals N

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "fpv/drone_spec.hpp"
#include "fpv/flight_replay.hpp"

using namespace fpv;

namespace {

struct Options {
    Atmosphere air;
    double current_scale = 1.0;
    int evals = 150;
};

/// One fitted number: element `index` of an "advanced" value.
struct Knob {
    std::string key;
    std::size_t index;
    double start;  ///< if the drone file does not set it
    double step;
};

/// Pieces of about 70 s, so the replays run on all cores.
bool loadPieces(const std::string& path, std::vector<FlightLog>& out, std::string& error) {
    FlightLog log;
    if (!loadLogCsv(path, log, error)) {
        return false;
    }
    if (!log.has_attitude) {
        error = path + ": no attitude or barometer, decode the log again";
        return false;
    }
    const std::size_t n = log.samples.size();
    const auto pieces = static_cast<std::size_t>(std::max(1L, std::lround((log.samples.back().t - log.samples.front().t) / 70.0)));
    for (std::size_t i = 0; i < pieces; ++i) {
        FlightLog part;
        part.name = log.name;
        part.has_attitude = true;
        part.samples.assign(log.samples.begin() + static_cast<std::ptrdiff_t>(n * i / pieces),
                            log.samples.begin() + static_cast<std::ptrdiff_t>(n * (i + 1) / pieces));
        out.push_back(std::move(part));
    }
    return true;
}

FlightCheck evaluate(const DroneSpec& spec, const std::vector<FlightLog>& logs, const Options& o, bool drive_motors,
                     double baro_speed_error) {
    const DroneParams p = buildDrone(spec);
    std::vector<FlightCheck> part(logs.size());
    const std::size_t workers = std::max(1U, std::min(4U, std::thread::hardware_concurrency()));
    std::vector<std::thread> pool;
    for (std::size_t w = 0; w < workers; ++w) {
        pool.emplace_back([&, w] {
            for (std::size_t i = w; i < logs.size(); i += workers) {
                part[i] = checkFlight(replayFlight(p, logs[i], o.air, drive_motors, {}, 0.004), o.current_scale, baro_speed_error);
            }
        });
    }
    for (std::thread& t : pool) {
        t.join();
    }
    return combine(part);
}

void report(const char* label, const DroneSpec& spec, const std::vector<FlightLog>& logs, const Options& o, double bk) {
    if (logs.empty()) {
        return;
    }
    const FlightCheck a = evaluate(spec, logs, o, false, bk);
    const FlightCheck m = evaluate(spec, logs, o, true, bk);
    std::printf("  %-6s acc z %.3f g, xy %.3f g | climb %.2f m (%+.2f) in %.1f s | balance %.1f rad/s^2 | "
                "rpm %.1f %% (%+.1f) | current %.2f A (%+.2f) | %.0f s\n",
                label, a.acc_rms_z, a.acc_rms_xy, a.climb_rms, a.climb_bias, kClimbWindow, a.balance_rms, 100.0 * m.rpm_rms,
                100.0 * m.rpm_bias, m.current_rms, m.current_bias, a.seconds);
}

}  // namespace

int main(int argc, char** argv) {
    std::string drone;
    std::string steps = "air,balance,motors";
    std::vector<std::string> train_paths, test_paths;
    std::vector<std::string>* list = &train_paths;
    Options o;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        const bool more = i + 1 < argc;
        if (a == "--train") list = &train_paths;
        else if (a == "--test") list = &test_paths;
        else if (a == "--steps" && more) steps = argv[++i];
        else if (a == "--current-scale" && more) o.current_scale = std::atof(argv[++i]);
        else if (a == "--temp-c" && more) o.air.temperature_c = std::atof(argv[++i]);
        else if (a == "--elevation-m" && more) o.air.elevation_m = std::atof(argv[++i]);
        else if (a == "--evals" && more) o.evals = std::atoi(argv[++i]);
        else if (drone.empty()) drone = a;
        else list->push_back(a);
    }
    if (drone.empty() || train_paths.empty()) {
        std::fprintf(stderr, "usage: %s <drone.json> --train <log.csv>... [--test <log.csv>...] [options]\n", argv[0]);
        return 2;
    }
    std::ifstream f(drone);
    std::stringstream ss;
    ss << f.rdbuf();
    std::string error;
    auto spec = parseDroneSpec(ss.str(), error);
    std::vector<FlightLog> train, test;
    bool ok = spec.has_value();
    for (const std::string& p : train_paths) ok = ok && loadPieces(p, train, error);
    for (const std::string& p : test_paths) ok = ok && loadPieces(p, test, error);
    if (!ok) {
        std::fprintf(stderr, "%s\n", error.c_str());
        return 1;
    }

    double bk = 0.025;  // barometer's airspeed error, m per (m/s)^2; fitted in the air step
    std::printf("Before\n");
    report("train", *spec, train, o, bk);
    report("test", *spec, test, o, bk);

    auto fit = [&](const std::vector<Knob>& knobs, bool drive, bool with_baro, auto cost) {
        std::vector<double> x, step;
        for (const Knob& k : knobs) {
            const auto it = spec->advanced.find(k.key);
            x.push_back(it != spec->advanced.end() && it->second.size() > k.index ? it->second[k.index] : k.start);
            step.push_back(k.step);
        }
        if (with_baro) {
            x.push_back(bk);
            step.push_back(0.01);
        }
        auto apply = [&](const std::vector<double>& v) {
            DroneSpec s = *spec;
            for (std::size_t i = 0; i < knobs.size(); ++i) {
                std::vector<double>& a = s.advanced[knobs[i].key];
                if (a.size() <= knobs[i].index) {
                    a.resize(knobs[i].key == "drag_quadratic" ? 3 : 1, knobs[i].start);
                }
                a[knobs[i].index] = v[i];
            }
            return s;
        };
        const auto best = nelderMead(
            [&](const std::vector<double>& v) {
                if (*std::min_element(v.begin(), v.end()) < 0.0) {
                    return 1e9;
                }
                return cost(evaluate(apply(v), train, o, drive, with_baro ? v.back() : bk));
            },
            x, step, o.evals, 1e-4);
        spec = apply(best);
        if (with_baro) {
            bk = best.back();
        }
        for (std::size_t i = 0; i < knobs.size(); ++i) {
            std::printf("    %s[%zu] = %.4g\n", knobs[i].key.c_str(), knobs[i].index, best[i]);
        }
    };
    auto sq = [](double v) { return v * v; };

    if (steps.find("air") != std::string::npos) {
        std::printf("Air\n");
        fit({{"prop_ct_scale", 0, 1.0, 0.05},
             {"drag_quadratic", 0, 0.0025, 5e-4},
             {"drag_quadratic", 1, 0.0028, 5e-4},
             {"drag_quadratic", 2, 0.0030, 7e-4},
             {"ram_drag_factor", 0, 1.0, 0.1}},
            false, true, [&](const FlightCheck& c) { return sq(c.acc_rms_xy / 0.10) + sq(c.acc_rms_z / 0.06) + sq(c.climb_rms / 0.8); });
    }
    if (steps.find("balance") != std::string::npos) {
        std::printf("Balance\n");
        fit({{"lip_moment_coeff", 0, 2.0, 0.3}, {"lip_moment_speed_ms", 0, 8.0, 2.0}, {"lip_moment_side_share", 0, 0.5, 0.1}},
            false, false, [&](const FlightCheck& c) { return sq(c.balance_rms / 10.0); });
    }
    if (steps.find("motors") != std::string::npos) {
        std::printf("Motors\n");
        fit({{"prop_cp_scale", 0, 1.5, 0.1},
             {"esc_dead_duty", 0, 0.03, 0.01},
             {"motor_no_load_current_a", 0, 0.6, 0.1},
             {"motor_resistance_ohm", 0, 0.6, 0.1},
             {"motor_inductance_uh", 0, 25.0, 10.0},
             {"motor_kv_scale", 0, 1.0, 0.04}},
            true, false, [&](const FlightCheck& c) { return sq(c.rpm_rms / 0.01) + sq(c.current_rms / 0.4); });
    }
    std::printf("After\n");
    report("train", *spec, train, o, bk);
    report("test", *spec, test, o, bk);
    return 0;
}
