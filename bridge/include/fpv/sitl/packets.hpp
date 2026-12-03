#pragma once

#include <cstdint>
#include <type_traits>

namespace fpv::sitl {

inline constexpr uint16_t kPortPwmRaw = 9001;  // SITL -> Sim, ServoPacketRaw
inline constexpr uint16_t kPortPwm = 9002;     // SITL -> Sim, ServoPacket
inline constexpr uint16_t kPortState = 9003;   // Sim -> SITL, FdmPacket
inline constexpr uint16_t kPortRc = 9004;      // Sim -> SITL, RcPacket
inline constexpr uint16_t kPortUart1 = 5761;  // CLI and MSP (Configurator)
inline constexpr uint16_t kPortUart2 = 5762;  // MSP DisplayPort (OSD)

// Sim -> SITL, UDP port 9003. 192 bytes (144 in stock SITL, which still accepts that).
struct FdmPacket {
    double timestamp;
    double imu_angular_velocity_rpy[3];
    double imu_linear_acceleration_xyz[3];
    double imu_orientation_quat[4];
    double velocity_xyz[3];
    double position_xyz[3];
    double pressure;
    // fpv-sim extension (third_party/betaflight-patches/0002-sitl-sensors.patch).
    double battery_voltage;  ///< V
    double battery_current;  ///< A
    double motor_rpm[4];     ///< Betaflight motor order
};

// Sim -> SITL, UDP port 9004. 40 bytes.
struct RcPacket {
    double timestamp;
    uint16_t channels[16];
};

// SITL -> Sim, UDP port 9002. 16 bytes.
struct ServoPacket {
    float motor_speed[4];
};

// SITL -> Sim, UDP port 9001. 68 bytes.
struct ServoPacketRaw {
    uint16_t motorCount;
    float pwm_output_raw[16];
};

static_assert(sizeof(FdmPacket) == 192);
static_assert(sizeof(RcPacket) == 40);
static_assert(sizeof(ServoPacket) == 16);
static_assert(sizeof(ServoPacketRaw) == 68);
static_assert(std::is_standard_layout_v<FdmPacket>);
static_assert(std::is_standard_layout_v<RcPacket>);
static_assert(std::is_standard_layout_v<ServoPacket>);
static_assert(std::is_standard_layout_v<ServoPacketRaw>);

}  // namespace fpv::sitl
