#pragma once

// Lockstep link to a Betaflight SITL process (built with third_party/betaflight-patches).
//
// Each step the simulator sends one FdmPacket stamped with sim time and waits for the
// motor reply. The patched SITL advances its clock to the packet's timestamp, runs every
// task due at that time, and replies once its scheduler is idle. So the firmware and the
// physics never drift apart, however slow or fast the host is.

#include <array>
#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <vector>

#include "fpv/drone.hpp"
#include "fpv/sitl/net.hpp"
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
    net::Socket fd_ = net::kNoSocket;
};

/// Builds the FDM packet Betaflight expects from the drone's state and sensors.
FdmPacket makeFdmPacket(const Drone& drone, double sim_time);

struct MotorOutputs {
    std::array<double, kMotorCount> cmd{};  ///< 0..1 per motor, Betaflight order; negative = reversed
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
/// eeprom.bin). POSIX fork/exec, or CreateProcess on Windows (where the SITL is a Cygwin
/// build, betaflight_SITL.exe with cygwin1.dll beside it). On Windows the child is put in a
/// job object, so it ends with the game even when the game crashes.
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
    /// Exit status once the process ended by itself, -1 before that or after a signal.
    [[nodiscard]] int exitCode() const { return exit_code_; }

private:
#ifdef _WIN32
    void* process_ = nullptr;  // HANDLE
    void* job_ = nullptr;      // HANDLE
#else
    int pid_ = -1;
#endif
    int exit_code_ = -1;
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
    /// Non-blocking: starts or continues the connection; true once it is up.
    bool connect();
    void sendLine(const std::string& s);

    net::Socket fd_ = net::kNoSocket;
    bool connecting_ = false;
    uint16_t port_ = 0;
    State state_ = State::Idle;
    std::vector<std::string> commands_;
    std::size_t next_ = 0;
    std::string buffer_;
    std::string transcript_;
    int connect_attempts_ = 0;
};

/// Minimal MSP v1 client on the SITL's TCP UART. Unlike the CLI it works while armed.
class MspClient {
public:
    MspClient() = default;
    ~MspClient();
    MspClient(const MspClient&) = delete;
    MspClient& operator=(const MspClient&) = delete;

    /// Starts connecting without blocking; false when it failed at once. connected() turns
    /// true once poll() sees the connection up.
    bool connect(uint16_t port);
    void close();
    [[nodiscard]] bool connected() const { return fd_ != net::kNoSocket && !connecting_; }
    /// A connection is being set up (see connect); poll() finishes it.
    [[nodiscard]] bool connecting() const { return fd_ != net::kNoSocket && connecting_; }
    /// Called for every complete frame from the firmware (replies and pushed messages
    /// such as MSP_DISPLAYPORT), in order.
    std::function<void(uint8_t cmd, const uint8_t* payload, std::size_t size)> on_frame;
    /// Sends a request without payload (queued while the connection is being set up).
    void request(uint8_t cmd);
    /// Reads what has arrived; complete replies are kept by command (latest wins).
    void poll();
    /// Feeds raw bytes to the frame parser (used by poll, exposed for tests).
    void feed(const uint8_t* data, std::size_t n);
    /// The latest reply to `cmd`, or nullptr.
    [[nodiscard]] const std::vector<uint8_t>* reply(uint8_t cmd) const;

    static constexpr uint8_t kAnalog = 110;
    static constexpr uint8_t kMotorTelemetry = 139;

private:
    net::Socket fd_ = net::kNoSocket;
    bool connecting_ = false;
    std::vector<uint8_t> pending_;  ///< requests made while connecting
    std::vector<uint8_t> buf_;
    std::map<uint8_t, std::vector<uint8_t>> replies_;
};

/// MSP_ANALOG: the firmware's battery view.
struct MspAnalog {
    double voltage = 0.0;  ///< V
    double current = 0.0;  ///< A
    double mah = 0.0;
};
bool parseMspAnalog(const std::vector<uint8_t>& payload, MspAnalog& out);

/// MSP_MOTOR_TELEMETRY: RPM per motor as Betaflight decoded it from DShot telemetry.
struct MspMotorTelemetry {
    int count = 0;
    std::array<double, 8> rpm{};
    std::array<double, 8> invalid_percent{};
};
bool parseMspMotorTelemetry(const std::vector<uint8_t>& payload, MspMotorTelemetry& out);

}  // namespace fpv::sitl
