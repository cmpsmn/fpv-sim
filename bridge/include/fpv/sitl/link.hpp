#pragma once

// Lockstep link to a Betaflight SITL process (built with third_party/betaflight-patches).
//
// Each step the simulator sends one FdmPacket stamped with sim time and waits for the
// motor reply. The patched SITL advances its clock to the packet's timestamp, runs every
// task due at that time, and replies once its scheduler is idle. So the firmware and the
// physics never drift apart, however slow or fast the host is.

#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "fpv/drone.hpp"
#include "fpv/sitl/packets.hpp"

namespace fpv::sitl {

/// Non-blocking UDP socket bound to 127.0.0.1 (M3: nothing leaves the machine).
class UdpSocket {
public:
    UdpSocket();
    ~UdpSocket();
    UdpSocket(const UdpSocket&) = delete;
    UdpSocket& operator=(const UdpSocket&) = delete;

    bool bind(uint16_t port);
    bool sendTo(uint16_t port, const void* data, std::size_t size);
    /// Waits up to `timeout_ms` (0 = poll) and returns the bytes received, or -1.
    long receive(void* data, std::size_t size, int timeout_ms);

private:
    int fd_ = -1;
};

/// Builds the FDM packet Betaflight expects from the drone's state and sensors.
FdmPacket makeFdmPacket(const Drone& drone, double sim_time);

struct MotorOutputs {
    std::array<double, kMotorCount> cmd{};  ///< 0..1 per motor, Betaflight order
    std::array<float, kMotorCount> raw{};   ///< raw firmware values
    uint16_t motor_count = 0;
};

class SitlLink {
public:
    SitlLink();
    [[nodiscard]] bool ok() const { return ok_; }

    /// Sends the state and waits for the motor reply. Returns false on timeout, in which
    /// case `out` keeps its previous values (the caller counts this as a lockstep slip).
    bool exchange(const FdmPacket& fdm, MotorOutputs& out, int timeout_ms = 50);

    void sendRc(double sim_time, const std::array<uint16_t, 16>& channels);

    /// Raw PWM value range used to map firmware output to 0..1.
    double raw_min = 1000.0;
    double raw_max = 2000.0;

private:
    UdpSocket tx_;
    UdpSocket raw_rx_;
    UdpSocket pwm_rx_;
    bool ok_ = false;
};

/// Runs a SITL binary as a child process with its own working directory (where it keeps
/// eeprom.bin). POSIX only for now; Windows comes with the Steam build.
class SitlProcess {
public:
    SitlProcess() = default;
    ~SitlProcess();
    SitlProcess(const SitlProcess&) = delete;
    SitlProcess& operator=(const SitlProcess&) = delete;

    bool start(const std::string& binary, const std::string& workdir, const std::string& log_path);
    [[nodiscard]] bool running();
    /// Waits up to `timeout_ms` for the process to exit by itself.
    bool waitExit(int timeout_ms);
    void stop();

private:
    int pid_ = -1;
};

/// Drives the Betaflight CLI over the SITL's TCP UART without blocking, so the caller can
/// keep stepping the lockstep loop (the firmware only runs when we send packets).
class CliSession {
public:
    CliSession() = default;
    ~CliSession();
    CliSession(const CliSession&) = delete;
    CliSession& operator=(const CliSession&) = delete;

    /// Queue commands; "save" at the end makes the firmware store and exit.
    void begin(uint16_t port, std::vector<std::string> commands);
    /// Call every step. Returns true once every command was sent and answered.
    bool poll();
    [[nodiscard]] bool done() const { return state_ == State::Done; }
    [[nodiscard]] const std::string& transcript() const { return transcript_; }

private:
    enum class State { Idle, Connecting, WaitPrompt, Done };
    bool connect();
    void sendLine(const std::string& s);

    int fd_ = -1;
    uint16_t port_ = 0;
    State state_ = State::Idle;
    std::vector<std::string> commands_;
    std::size_t next_ = 0;
    std::string buffer_;
    std::string transcript_;
    int connect_attempts_ = 0;
};

}  // namespace fpv::sitl
