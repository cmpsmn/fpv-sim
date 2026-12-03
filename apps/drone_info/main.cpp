// fpv-drone-info: loads a drone.json, prints every derived value and the steady-state
// stats the builder shows. usage: fpv-drone-info <drone.json>

#include <cstdio>
#include <fstream>
#include <sstream>

#include "fpv/analysis.hpp"
#include "fpv/drone_spec.hpp"

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s <drone.json>\n", argv[0]);
        return 2;
    }
    std::ifstream f(argv[1]);
    if (!f) {
        std::fprintf(stderr, "cannot open %s\n", argv[1]);
        return 1;
    }
    std::stringstream ss;
    ss << f.rdbuf();
    std::string error;
    const auto spec = fpv::parseDroneSpec(ss.str(), error);
    if (!spec) {
        std::fprintf(stderr, "invalid drone file: %s\n", error.c_str());
        return 1;
    }
    std::string cli_path = argv[1];
    cli_path = cli_path.substr(0, cli_path.find_last_of('/') + 1) + "betaflight.txt";
    std::ifstream cli(cli_path);
    fpv::ThrottleMap throttle;
    if (cli) {
        std::stringstream cs;
        cs << cli.rdbuf();
        throttle = fpv::throttleMapFromCli(fpv::parseCliLines(cs.str()));
    }
    std::vector<std::string> notes;
    const fpv::DroneParams p = fpv::buildDrone(*spec, &notes);
    const fpv::DerivedStats s = fpv::deriveStats(p, throttle);
    const fpv::MassProperties mp = fpv::estimateMassProperties(*spec);

    std::printf("%s\n\nDerived model\n", p.name.c_str());
    for (const auto& n : notes) {
        std::printf("  %s\n", n.c_str());
    }
    std::printf("  centre of mass %.1f mm above the frame plate\n", -mp.com_from_plate.z * 1000.0);
    std::printf("\nStats (static air)\n");
    std::printf("  all-up mass        %.1f g\n", s.all_up_mass_kg * 1000.0);
    std::printf("  thrust-to-weight   %.2f : 1  (%.0f g per motor at full throttle, full pack)\n",
                s.thrust_to_weight, s.max_thrust_per_motor_n / fpv::kGravity * 1000.0);
    const char* limit = throttle.limit_type == fpv::ThrottleMap::Limit::Scale  ? ", limit scaled to"
                        : throttle.limit_type == fpv::ThrottleMap::Limit::Clip ? ", limit clipped at"
                                                                                 : nullptr;
    char limit_text[48] = "";
    if (limit) {
        std::snprintf(limit_text, sizeof(limit_text), "%s %.0f %%", limit, throttle.limit * 100.0);
    }
    std::printf("  throttle curve     idle %.1f %%, mid %.0f %%, hover %.0f %%, expo %.0f %%%s%s\n",
                throttle.idle * 100.0, throttle.mid * 100.0, throttle.hover * 100.0, throttle.expo * 100.0, limit_text,
                cli ? " (betaflight.txt)" : " (Betaflight defaults)");
    std::printf("  hover              %.1f %% stick (OSD %.0f), %.1f %% motor duty, %.0f rpm, %.2f A\n",
                s.hover_stick * 100.0, throttle.osdPercent(s.hover_stick), s.hover_throttle * 100.0, s.hover_rpm,
                s.hover_current_a);
    std::printf("  max rpm            %.0f\n", s.max_rpm);
    std::printf("  hover flight time  %.1f min (to %.2f V per cell under load)\n", s.flight_time_hover_min, fpv::kLowCellVoltage);
    return 0;
}
