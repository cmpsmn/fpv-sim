#include "fpv/drone_spec.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <nlohmann/json.hpp>
#include <random>

#include "fpv/analysis.hpp"
#include "fpv/prop_bem.hpp"

namespace fpv {

using nlohmann::json;

namespace {

// ---------------------------------------------------------------- JSON

template <typename T>
void read(const json& j, const char* key, T& out) {
    if (j.contains(key) && !j.at(key).is_null()) {
        out = j.at(key).get<T>();
    }
}

std::string fmt(const char* f, double a) {
    char buf[160];
    std::snprintf(buf, sizeof(buf), f, a);
    return buf;
}

std::string fmt3(const char* f, double a, double b, double c) {
    char buf[200];
    std::snprintf(buf, sizeof(buf), f, a, b, c);
    return buf;
}

// ---------------------------------------------------------------- reference values
//
// One reference motor anchors the stator scaling: a 1104 at 5500 KV with 0.42 ohm and
// 0.40 A no-load current (typical of the LAVA 1104 class; estimates until fitted).
constexpr double kRefStatorVolume = 11.0 * 11.0 * 4.0;  // d^2 h, mm^3
constexpr double kRefKm = 0.00268;                     // Nm / sqrt(W), motor constant
constexpr double kRefI0PerKkv = 0.40 / 5.5;            // A per 1000 KV

/// "1104" -> 11 x 4 mm, "1202.5" -> 12 x 2.5 mm, "2207" -> 22 x 7 mm.
bool parseStator(const std::string& s, double& d, double& h) {
    if (s.size() < 4) {
        return false;
    }
    try {
        d = std::stod(s.substr(0, 2));
        h = std::stod(s.substr(2));
    } catch (...) {
        return false;
    }
    return d > 0.0 && h > 0.0;
}

double connectorResistance(const std::string& c) {
    if (c == "xt60") return 0.004;
    if (c == "xt30") return 0.008;
    if (c == "bt2.0" || c == "bt2" || c == "ph2.0" || c == "ph2") return 0.020;
    if (c == "a30") return 0.010;
    return 0.010;
}

Chemistry chemistryFrom(const std::string& c) {
    if (c == "lihv") return Chemistry::LiHV;
    if (c == "liion") return Chemistry::LiIon;
    return Chemistry::LiPo;
}

/// Accumulates point masses and simple shapes into total mass, centre of mass and the
/// inertia tensor diagonal about the centre of mass (parallel axis theorem).
struct MassSum {
    double m = 0.0;
    Vec3 first;   // sum m * p
    Vec3 second;  // sum m * (p_y^2 + p_z^2, p_x^2 + p_z^2, p_x^2 + p_y^2) about the origin
    Vec3 own;     // sum of each part's inertia about its own centre

    void add(double mass, const Vec3& p, const Vec3& own_inertia) {
        m += mass;
        first = first + p * mass;
        second = second + Vec3{p.y * p.y + p.z * p.z, p.x * p.x + p.z * p.z, p.x * p.x + p.y * p.y} * mass;
        own = own + own_inertia;
    }
    [[nodiscard]] Vec3 com() const { return first * (1.0 / m); }
    [[nodiscard]] Vec3 inertiaAboutCom() const {
        const Vec3 c = com();
        const Vec3 shift{c.y * c.y + c.z * c.z, c.x * c.x + c.z * c.z, c.x * c.x + c.y * c.y};
        return own + second - shift * m;
    }
};

Vec3 boxInertia(double m, double lx, double ly, double lz) {
    return Vec3{ly * ly + lz * lz, lx * lx + lz * lz, lx * lx + ly * ly} * (m / 12.0);
}

// Heights in the body (FRD, z down) relative to the frame plate.
constexpr double kMotorZ = -0.004;
constexpr double kPropZ = -0.010;
constexpr double kDuctZ = -0.005;
constexpr double kDuctBottomZ = 0.009;
constexpr double kAvionicsZ = -0.010;
constexpr double kAvionicsTopZ = -0.018;

const std::vector<double>* advanced(const DroneSpec& s, const char* key, std::size_t n) {
    const auto it = s.advanced.find(key);
    if (it == s.advanced.end() || it->second.size() != n) {
        return nullptr;
    }
    return &it->second;
}

}  // namespace

// ---------------------------------------------------------------- parse / write

std::optional<DroneSpec> parseDroneSpec(const std::string& json_text, std::string& error) {
    DroneSpec s;
    try {
        const json j = json::parse(json_text, nullptr, true, /*ignore_comments=*/true);
        read(j, "schema", s.schema);
        if (s.schema != 1) {
            error = "unsupported drone file schema " + std::to_string(s.schema);
            return std::nullopt;
        }
        read(j, "name", s.name);
        if (j.contains("frame")) {
            const json& f = j["frame"];
            read(f, "size_mm", s.frame.size_mm);
            read(f, "layout", s.frame.layout);
            read(f, "ducts", s.frame.ducts);
            read(f, "duct_tip_gap_mm", s.frame.duct_tip_gap_mm);
        }
        if (j.contains("weight")) {
            read(j["weight"], "dry_g", s.weight.dry_g);
            read(j["weight"], "avionics_g", s.weight.avionics_g);
        }
        if (j.contains("motor")) {
            const json& m = j["motor"];
            read(m, "stator", s.motor.stator);
            read(m, "kv", s.motor.kv);
            read(m, "mass_g", s.motor.mass_g);
            read(m, "poles", s.motor.poles);
        }
        if (j.contains("prop")) {
            const json& p = j["prop"];
            read(p, "diameter_mm", s.prop.diameter_mm);
            read(p, "pitch_in", s.prop.pitch_in);
            read(p, "blades", s.prop.blades);
            read(p, "mass_g", s.prop.mass_g);
            read(p, "chord_scale", s.prop.chord_scale);
        }
        if (j.contains("battery")) {
            const json& b = j["battery"];
            read(b, "cells", s.battery.cells);
            read(b, "chemistry", s.battery.chemistry);
            read(b, "capacity_mah", s.battery.capacity_mah);
            read(b, "mass_g", s.battery.mass_g);
            read(b, "connector", s.battery.connector);
            read(b, "length_mm", s.battery.length_mm);
            read(b, "width_mm", s.battery.width_mm);
            read(b, "height_mm", s.battery.height_mm);
        }
        if (j.contains("camera")) {
            read(j["camera"], "uptilt_deg", s.camera.uptilt_deg);
            read(j["camera"], "fov_deg", s.camera.fov_deg);
        }
        read(j, "avionics_current_a", s.avionics_current_a);
        if (j.contains("advanced")) {
            for (const auto& [key, value] : j["advanced"].items()) {
                if (key.rfind("_", 0) == 0) {
                    continue;  // "_comment" and friends
                }
                if (std::find(kAdvancedKeys.begin(), kAdvancedKeys.end(), key) == kAdvancedKeys.end()) {
                    error = "unknown advanced key: " + key;
                    return std::nullopt;
                }
                if (value.is_number()) {
                    s.advanced[key] = {value.get<double>()};
                } else {
                    s.advanced[key] = value.get<std::vector<double>>();
                }
            }
        }
    } catch (const std::exception& e) {
        error = e.what();
        return std::nullopt;
    }
    if (s.frame.layout != "quad_x") {
        error = "only quad_x frames are supported so far";
        return std::nullopt;
    }
    if (s.weight.dry_g <= 0.0 || s.battery.cells < 1 || s.prop.blades < 2 || s.motor.kv <= 0.0) {
        error = "dry weight, cell count, blade count and KV must be set";
        return std::nullopt;
    }
    return s;
}

std::string droneSpecToJson(const DroneSpec& s) {
    json j;
    j["schema"] = s.schema;
    j["name"] = s.name;
    j["frame"] = {{"size_mm", s.frame.size_mm},
                  {"layout", s.frame.layout},
                  {"ducts", s.frame.ducts},
                  {"duct_tip_gap_mm", s.frame.duct_tip_gap_mm}};
    j["weight"] = {{"dry_g", s.weight.dry_g}, {"avionics_g", s.weight.avionics_g}};
    j["motor"] = {{"stator", s.motor.stator}, {"kv", s.motor.kv}, {"mass_g", s.motor.mass_g}, {"poles", s.motor.poles}};
    j["prop"] = {{"diameter_mm", s.prop.diameter_mm}, {"pitch_in", s.prop.pitch_in},
                 {"blades", s.prop.blades}, {"mass_g", s.prop.mass_g},
                 {"chord_scale", s.prop.chord_scale}};
    j["battery"] = {{"cells", s.battery.cells},       {"chemistry", s.battery.chemistry},
                    {"capacity_mah", s.battery.capacity_mah}, {"mass_g", s.battery.mass_g},
                    {"connector", s.battery.connector}, {"length_mm", s.battery.length_mm},
                    {"width_mm", s.battery.width_mm},   {"height_mm", s.battery.height_mm}};
    j["camera"] = {{"uptilt_deg", s.camera.uptilt_deg}, {"fov_deg", s.camera.fov_deg}};
    j["avionics_current_a"] = s.avionics_current_a;
    json adv = json::object();
    for (const auto& [k, v] : s.advanced) {
        adv[k] = v.size() == 1 ? json(v[0]) : json(v);
    }
    j["advanced"] = adv;
    return j.dump(2);
}

// ---------------------------------------------------------------- Betaflight CLI

std::vector<std::string> parseCliLines(const std::string& text) {
    std::vector<std::string> out;
    std::size_t pos = 0;
    while (pos <= text.size()) {
        std::size_t end = text.find('\n', pos);
        if (end == std::string::npos) {
            end = text.size();
        }
        std::string line = text.substr(pos, end - pos);
        const auto first = line.find_first_not_of(" \t\r");
        const auto last = line.find_last_not_of(" \t\r");
        if (first != std::string::npos && line[first] != '#') {
            out.push_back(line.substr(first, last - first + 1));
        }
        pos = end + 1;
    }
    return out;
}

std::vector<std::string> sitlCliLines(const std::string& text, std::vector<std::string>* dropped) {
    // Settings that describe the real board rather than the flight: the sim provides the
    // receiver, sensors, motors and OSD link itself, and arms from the radio setup.
    static const std::vector<std::string> kHardwarePrefixes = {
        "serialrx_", "rx_spi_", "spektrum_", "sbus_", "crsf_", "srxl2_", "fport_",
        "align_", "gyro_1_", "gyro_2_", "gyro_to_use", "acc_hardware", "baro_", "mag_",
        "acc_calibration", "acc_trim", "acc_roll_trim", "acc_pitch_trim",
        "motor_pwm_protocol", "motor_output_reordering", "motor_pwm_rate", "dshot_burst",
        "dshot_bitbang", "dshot_edt",
        "ibata_", "ibatv_", "vbat_scale", "vbat_divider", "vbat_multiplier", "current_meter",
        "battery_meter", "adc_", "osd_displayport_device", "displayport_", "vcd_", "max7456_",
        "vtx_", "pinio_", "blackbox_", "flash_", "sdcard_", "beeper_", "ledstrip_", "led_",
        "debug_mode", "system_hse_mhz", "cpu_overclock", "mco_", "usb_", "serial_",
        "rssi_channel", "rssi_src_frame", "rssi_scale", "rssi_offset", "rssi_invert",
        "rc_smoothing_mode", "tlm_", "frsky_", "hott_", "smartport_", "ibus_", "ltm_",
        "gps_", "box_user_", "rx_min_usec", "rx_max_usec",
    };
    std::vector<std::string> out;
    for (const std::string& line : parseCliLines(text)) {
        bool keep = false;
        if (line.rfind("profile ", 0) == 0 || line.rfind("rateprofile ", 0) == 0 || line.rfind("aux ", 0) == 0 ||
            line == "simplified_tuning apply") {
            keep = true;
        } else if (line.rfind("set ", 0) == 0) {
            const std::size_t start = line.find_first_not_of(' ', 4);
            const std::size_t end = line.find_first_of(" =", start);
            const std::string name = start == std::string::npos ? "" : line.substr(start, end - start);
            keep = !name.empty();
            for (const std::string& pre : kHardwarePrefixes) {
                if (name.rfind(pre, 0) == 0) {
                    keep = false;
                    break;
                }
            }
        }
        if (keep) {
            out.push_back(line);
        } else if (dropped) {
            dropped->push_back(line);
        }
    }
    return out;
}

double ThrottleMap::curve(double x) const {
    // Both segments have their x control point halfway, so x is linear in t.
    x = clamp(x, 0.0, 1.0);
    auto bezier = [](double t, double y0, double y1, double y2) {
        return (1.0 - t) * (1.0 - t) * y0 + 2.0 * (1.0 - t) * t * y1 + t * t * y2;
    };
    if (x <= mid) {
        const double t = mid > 1e-9 ? x / mid : 1.0;
        return bezier(t, 0.0, hover * 0.5 * (1.0 + expo), hover);
    }
    const double t = (x - mid) / (1.0 - mid);
    return bezier(t, hover, 1.0 + (hover - 1.0) * 0.5 * (1.0 + expo), 1.0);
}

double ThrottleMap::motorOutput(double stick) const {
    const double x = clamp((clamp(stick, 0.0, 1.0) - mincheck) / (1.0 - mincheck), 0.0, 1.0);
    double t = clamp(curve(x), 0.0, 1.0);
    // mixer.c applyThrottleLimit.
    if (limit_type == Limit::Scale) {
        t *= limit;
    } else if (limit_type == Limit::Clip) {
        t = std::min(t, limit);
    }
    return idle + (1.0 - idle) * t;
}

double ThrottleMap::osdPercent(double stick) const {
    // core.c calculateThrottlePercent.
    return clamp((clamp(stick, 0.0, 1.0) - mincheck) / (1.0 - mincheck), 0.0, 1.0) * 100.0;
}

double ThrottleMap::stickFor(double motor_output) const {
    double lo = 0.0;
    double hi = 1.0;
    for (int i = 0; i < 50; ++i) {
        const double m = 0.5 * (lo + hi);
        (motorOutput(m) < motor_output ? lo : hi) = m;
    }
    return 0.5 * (lo + hi);
}

ThrottleMap throttleMapFromCli(const std::vector<std::string>& lines) {
    constexpr int kRateProfiles = 4;
    std::array<ThrottleMap, kRateProfiles> profiles{};
    double idle = ThrottleMap{}.idle;
    double mincheck = ThrottleMap{}.mincheck;
    int current = 0;
    for (const std::string& l : lines) {
        int index = 0;
        if (std::sscanf(l.c_str(), "rateprofile %d", &index) == 1) {
            current = std::clamp(index, 0, kRateProfiles - 1);
            continue;
        }
        char name[64] = {};
        char text[32] = {};
        if (std::sscanf(l.c_str(), "set %63s = %31s", name, text) != 2) {
            continue;
        }
        const std::string n = name;
        const double value = std::atof(text);
        ThrottleMap& t = profiles[static_cast<std::size_t>(current)];
        if (n == "motor_idle") idle = value / 10000.0;
        if (n == "min_check") mincheck = (value - 1000.0) / 1000.0;
        if (n == "thr_mid") t.mid = value / 100.0;
        if (n == "thr_hover") t.hover = value / 100.0;
        if (n == "thr_expo") t.expo = value / 100.0;
        if (n == "throttle_limit_percent") t.limit = value / 100.0;
        if (n == "throttle_limit_type") {
            const std::string type = text;
            t.limit_type = type == "SCALE"  ? ThrottleMap::Limit::Scale
                           : type == "CLIP" ? ThrottleMap::Limit::Clip
                                            : ThrottleMap::Limit::Off;
        }
    }
    ThrottleMap t = profiles[static_cast<std::size_t>(current)];
    t.idle = idle;
    t.mincheck = mincheck;
    return t;
}

// ---------------------------------------------------------------- mass properties

namespace {

/// Pack length, width and height in metres; estimated from the mass when not given.
void batteryDims(const DroneSpec& s, double& l, double& w, double& h) {
    l = s.battery.length_mm / 1000.0;
    w = s.battery.width_mm / 1000.0;
    h = s.battery.height_mm / 1000.0;
    if (l <= 0.0 || w <= 0.0 || h <= 0.0) {
        // Packs run about 2.1 g/cm^3; assume a typical 1.85 : 1 length-to-width footprint.
        const double volume = s.battery.mass_g / 1000.0 / 2100.0;
        w = std::cbrt(volume / (1.85 * 0.85));
        l = 1.85 * w;
        h = volume / (l * w);
    }
}

}  // namespace

MassProperties estimateMassProperties(const DroneSpec& s) {
    const double diag = s.frame.size_mm / 1000.0;
    const double a = diag / (2.0 * std::sqrt(2.0));  // motor x and y offset
    const std::array<Vec3, 4> corners{Vec3{-a, a, 0.0}, Vec3{a, a, 0.0}, Vec3{-a, -a, 0.0}, Vec3{a, -a, 0.0}};
    const double prop_r = s.prop.diameter_mm / 2000.0;
    const bool ducted = s.frame.ducts != "none";

    double d_mm = 11.0;
    double h_mm = 4.0;
    parseStator(s.motor.stator, d_mm, h_mm);

    MassSum sum;
    const double m_motor = s.motor.mass_g / 1000.0;
    const double m_prop = s.prop.mass_g / 1000.0;
    const double m_avionics = s.weight.avionics_g / 1000.0;
    const double m_frame =
        std::max(0.1 * s.weight.dry_g / 1000.0, s.weight.dry_g / 1000.0 - 4.0 * (m_motor + m_prop) - m_avionics);

    for (const Vec3& c : corners) {
        // Motor as a short solid cylinder, prop as a thin disc of rods.
        const double r_m = d_mm / 2000.0 + 0.0015;
        const double i_m = 0.5 * m_motor * r_m * r_m;
        sum.add(m_motor, {c.x, c.y, kMotorZ}, {0.5 * i_m, 0.5 * i_m, i_m});
        const double i_p = m_prop * prop_r * prop_r / 4.0;  // blades in all directions on average
        sum.add(m_prop, {c.x, c.y, kPropZ}, {0.5 * i_p, 0.5 * i_p, i_p});
    }
    // Frame: with ducts, a bit over half of it is the four duct rings.
    const double duct_share = ducted ? 0.55 : 0.0;
    if (ducted) {
        const double m_ring = duct_share * m_frame / 4.0;
        const double r = prop_r + 0.002;
        for (const Vec3& c : corners) {
            sum.add(m_ring, {c.x, c.y, kDuctZ}, {0.5 * m_ring * r * r, 0.5 * m_ring * r * r, m_ring * r * r});
        }
    }
    const double plate = 0.6 * diag;
    sum.add((1.0 - duct_share) * m_frame, {0.0, 0.0, 0.0}, boxInertia((1.0 - duct_share) * m_frame, plate, plate, 0.003));
    sum.add(m_avionics, {0.0, 0.0, kAvionicsZ}, boxInertia(m_avionics, 0.030, 0.030, 0.016));

    // Battery strapped on top, length along the roll axis.
    const double m_bat = s.battery.mass_g / 1000.0;
    double l = 0.0;
    double w = 0.0;
    double h = 0.0;
    batteryDims(s, l, w, h);
    sum.add(m_bat, {0.0, 0.0, kAvionicsTopZ - 0.5 * h}, boxInertia(m_bat, l, w, h));

    MassProperties mp;
    mp.total_kg = sum.m;
    mp.com_from_plate = sum.com();
    mp.inertia_diag = sum.inertiaAboutCom();
    mp.rotor_height_m = mp.com_from_plate.z - kPropZ;
    return mp;
}

// ---------------------------------------------------------------- build variation

namespace {

/// Part-to-part spread of a real build, drawn from the build seed: motor Kv and resistance,
/// prop thrust and torque, prop and bell imbalance, motor tilt, centre of mass offset and
/// the IMU's static errors. The means of the scales stay at 1, so the fitted averages hold.
template <typename Note>
void applyBuildVariation(const DroneSpec& s, DroneParams& p, Note&& note) {
    double seed = 1.0;
    double scale = 1.0;
    if (const auto* v = advanced(s, "build_seed", 1)) seed = (*v)[0];
    if (const auto* v = advanced(s, "variation_scale", 1)) scale = (*v)[0];
    const auto seed_u = static_cast<uint32_t>(std::max(0.0, seed));
    p.sensors.seed = seed_u * 7919U + 7U;
    p.aero.noise_seed = seed_u * 104729U + 1U;
    Vec3 com_offset;
    if (scale > 0.0) {
        std::mt19937 rng(seed_u);
        std::normal_distribution<double> g(0.0, 1.0);
        std::array<double, kMotorCount> kv{}, r{}, ct{}, cp{};
        for (int i = 0; i < kMotorCount; ++i) {
            const auto k = static_cast<std::size_t>(i);
            kv[k] = 0.02 * scale * g(rng);
            r[k] = 0.05 * scale * g(rng);
            ct[k] = 0.03 * scale * g(rng);
            cp[k] = 0.7 * ct[k] + 0.02 * scale * g(rng);  // a prop that pulls more also takes more torque
            RotorVariation& rv = p.rotor_variation[k];
            rv.vibration_scale = std::exp(0.35 * scale * g(rng));
            const double tilt = 0.5 * kPi / 180.0 * scale;
            rv.tilt_x = clamp(tilt * g(rng), -3.0 * tilt, 3.0 * tilt);
            rv.tilt_y = clamp(tilt * g(rng), -3.0 * tilt, 3.0 * tilt);
        }
        auto centred = [](std::array<double, kMotorCount>& a) {
            const double m = (a[0] + a[1] + a[2] + a[3]) / 4.0;
            for (double& x : a) {
                x -= m;
            }
        };
        centred(kv);
        centred(r);
        centred(ct);
        centred(cp);
        for (int i = 0; i < kMotorCount; ++i) {
            const auto k = static_cast<std::size_t>(i);
            RotorVariation& rv = p.rotor_variation[k];
            rv.kv_scale = 1.0 + kv[k];
            rv.resistance_scale = 1.0 + r[k];
            rv.ct_scale = 1.0 + ct[k];
            rv.cp_scale = 1.0 + cp[k];
        }
        // Battery strap and camera: a few mm off centre, mostly along the pack.
        com_offset = {0.002 * scale * g(rng), 0.0012 * scale * g(rng), 0.0};
    } else {
        p.sensors.gyro_scale_error = 0.0;
        p.sensors.misalignment_deg = 0.0;
        p.sensors.accel_bias = 0.0;
        p.sensors.voltage_scale_error = 0.0;
        p.sensors.current_scale_error = 0.0;
        p.sensors.current_offset_a = 0.0;
    }
    if (const auto* v = advanced(s, "com_offset_mm", 3)) {
        com_offset += Vec3{(*v)[0], (*v)[1], (*v)[2]} * 0.001;
    }
    if (com_offset.norm() > 0.0) {
        // Everything is placed relative to the centre of mass: move it all the other way.
        for (RotorLayout& rl : p.rotors) {
            rl.position_body -= com_offset;
        }
        for (Vec3& c : p.contact_points) {
            c -= com_offset;
        }
        for (CollisionPart& c : p.collision_parts) {
            c.center -= com_offset;
        }
    }
    char buf[200];
    std::snprintf(buf, sizeof(buf), "build %u: parts spread x%.2f, centre of mass off by %.1f, %.1f mm", seed_u, scale,
                  com_offset.x * 1000.0, com_offset.y * 1000.0);
    note(std::string(buf));
}

}  // namespace

// ---------------------------------------------------------------- builder

DroneParams buildDrone(const DroneSpec& s, std::vector<std::string>* notes) {
    auto note = [&](const std::string& line) {
        if (notes) {
            notes->push_back(line);
        }
    };
    DroneParams p;
    p.name = s.name;
    p.mass_dry_kg = s.weight.dry_g / 1000.0;
    p.avionics_current_a = s.avionics_current_a;

    // Mass properties and rotor placement.
    const MassProperties mp = estimateMassProperties(s);
    p.inertia_diag = mp.inertia_diag;
    double rotor_height = mp.rotor_height_m;
    if (const auto* v = advanced(s, "inertia_kgm2", 3)) {
        p.inertia_diag = {(*v)[0], (*v)[1], (*v)[2]};
        note("inertia: from advanced");
    } else {
        note(fmt3("inertia: %.3g %.3g %.3g kg m^2 (estimated from components)", mp.inertia_diag.x,
                  mp.inertia_diag.y, mp.inertia_diag.z));
    }
    if (const auto* v = advanced(s, "rotor_height_mm", 1)) {
        rotor_height = (*v)[0] / 1000.0;
    }
    note(fmt("props %.1f mm above the centre of mass", rotor_height * 1000.0));
    p.rotors = quadXLayout(s.frame.size_mm / 1000.0, rotor_height);

    // Contact points: duct (or motor) bottoms and the frame centre, relative to the CoM.
    const double a = s.frame.size_mm / 1000.0 / (2.0 * std::sqrt(2.0));
    const double bottom = (s.frame.ducts != "none" ? kDuctBottomZ : 0.004) - mp.com_from_plate.z;
    p.contact_points = {Vec3{-a, a, bottom}, Vec3{a, a, bottom}, Vec3{-a, -a, bottom}, Vec3{a, -a, bottom},
                        Vec3{0.0, 0.0, 0.004 - mp.com_from_plate.z}};

    // Collision shape, relative to the CoM: ducts (or motors and props), frame plate,
    // stack and battery.
    {
        const Vec3 c = mp.com_from_plate;
        const double prop_r = s.prop.diameter_mm / 2000.0;
        const double diag = s.frame.size_mm / 1000.0;
        const std::array<Vec3, 4> corners{Vec3{-a, a, 0.0}, Vec3{a, a, 0.0}, Vec3{-a, -a, 0.0}, Vec3{a, -a, 0.0}};
        auto add = [&](CollisionPart::Kind kind, const Vec3& at, const Vec3& half) {
            p.collision_parts.push_back({kind, at - c, half});
        };
        for (const Vec3& m : corners) {
            if (s.frame.ducts != "none") {
                // Ring from just above the prop to the duct bottom.
                const double top = kPropZ - 0.006;
                add(CollisionPart::Kind::Cylinder, {m.x, m.y, 0.5 * (top + kDuctBottomZ)},
                    {prop_r + 0.003, prop_r + 0.003, 0.5 * (kDuctBottomZ - top)});
            } else {
                // Prop disc and motor bell (arms are thin and sit inside the prop discs and plate).
                add(CollisionPart::Kind::Cylinder, {m.x, m.y, kPropZ}, {prop_r, prop_r, 0.002});
                add(CollisionPart::Kind::Cylinder, {m.x, m.y, 0.5 * (kMotorZ + 0.004)}, {0.008, 0.008, 0.006});
            }
        }
        const double plate = 0.4 * diag;
        add(CollisionPart::Kind::Box, {0.0, 0.0, 0.0}, {0.5 * plate, 0.5 * plate, 0.002});
        add(CollisionPart::Kind::Box, {0.0, 0.0, kAvionicsZ}, {0.015, 0.015, 0.008});
        double bl = 0.0;
        double bw = 0.0;
        double bh = 0.0;
        batteryDims(s, bl, bw, bh);
        add(CollisionPart::Kind::Box, {0.0, 0.0, kAvionicsTopZ - 0.5 * bh}, {0.5 * bl, 0.5 * bw, 0.5 * bh});
    }

    // Motor from stator size and KV.
    double d_mm = 11.0;
    double h_mm = 4.0;
    if (!parseStator(s.motor.stator, d_mm, h_mm)) {
        note("motor: could not read stator size '" + s.motor.stator + "', using 1104");
    }
    const double vol_ratio = d_mm * d_mm * h_mm / kRefStatorVolume;
    const double kt = 60.0 / (2.0 * kPi * s.motor.kv);  // Nm per A
    const double km = kRefKm * std::pow(vol_ratio, 0.75);
    p.motor.kv_rpm_per_v = s.motor.kv;
    p.motor.mass_kg = s.motor.mass_g / 1000.0;
    p.motor.resistance_ohm = (kt / km) * (kt / km);
    p.motor.no_load_current_a = kRefI0PerKkv * s.motor.kv / 1000.0 * std::pow(vol_ratio, 0.8);
    const double r_bell = d_mm / 2000.0 + 0.0015;
    p.motor.rotor_inertia = 0.8 * 0.45 * p.motor.mass_kg * r_bell * r_bell;
    if (const auto* v = advanced(s, "motor_kv_scale", 1)) p.motor.kv_rpm_per_v *= (*v)[0];
    if (const auto* v = advanced(s, "motor_resistance_ohm", 1)) p.motor.resistance_ohm = (*v)[0];
    if (const auto* v = advanced(s, "motor_no_load_current_a", 1)) p.motor.no_load_current_a = (*v)[0];
    if (const auto* v = advanced(s, "motor_rotor_inertia", 1)) p.motor.rotor_inertia = (*v)[0];
    p.motor.pole_pairs = std::max(1, s.motor.poles / 2);
    p.motor.inductance_h = 60e-6 * p.motor.resistance_ohm;  // typical L/R of small outrunners
    if (const auto* v = advanced(s, "motor_inductance_uh", 1)) p.motor.inductance_h = (*v)[0] * 1e-6;
    if (const auto* v = advanced(s, "motor_no_load_speed_share", 1)) p.motor.no_load_speed_share = (*v)[0];
    p.motor.heat_capacity_j_per_k = 0.45 * s.motor.mass_g;
    note(fmt("motor: %.3f ohm", p.motor.resistance_ohm) + fmt(", %.2f A no-load", p.motor.no_load_current_a) +
         fmt(", rotor %.2g kg m^2", p.motor.rotor_inertia));

    // Prop by blade element.
    BladeGeometry g;
    g.diameter_m = s.prop.diameter_mm / 1000.0;
    g.pitch_m = s.prop.pitch_in * 0.0254;
    g.blades = s.prop.blades;
    g.chord_root *= s.prop.chord_scale;
    g.chord_tip *= s.prop.chord_scale;
    p.prop.diameter_m = g.diameter_m;
    p.prop.pitch_m = g.pitch_m;
    p.prop.blades = g.blades;
    p.prop.mass_kg = s.prop.mass_g / 1000.0;
    const double prop_r = 0.5 * g.diameter_m;
    p.prop.inertia = p.prop.mass_kg * prop_r * prop_r / 4.0;
    p.prop.table = buildPropTable(g);
    p.prop.solidity = g.blades * 0.5 * (g.chord_root + g.chord_tip) / kPi;  // chords are per tip radius
    p.prop.lift_slope = AirfoilParams{}.lift_slope;
    p.prop.ct0 = p.prop.table.ctStatic();
    p.prop.cp0 = p.prop.table.cpStatic();
    p.prop.j_zero_thrust = p.prop.table.jZeroThrust();
    if (const auto* v = advanced(s, "prop_ct_scale", 1)) p.prop.ct_scale = (*v)[0];
    if (const auto* v = advanced(s, "prop_cp_scale", 1)) p.prop.cp_scale = (*v)[0];
    if (const auto* v = advanced(s, "prop_inertia", 1)) p.prop.inertia = (*v)[0];
    // Whoop ducts: about 15 % extra static thrust from lip suction with the usual 0.5 to
    // 1 mm tip gap. Estimate until fitted. Edgewise duct effects are in the aero params.
    // Lip suction falls off fast as the tip gap grows (tip leakage): about +15 % at the usual
    // 0.75 mm, +22 % with no gap, +5 % at 3 mm.
    p.prop.duct_gain = s.frame.ducts != "none" ? 0.22 * std::exp(-std::max(s.frame.duct_tip_gap_mm, 0.0) / 2.0) : 0.0;
    if (const auto* v = advanced(s, "duct_gain", 1)) p.prop.duct_gain = (*v)[0];
    note(fmt("prop: static CT %.4f", p.prop.ct0 * p.prop.ct_scale) + fmt(", CP %.4f", p.prop.cp0 * p.prop.cp_scale) +
         fmt(", zero thrust at J = %.2f (blade element)", p.prop.j_zero_thrust) +
         fmt(", duct +%.0f %% static thrust", p.prop.duct_gain * 100.0));

    // Battery.
    p.battery.cells = s.battery.cells;
    p.battery.chemistry = chemistryFrom(s.battery.chemistry);
    p.battery.capacity_mah = s.battery.capacity_mah;
    p.battery.mass_kg = s.battery.mass_g / 1000.0;
    p.battery.r_cell_ohm = 11.7 / s.battery.capacity_mah;  // about 18 mOhm for a good 650 mAh cell
    p.battery.r_wiring_ohm = connectorResistance(s.battery.connector);
    p.battery.rc_r_ohm_per_cell = 0.55 * p.battery.r_cell_ohm;
    p.battery.rc_tau_s = 5.0;
    p.battery.r_low_soc_gain = 2.0;  // fitted to a Pavo20 4S LiHV flash log (validation/pavo20)
    if (const auto* v = advanced(s, "battery_r_cell_ohm", 1)) p.battery.r_cell_ohm = (*v)[0];
    if (const auto* v = advanced(s, "battery_r_wiring_ohm", 1)) p.battery.r_wiring_ohm = (*v)[0];
    if (const auto* v = advanced(s, "battery_rc_r_ohm_per_cell", 1)) p.battery.rc_r_ohm_per_cell = (*v)[0];
    if (const auto* v = advanced(s, "battery_rc_tau_s", 1)) p.battery.rc_tau_s = (*v)[0];
    if (const auto* v = advanced(s, "battery_r_low_soc_gain", 1)) p.battery.r_low_soc_gain = (*v)[0];
    note(fmt("battery: %.1f mOhm per cell", p.battery.r_cell_ohm * 1000.0) +
         fmt(", %.1f mOhm wiring", p.battery.r_wiring_ohm * 1000.0));

    // Body drag from the areas the airflow meets along each axis (Cd about 1, bluff
    // bodies at these Reynolds numbers). The prop discs are not body area: their drag is
    // in the prop table and the rotor aero. Estimates until fitted.
    {
        const bool ducted = s.frame.ducts != "none";
        const double diag = s.frame.size_mm / 1000.0;
        const double side_span = diag / std::sqrt(2.0);  // motor to motor along x or y
        double bl = 0.0;
        double bw = 0.0;
        double bh = 0.0;
        batteryDims(s, bl, bw, bh);
        double ring_band = 0.0;  // duct rings seen edge-on (two rows overlap)
        double ring_top = 0.0;   // duct lips seen from above
        double frame_side = 0.0;
        if (ducted) {
            const double width = side_span + 2.0 * (prop_r + 0.002);
            ring_band = width * 0.020;  // duct ring height
            ring_top = 4.0 * 2.0 * kPi * (prop_r + 0.001) * 0.003;
        } else {
            frame_side = 2.0 * 0.014 * 0.012 + 0.004 * side_span;  // two motors and an arm
        }
        const double canopy = 0.02 * 0.02;
        const double front = ring_band + frame_side + bw * bh + canopy;
        const double lateral = ring_band + frame_side + bl * bh + 1.5 * canopy;
        const double plate = 0.4 * diag;
        const double top = bl * bw + 0.25 * plate * plate + ring_top;
        const double q = 0.5 * kAirDensitySeaLevel;
        p.aero.drag_quadratic = Vec3{q * 1.05 * front, q * 1.05 * lateral, q * 1.1 * top};
        p.aero.drag_linear = {};

        // Rotor aero: ducts turn the whole disc flow and add the lip moment.
        p.aero.ducted = ducted;
        p.aero.ram_drag_factor = ducted ? 1.0 : 0.5;
        p.aero.lip_moment_coeff = ducted ? 0.3 : 0.1;
        p.aero.rotor_drag_coeff = 2.0e-5 * (s.prop.diameter_mm / 55.88) * (s.prop.blades / 3.0);
        p.aero.rotor_spacing_side_m = side_span;
        p.aero.rotor_spacing_diag_m = diag;
        note(fmt3("body drag areas: front %.1f, side %.1f, top %.1f cm^2", front * 1e4, lateral * 1e4, top * 1e4));
    }
    if (const auto* v = advanced(s, "drag_linear", 3)) p.aero.drag_linear = {(*v)[0], (*v)[1], (*v)[2]};
    if (const auto* v = advanced(s, "drag_quadratic", 3)) p.aero.drag_quadratic = {(*v)[0], (*v)[1], (*v)[2]};
    if (const auto* v = advanced(s, "rotor_drag_coeff", 1)) p.aero.rotor_drag_coeff = (*v)[0];
    if (const auto* v = advanced(s, "ram_drag_factor", 1)) p.aero.ram_drag_factor = (*v)[0];
    if (const auto* v = advanced(s, "translational_lift_share", 1)) p.aero.translational_lift_share = (*v)[0];
    if (const auto* v = advanced(s, "lip_moment_coeff", 1)) p.aero.lip_moment_coeff = (*v)[0];
    if (const auto* v = advanced(s, "lip_moment_speed_ms", 1)) p.aero.lip_moment_speed_ms = (*v)[0];
    if (const auto* v = advanced(s, "lip_moment_side_share", 1)) p.aero.lip_moment_side_share = (*v)[0];
    if (const auto* v = advanced(s, "vrs_thrust_loss", 1)) p.aero.vrs_thrust_loss = (*v)[0];
    if (const auto* v = advanced(s, "vrs_thrust_noise", 1)) p.aero.vrs_thrust_noise = (*v)[0];
    if (const auto* v = advanced(s, "ceiling_effect_coeff", 1)) p.aero.ceiling_effect_coeff = (*v)[0];
    if (const auto* v = advanced(s, "wall_effect_coeff", 1)) p.aero.wall_effect_coeff = (*v)[0];
    if (const auto* v = advanced(s, "ground_effect_kb", 1)) p.aero.ground_effect_kb = (*v)[0];

    p.esc.active_braking = true;
    p.esc.dead_duty = 0.075;  // fitted to Simon's Pavo20 logs (validation/pavo20/2026-12-03)
    if (const auto* v = advanced(s, "esc_dead_duty", 1)) p.esc.dead_duty = (*v)[0];
    if (const auto* v = advanced(s, "esc_command_delay_us", 1)) p.esc.command_delay_s = (*v)[0] * 1e-6;

    // IMU: vibration amplitudes are given at hover rpm.
    p.sensors.blades = s.prop.blades;
    p.sensors.reference_rpm = deriveStats(p).hover_rpm;
    if (const auto* v = advanced(s, "vibration_scale", 1)) {
        const double k = (*v)[0];
        p.sensors.gyro_vib_1x *= k;
        p.sensors.gyro_vib_blade *= k;
        p.sensors.accel_vib_1x *= k;
        p.sensors.accel_vib_blade *= k;
        p.sensors.gyro_vib_broadband *= k;
        p.sensors.accel_vib_broadband *= k;
    }
    if (const auto* v = advanced(s, "frame_resonance_hz", 1)) p.sensors.frame_resonance_hz = (*v)[0];

    applyBuildVariation(s, p, note);
    return p;
}

}  // namespace fpv
