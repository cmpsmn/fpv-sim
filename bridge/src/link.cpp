#include "fpv/sitl/link.hpp"

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <thread>

namespace fpv::sitl {

namespace {

sockaddr_in localhost(uint16_t port) {
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_port = htons(port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return a;
}

}  // namespace

// ---------------------------------------------------------------- UdpSocket

UdpSocket::UdpSocket() { fd_ = ::socket(AF_INET, SOCK_DGRAM, 0); }

UdpSocket::~UdpSocket() {
    if (fd_ >= 0) {
        ::close(fd_);
    }
}

bool UdpSocket::bind(uint16_t port) {
    const int one = 1;
    ::setsockopt(fd_, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    const sockaddr_in a = localhost(port);
    return ::bind(fd_, reinterpret_cast<const sockaddr*>(&a), sizeof(a)) == 0;
}

bool UdpSocket::sendTo(uint16_t port, const void* data, std::size_t size) {
    const sockaddr_in a = localhost(port);
    return ::sendto(fd_, data, size, 0, reinterpret_cast<const sockaddr*>(&a), sizeof(a)) ==
           static_cast<ssize_t>(size);
}

long UdpSocket::receive(void* data, std::size_t size, int timeout_ms) {
    pollfd p{fd_, POLLIN, 0};
    if (::poll(&p, 1, timeout_ms) <= 0) {
        return -1;
    }
    return ::recv(fd_, data, size, 0);
}

// ---------------------------------------------------------------- packets

FdmPacket makeFdmPacket(const Drone& drone, double sim_time) {
    const RigidState& s = drone.state();
    const SensorReadings& r = drone.sensors();
    FdmPacket p{};
    p.timestamp = sim_time;
    // SITL takes body rates and specific force in FRD and converts them to Betaflight's
    // own axes itself (it negates pitch and yaw rates, and all accelerometer axes).
    p.imu_angular_velocity_rpy[0] = r.gyro.x;
    p.imu_angular_velocity_rpy[1] = r.gyro.y;
    p.imu_angular_velocity_rpy[2] = r.gyro.z;
    p.imu_linear_acceleration_xyz[0] = r.accel.x;
    p.imu_linear_acceleration_xyz[1] = r.accel.y;
    p.imu_linear_acceleration_xyz[2] = r.accel.z;
    p.imu_orientation_quat[0] = s.attitude.w;
    p.imu_orientation_quat[1] = s.attitude.x;
    p.imu_orientation_quat[2] = s.attitude.y;
    p.imu_orientation_quat[3] = s.attitude.z;
    p.velocity_xyz[0] = s.velocity.x;
    p.velocity_xyz[1] = s.velocity.y;
    p.velocity_xyz[2] = s.velocity.z;
    p.position_xyz[0] = s.position.x;
    p.position_xyz[1] = s.position.y;
    p.position_xyz[2] = s.position.z;
    p.pressure = r.pressure_pa;
    return p;
}

// ---------------------------------------------------------------- SitlLink

SitlLink::SitlLink() { ok_ = raw_rx_.bind(kPortPwmRaw) && pwm_rx_.bind(kPortPwm); }

bool SitlLink::exchange(const FdmPacket& fdm, MotorOutputs& out, int timeout_ms) {
    tx_.sendTo(kPortState, &fdm, sizeof(fdm));
    ServoPacketRaw raw{};
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
    while (true) {
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(
            deadline - std::chrono::steady_clock::now());
        const long n = raw_rx_.receive(&raw, sizeof(raw), static_cast<int>(std::max<long>(0, left.count())));
        if (n == static_cast<long>(sizeof(raw))) {
            break;
        }
        if (left.count() <= 0) {
            return false;
        }
    }
    // The normalised packet on 9002 is sent alongside; drain it so the buffer stays empty.
    ServoPacket ignored{};
    while (pwm_rx_.receive(&ignored, sizeof(ignored), 0) > 0) {
    }

    out.motor_count = raw.motorCount;
    for (int i = 0; i < kMotorCount; ++i) {
        const auto idx = static_cast<std::size_t>(i);
        out.raw[idx] = raw.pwm_output_raw[idx];
        out.cmd[idx] = clamp((static_cast<double>(raw.pwm_output_raw[idx]) - raw_min) / (raw_max - raw_min), 0.0, 1.0);
    }
    return true;
}

void SitlLink::sendRc(double sim_time, const std::array<uint16_t, 16>& channels) {
    RcPacket p{};
    p.timestamp = sim_time;
    std::memcpy(p.channels, channels.data(), sizeof(p.channels));
    tx_.sendTo(kPortRc, &p, sizeof(p));
}

// ---------------------------------------------------------------- SitlProcess

SitlProcess::~SitlProcess() { stop(); }

bool SitlProcess::start(const std::string& binary, const std::string& workdir, const std::string& log_path) {
    const pid_t pid = ::fork();
    if (pid < 0) {
        return false;
    }
    if (pid == 0) {
        if (::chdir(workdir.c_str()) != 0) {
            ::_exit(126);
        }
        const int log = ::open(log_path.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (log >= 0) {
            ::dup2(log, STDOUT_FILENO);
            ::dup2(log, STDERR_FILENO);
            ::close(log);
        }
        // Argument 1 is the IP SITL sends motor outputs to.
        ::execl(binary.c_str(), binary.c_str(), "127.0.0.1", static_cast<char*>(nullptr));
        ::_exit(127);
    }
    pid_ = pid;
    return true;
}

bool SitlProcess::running() {
    if (pid_ <= 0) {
        return false;
    }
    int status = 0;
    if (::waitpid(pid_, &status, WNOHANG) == pid_) {
        pid_ = -1;
        return false;
    }
    return true;
}

bool SitlProcess::waitExit(int timeout_ms) {
    for (int waited = 0; waited < timeout_ms; waited += 5) {
        if (!running()) {
            return true;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return !running();
}

void SitlProcess::stop() {
    if (pid_ <= 0) {
        return;
    }
    ::kill(pid_, SIGTERM);
    if (!waitExit(500)) {
        ::kill(pid_, SIGKILL);
        int status = 0;
        ::waitpid(pid_, &status, 0);
    }
    pid_ = -1;
}

// ---------------------------------------------------------------- CliSession

CliSession::~CliSession() {
    if (fd_ >= 0) {
        ::close(fd_);
    }
}

void CliSession::begin(uint16_t port, std::vector<std::string> commands) {
    port_ = port;
    commands_ = std::move(commands);
    next_ = 0;
    buffer_.clear();
    state_ = State::Connecting;
}

bool CliSession::connect() {
    fd_ = ::socket(AF_INET, SOCK_STREAM, 0);
    const sockaddr_in a = localhost(port_);
    if (::connect(fd_, reinterpret_cast<const sockaddr*>(&a), sizeof(a)) != 0) {
        ::close(fd_);
        fd_ = -1;
        return false;
    }
    const int one = 1;
    ::setsockopt(fd_, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    ::fcntl(fd_, F_SETFL, ::fcntl(fd_, F_GETFL) | O_NONBLOCK);
    return true;
}

void CliSession::sendLine(const std::string& s) {
    const std::string line = s + "\r\n";
    ::send(fd_, line.data(), line.size(), 0);
}

bool CliSession::poll() {
    switch (state_) {
        case State::Idle:
        case State::Done:
            return state_ == State::Done;
        case State::Connecting:
            if (++connect_attempts_ % 200 != 1) {
                return false;  // retry occasionally while SITL boots
            }
            if (connect()) {
                ::send(fd_, "#", 1, 0);  // enter CLI mode
                state_ = State::WaitPrompt;
            }
            return false;
        case State::WaitPrompt: {
            char tmp[1024];
            const ssize_t n = ::recv(fd_, tmp, sizeof(tmp), 0);
            if (n > 0) {
                buffer_.append(tmp, static_cast<std::size_t>(n));
                transcript_.append(tmp, static_cast<std::size_t>(n));
            } else if (n == 0) {
                // Connection closed: after "save" the firmware stores and exits.
                state_ = State::Done;
                return true;
            }
            if (buffer_.size() >= 2 && buffer_.compare(buffer_.size() - 2, 2, "# ") == 0) {
                buffer_.clear();
                if (next_ < commands_.size()) {
                    sendLine(commands_[next_++]);
                } else {
                    state_ = State::Done;
                    return true;
                }
            }
            return false;
        }
    }
    return false;
}

}  // namespace fpv::sitl
