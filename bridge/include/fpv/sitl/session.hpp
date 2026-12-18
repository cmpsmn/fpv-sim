#pragma once

// Lockstep session: the SITL process, the UDP link, the drone and the sim clock in one
// place, so every front end (headless test, Godot) drives Betaflight the same way.
// Single-threaded. SimRunner runs one on its own thread for interactive use.

#include <array>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "fpv/drone.hpp"
#include "fpv/sitl/link.hpp"
#include "fpv/sitl/osd.hpp"

namespace fpv::sitl {

/// RC channels in Betaflight's default AETR order, 1000..2000 us.
using RcChannels = std::array<uint16_t, 16>;

/// Sticks centred, throttle and every AUX switch low.
RcChannels neutralRc();

/// CLI setup fpv-sim needs: telemetry from the sim and the OSD over MSP DisplayPort on
/// UART2, plus (with `default_modes`) ARM on AUX1 and ANGLE on AUX2 for a drone whose own
/// settings assign no modes.
std::vector<std::string> defaultSetupCommands(bool default_modes = true);

/// CLI commands that take a flight controller configured with `before` to `after` without
/// a reset: the lines of `after` that are new or changed, each under the PID and rate
/// profile it sits in, then the profile selection of `after`. Settings changed in the
/// Betaflight App since `before` was applied stay as they are, unless `after` changes the
/// same line. Empty when nothing changed.
std::vector<std::string> cliChanges(const std::vector<std::string>& before, const std::vector<std::string>& after);

class LockstepSession {
public:
    static constexpr double kDt = 1.0 / 8000.0;  // physics and Betaflight gyro/PID rate
    static constexpr int kRcDivider = 16;        // RC packets at 500 Hz

    LockstepSession(const DroneParams& params, std::string sitl_bin, std::filesystem::path workdir);

    /// False if the UDP ports are taken (another sim running).
    [[nodiscard]] bool linkOk() const { return link_.ok(); }

    /// Brings the workdir's flight controller (its EEPROM) to `commands`, then leaves SITL
    /// stopped. Like a real flight controller, the EEPROM is kept between runs: a new one
    /// starts from Betaflight's defaults plus `commands`; an existing one only gets the
    /// lines that changed since the last run (cliChanges), so what the pilot set in the
    /// Betaflight App stays. Deleting eeprom.bin resets it to `commands`.
    bool ensureConfigured(const std::vector<std::string>& commands, std::string& error);

    /// Starts SITL again after it rebooted itself (the App's "Save and reboot"), keeping
    /// the drone where it is, like a flight controller rebooting on the bench.
    bool reboot(std::string& error);
    /// True when SITL exited by itself with status 0 (Betaflight's systemReset).
    [[nodiscard]] bool rebooted() const { return proc_ && proc_->exitCode() == 0; }

    /// Starts SITL for flight and waits until its main loop answers. Sim time restarts at 0.
    bool start(std::string& error);

    /// One physics step in lockstep with the firmware. Returns false on a slip (no reply
    /// within `timeout_ms`; the previous motor outputs are reused).
    bool step(const RcChannels& rc, int timeout_ms = 50);

    /// Puts the drone back at `s` (on the floor) with a full battery. SITL keeps running.
    void resetDrone(const RigidState& s);

    void stop();
    [[nodiscard]] bool running();

    [[nodiscard]] double time() const { return t_; }
    [[nodiscard]] long steps() const { return steps_; }
    [[nodiscard]] long slips() const { return slips_; }
    /// Betaflight's battery cell count (MSP_BATTERY_STATE over the OSD link), asked again
    /// every 0.1 s of sim time. -1 until it answers; 0 while it hasn't detected the pack.
    int batteryCells();
    [[nodiscard]] Drone& drone() { return drone_; }
    [[nodiscard]] const Drone& drone() const { return drone_; }
    [[nodiscard]] const MotorOutputs& motors() const { return motors_; }
    [[nodiscard]] const std::filesystem::path& workdir() const { return workdir_; }
    /// CLI output of the last configuration run (empty if it was skipped).
    [[nodiscard]] const std::string& cliTranscript() const { return cli_transcript_; }
    /// Betaflight's OSD as last drawn (connects to UART2 once SITL runs).
    [[nodiscard]] const OsdScreen& osd() const { return osd_; }

    /// Level at the spawn point (the origin unless set) with the lowest point of the drone
    /// on the ground there.
    [[nodiscard]] RigidState restingAtOrigin() const;
    /// Where the drone starts: a point on the map's floor (world NED) and its heading
    /// (radians, clockwise from north). Takes effect at the next reset.
    void setSpawn(const Vec3& ground, double yaw) {
        spawn_ = ground;
        spawn_yaw_ = yaw;
    }

private:
    bool boot(std::string& error, bool keep_drone = false);

    Vec3 spawn_{};
    double spawn_yaw_ = 0.0;

    std::string sitl_bin_;
    std::filesystem::path workdir_;
    SitlLink link_;
    std::unique_ptr<SitlProcess> proc_;
    Drone drone_;
    MotorOutputs motors_;
    double t_ = 0.0;
    long steps_ = 0;
    long slips_ = 0;
    std::string cli_transcript_;
    MspClient osd_link_;
    static constexpr uint8_t kMspBatteryState = 130;
    int battery_cells_ = -1;
    long battery_asked_ = -100000;
    OsdScreen osd_;
};

}  // namespace fpv::sitl
