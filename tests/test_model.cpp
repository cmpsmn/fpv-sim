#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>

#include "fpv/analysis.hpp"
#include "fpv/drone_spec.hpp"
#include "fpv/presets.hpp"
#include "fpv/prop_bem.hpp"

using Catch::Approx;
using namespace fpv;

TEST_CASE("blade element prop gives plausible small-prop coefficients", "[prop]") {
    BladeGeometry g;  // 2.2 x 1.5 in, 3 blades
    const PropTable t = buildPropTable(g);
    REQUIRE(t.valid);
    // Small props: static C_T about 0.1 to 0.2, C_P about 0.05 to 0.12.
    CHECK(t.ctStatic() > 0.10);
    CHECK(t.ctStatic() < 0.20);
    CHECK(t.cpStatic() > 0.05);
    CHECK(t.cpStatic() < 0.12);
    // Figure of merit of a tiny prop: well below the ideal 1, above 0.35.
    const double fm = std::pow(t.ctStatic(), 1.5) / t.cpStatic() * std::sqrt(2.0 / kPi);
    CHECK(fm > 0.35);
    CHECK(fm < 0.75);
    // Thrust falls with advance ratio and reaches zero near pitch / diameter.
    double ct_a = 0.0;
    double ct_b = 0.0;
    double cp = 0.0;
    t.lookup(0.2, ct_a, cp);
    t.lookup(0.5, ct_b, cp);
    CHECK(ct_b < ct_a);
    CHECK(ct_a < t.ctStatic() + 1e-9);
    CHECK(t.jZeroThrust() == Approx(g.pitch_m / g.diameter_m).epsilon(0.2));
}

TEST_CASE("more pitch and wider blades give more static thrust", "[prop]") {
    BladeGeometry base;
    BladeGeometry pitchy = base;
    pitchy.pitch_m *= 1.3;
    BladeGeometry wide = base;
    wide.chord_root *= 1.3;
    wide.chord_tip *= 1.3;
    const double ct0 = buildPropTable(base).ctStatic();
    CHECK(buildPropTable(pitchy).ctStatic() > ct0);
    CHECK(buildPropTable(wide).ctStatic() > ct0);
    CHECK(buildPropTable(pitchy).jZeroThrust() > buildPropTable(base).jZeroThrust());
}

TEST_CASE("drone file parses, round-trips and rejects unknown keys", "[spec]") {
    const DroneSpec a = pavo20ProII4SSpec();
    CHECK(a.name == "BetaFPV Pavo20 Pro II 4S");
    CHECK(a.battery.cells == 4);
    CHECK(a.motor.stator == "1104");
    std::string error;
    const auto b = parseDroneSpec(droneSpecToJson(a), error);
    REQUIRE(b.has_value());
    CHECK(b->prop.chord_scale == a.prop.chord_scale);
    CHECK(b->battery.capacity_mah == a.battery.capacity_mah);

    CHECK(b->advanced == a.advanced);
    std::string bad = droneSpecToJson(a);
    const std::string key = "\"advanced\": {";
    REQUIRE(bad.find(key) != std::string::npos);
    bad.replace(bad.find(key), key.size(), key + "\"warp_drive\": 1, ");
    CHECK_FALSE(parseDroneSpec(bad, error).has_value());
    CHECK(error.find("warp_drive") != std::string::npos);
}

TEST_CASE("advanced values override derived ones", "[spec]") {
    DroneSpec s = pavo20ProII4SSpec();
    s.advanced["motor_resistance_ohm"] = {0.61};
    s.advanced["inertia_kgm2"] = {1e-4, 2e-4, 3e-4};
    s.advanced["prop_ct_scale"] = {1.1};
    const DroneParams p = buildDrone(s);
    CHECK(p.motor.resistance_ohm == 0.61);
    CHECK(p.inertia_diag.y == 2e-4);
    CHECK(p.prop.ct_scale == 1.1);
}

TEST_CASE("mass properties add up and look like a quad", "[spec]") {
    const DroneSpec s = pavo20ProII4SSpec();
    const MassProperties mp = estimateMassProperties(s);
    CHECK(mp.total_kg == Approx((s.weight.dry_g + s.battery.mass_g) / 1000.0).epsilon(1e-9));
    // Symmetric layout: centre of mass on the vertical axis, raised by the top battery.
    CHECK(std::fabs(mp.com_from_plate.x) < 1e-9);
    CHECK(std::fabs(mp.com_from_plate.y) < 1e-9);
    CHECK(mp.com_from_plate.z < 0.0);
    // Yaw inertia is the largest; roll and pitch are close (battery is longer than wide).
    CHECK(mp.inertia_diag.z > mp.inertia_diag.x);
    CHECK(mp.inertia_diag.z > mp.inertia_diag.y);
    CHECK(mp.inertia_diag.x == Approx(mp.inertia_diag.y).epsilon(0.25));
    // Order of magnitude for a 90 mm whoop.
    CHECK(mp.inertia_diag.x > 5e-5);
    CHECK(mp.inertia_diag.x < 5e-4);
}

TEST_CASE("bigger stator means lower resistance at the same KV", "[spec]") {
    DroneSpec s = pavo20ProII4SSpec();
    s.advanced.erase("motor_resistance_ohm");  // the preset's is fitted, not derived
    const double r1104 = buildDrone(s).motor.resistance_ohm;
    s.motor.stator = "1303";
    const double r1303 = buildDrone(s).motor.resistance_ohm;
    CHECK(r1303 < r1104);
    s.motor.stator = "1104";
    s.motor.kv = 7000.0;
    CHECK(buildDrone(s).motor.resistance_ohm < r1104);  // fewer turns
}

TEST_CASE("throttle map follows Betaflight's curve", "[spec]") {
    ThrottleMap lin;  // defaults: idle 5.5 %, mid 50 %, hover 50 %, no expo, min_check 1050
    CHECK(lin.curve(0.25) == Approx(0.25));  // the defaults are a straight line
    CHECK(lin.curve(0.8) == Approx(0.8));
    CHECK(lin.motorOutput(0.0) == Approx(0.055));
    CHECK(lin.motorOutput(0.05) == Approx(0.055));  // up to min_check
    CHECK(lin.motorOutput(1.0) == Approx(1.0));
    CHECK(lin.motorOutput(0.525) == Approx(0.055 + 0.945 * 0.5));
    CHECK(lin.osdPercent(0.5) == Approx(47.37).margin(0.01));  // 1500 us reads 47 %

    ThrottleMap hv;  // the hover point sits at (thr_mid, thr_hover)
    hv.mid = 0.4;
    hv.hover = 0.6;
    hv.expo = 0.9;
    CHECK(hv.curve(0.4) == Approx(0.6));
    CHECK(hv.curve(0.0) == Approx(0.0));
    CHECK(hv.curve(1.0) == Approx(1.0));
    // Expo flattens the curve around the hover point.
    CHECK((hv.curve(0.45) - hv.curve(0.35)) / 0.1 < 0.3);  // linear would be about 1
    CHECK(hv.curve(0.3) < 0.6);
    CHECK(hv.stickFor(hv.motorOutput(0.27)) == Approx(0.27).margin(1e-6));
}

TEST_CASE("throttle map reads the selected rate profile and the throttle limit", "[spec]") {
    // Simon's diff: rate profile 0 "Indoor" with thr_expo 90 and a 60 % scaled limit,
    // rate profile 1 with the defaults, profile 0 selected at the end.
    const ThrottleMap pavo = throttleMapFromCli(pavo20ProII4SSpec().betaflight_cli);
    CHECK(pavo.idle == Approx(0.095));
    CHECK(pavo.mid == Approx(0.50));
    CHECK(pavo.hover == Approx(0.63));
    CHECK(pavo.expo == Approx(0.90));
    CHECK(pavo.limit_type == ThrottleMap::Limit::Scale);
    CHECK(pavo.limit == Approx(0.60));
    CHECK(pavo.motorOutput(1.0) == Approx(0.095 + 0.905 * 0.60));
    // At the OSD's 50 % the curve gives thr_hover, then the 60 % limit.
    CHECK(pavo.motorOutput(0.525) == Approx(0.095 + 0.905 * 0.63 * 0.60));
    CHECK(pavo.stickFor(pavo.motorOutput(0.7)) == Approx(0.7).margin(1e-6));

    const ThrottleMap other = throttleMapFromCli(
        {"rateprofile 0", "set thr_expo = 90", "rateprofile 1", "set thr_expo = 20",
         "set throttle_limit_type = CLIP", "set throttle_limit_percent = 80"});
    CHECK(other.expo == Approx(0.20));  // the last selected profile
    CHECK(other.motorOutput(1.0) == Approx(0.055 + 0.945 * 0.80));
    CHECK(other.motorOutput(0.525) == Approx(0.055 + 0.945 * 0.50));  // below the clip
}

TEST_CASE("CLI file parsing keeps commands only", "[spec]") {
    const auto lines = parseCliLines("# comment\n\nset a = 1\r\n  profile 0  \n#x\n");
    REQUIRE(lines.size() == 2);
    CHECK(lines[0] == "set a = 1");
    CHECK(lines[1] == "profile 0");
}

TEST_CASE("A pasted diff keeps flight settings and drops the board", "[spec]") {
    const std::string diff =
        "# Betaflight / STM32G47X (S47X) 2025.12.2\n"
        "board_name BETAFPVG473\nmanufacturer_id BEFH\nmcu_id 0123abcd\nsignature\n"
        "resource MOTOR 1 B00\ntimer A08 AF6\ndma ADC 1 0\nfeature -RX_PARALLEL_PWM\n"
        "serial 1 64 115200 57600 0 115200\naux 0 0 0 1700 2100 0 0\nled 0 0,0::C:0\n"
        "set align_board_yaw = 90\nset serialrx_provider = CRSF\nset motor_pwm_protocol = DSHOT300\n"
        "set ibata_scale = 245\nset osd_displayport_device = MSP\nset craft_name = PAVO\n"
        "set motor_poles = 12\nprofile 1\nset p_roll = 60\nsimplified_tuning apply\nrateprofile 0\nset thr_expo = 90\nsave\n";
    std::vector<std::string> dropped;
    const auto lines = sitlCliLines(diff, &dropped);
    const std::vector<std::string> want = {"aux 0 0 0 1700 2100 0 0", "set craft_name = PAVO", "set motor_poles = 12", "profile 1",
                                           "set p_roll = 60", "simplified_tuning apply", "rateprofile 0",
                                           "set thr_expo = 90"};
    CHECK(lines == want);
    CHECK(dropped.size() == 16);
    // The shipped preset is already a safe subset.
    const auto preset = pavo20ProII4SSpec().betaflight_cli;
    std::string text;
    for (const auto& l : preset) {
        text += l + "\n";
    }
    std::vector<std::string> preset_dropped;
    CHECK(sitlCliLines(text, &preset_dropped) == preset);
    CHECK(preset_dropped.empty());
}
