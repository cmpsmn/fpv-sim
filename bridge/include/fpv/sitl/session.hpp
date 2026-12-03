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

/// CLI setup fpv-sim needs: ARM on AUX1, ANGLE on AUX2, telemetry from the sim, and the
/// OSD over MSP DisplayPort on UART2.
std::vector<std::string> defaultSetupCommands();

class LockstepSession {
public:
    static constexpr double kDt = 1.0 / 8000.0;  // physics and Betaflight gyro/PID rate
    static constexpr int kRcDivider = 16;        // RC packets at 500 Hz

    LockstepSession(const DroneParams& params, std::string sitl_bin, std::filesystem::path workdir);

    /// False if the UDP ports are taken (another sim running).
    [[nodiscard]] bool linkOk() const { return link_.ok(); }

    /// Runs `commands` plus "save" in the CLI unless the workdir already holds a firmware
    /// configured with exactly these commands. Leaves SITL stopped.
    bool ensureConfigured(const std::vector<std::string>& commands, std::string& error);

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
    [[nodiscard]] Drone& drone() { return drone_; }
    [[nodiscard]] const Drone& drone() const { return drone_; }
    [[nodiscard]] const MotorOutputs& motors() const { return motors_; }
    [[nodiscard]] const std::filesystem::path& workdir() const { return workdir_; }
    /// CLI output of the last configuration run (empty if it was skipped).
    [[nodiscard]] const std::string& cliTranscript() const { return cli_transcript_; }
    /// Betaflight's OSD as last drawn (connects to UART2 once SITL runs).
    [[nodiscard]] const OsdScreen& osd() const { return osd_; }

    /// Level at the origin with the lowest point of the drone on the floor (z = 0).
    [[nodiscard]] RigidState restingAtOrigin() const;

private:
    bool boot(std::string& error);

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
    OsdScreen osd_;
};

}  // namespace fpv::sitl
