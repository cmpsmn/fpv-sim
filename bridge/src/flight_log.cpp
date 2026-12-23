#include "fpv/sitl/flight_log.hpp"

#include <algorithm>
#include <cmath>
#include <ctime>
#include <string>
#include <system_error>
#include <vector>

namespace fpv::sitl {

bool FlightLog::open(const std::filesystem::path& dir) {
    close();
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    // Drop the oldest beyond kKeep - 1, so the new one makes kKeep.
    std::vector<std::filesystem::path> old;
    for (const auto& e : std::filesystem::directory_iterator(dir, ec)) {
        if (e.path().extension() == ".csv" && e.path().filename().string().rfind("flight-", 0) == 0) {
            old.push_back(e.path());
        }
    }
    std::sort(old.begin(), old.end());
    for (std::size_t i = 0; i + (kKeep - 1) < old.size(); ++i) {
        std::filesystem::remove(old[i], ec);
    }
    char name[64];
    const std::time_t now = std::time(nullptr);
    std::tm tm{};
#ifdef _WIN32
    localtime_s(&tm, &now);
#else
    localtime_r(&now, &tm);
#endif
    std::strftime(name, sizeof(name), "flight-%Y%m%d-%H%M%S", &tm);
    path_ = dir / (std::string(name) + ".csv");
    for (int n = 2; std::filesystem::exists(path_); ++n) {
        path_ = dir / (std::string(name) + "-" + std::to_string(n) + ".csv");
    }
    f_ = std::fopen(path_.string().c_str(), "w");
    if (f_ == nullptr) {
        return false;
    }
    std::fputs("time_s,armed,vbat_v,ibat_a,mah,"
               "motor1,motor2,motor3,motor4,rpm1,rpm2,rpm3,rpm4,"
               "roll_deg,pitch_deg,yaw_deg,gyro_roll_dps,gyro_pitch_dps,gyro_yaw_dps,"
               "x_m,y_m,alt_m,vx_ms,vy_ms,vz_up_ms,"
               "rc_roll,rc_pitch,rc_throttle,rc_yaw,aux1,aux2,aux3,aux4,aux5,"
               "contacts,impacts,slips\n",
               f_);
    next_ = 0.0;
    return true;
}

void FlightLog::close() {
    if (f_ != nullptr) {
        std::fclose(f_);
        f_ = nullptr;
    }
}

void FlightLog::sample(double t, const Drone& d, const MotorOutputs& m, const std::array<uint16_t, 16>& rc,
                       long slips) {
    if (f_ == nullptr || t < next_) {
        return;
    }
    next_ = t + kInterval;
    const RigidState& s = d.state();
    const Quat& q = s.attitude;
    // Body FRD in world NED: roll, pitch, yaw (deg).
    const double roll = std::atan2(2.0 * (q.w * q.x + q.y * q.z), 1.0 - 2.0 * (q.x * q.x + q.y * q.y));
    const double pitch = std::asin(clamp(2.0 * (q.w * q.y - q.z * q.x), -1.0, 1.0));
    const double yaw = std::atan2(2.0 * (q.w * q.z + q.x * q.y), 1.0 - 2.0 * (q.y * q.y + q.z * q.z));
    constexpr double deg = 180.0 / kPi;
    const SensorReadings& sn = d.sensors();
    std::fprintf(f_, "%.4f,%d,%.3f,%.2f,%.1f,%.4f,%.4f,%.4f,%.4f,%.0f,%.0f,%.0f,%.0f,", t,
                 std::fabs(m.raw[0]) > 1000.5F ? 1 : 0, sn.battery_v, sn.battery_a, d.battery().consumedMah(),
                 m.cmd[0], m.cmd[1], m.cmd[2], m.cmd[3], sn.motor_rpm[0], sn.motor_rpm[1], sn.motor_rpm[2],
                 sn.motor_rpm[3]);
    std::fprintf(f_, "%.2f,%.2f,%.2f,%.1f,%.1f,%.1f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,", roll * deg, pitch * deg,
                 yaw * deg, s.rates.x * deg, s.rates.y * deg, s.rates.z * deg, s.position.x, s.position.y,
                 -s.position.z, s.velocity.x, s.velocity.y, -s.velocity.z);
    std::fprintf(f_, "%u,%u,%u,%u,%u,%u,%u,%u,%u,%zu,%ld,%ld\n", rc[0], rc[1], rc[2], rc[3], rc[4], rc[5], rc[6],
                 rc[7], rc[8], d.contacts().size(), d.impacts(), slips);
}

}  // namespace fpv::sitl
