#include "fpv/sitl/link.hpp"

#include <cmath>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <thread>

namespace fpv::sitl {

// ---------------------------------------------------------------- UdpSocket

UdpSocket::UdpSocket() : fd_(net::udpSocket()) {}

UdpSocket::~UdpSocket() { net::close(fd_); }

bool UdpSocket::bind(uint16_t port) {
    if (fd_ == net::kNoSocket) {
        return false;
    }
    net::setReuseAddr(fd_);
    return net::bindLocal(fd_, port);
}

bool UdpSocket::sendTo(uint16_t port, const void* data, std::size_t size) {
    return net::sendTo(fd_, port, data, size) == static_cast<long>(size);
}

long UdpSocket::receive(void* data, std::size_t size, int timeout_ms) {
    net::PollEntry p{fd_, net::kPollIn, 0};
    if (net::poll(&p, 1, timeout_ms) <= 0) {
        return -1;
    }
    return net::recv(fd_, data, size);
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
    p.battery_voltage = r.battery_v;
    p.battery_current = r.battery_a;
    for (int i = 0; i < kMotorCount; ++i) {
        p.motor_rpm[i] = r.motor_rpm[static_cast<std::size_t>(i)];
    }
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
        const long n = raw_rx_.receive(&raw, sizeof(raw), static_cast<int>(std::max<long long>(0, static_cast<long long>(left.count()))));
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
        // A negative value: the motor is to spin reversed (crash flip, patch 0005).
        const double v = static_cast<double>(raw.pwm_output_raw[idx]);
        const double c = clamp((std::fabs(v) - raw_min) / (raw_max - raw_min), 0.0, 1.0);
        out.cmd[idx] = v < 0.0 ? -c : c;
    }
    return true;
}

void SitlLink::sendRc(double sim_time, const std::array<uint16_t, 16>& channels) {
    RcPacket p{};
    p.timestamp = sim_time;
    std::memcpy(p.channels, channels.data(), sizeof(p.channels));
    tx_.sendTo(kPortRc, &p, sizeof(p));
}

// ---------------------------------------------------------------- CliSession

CliSession::~CliSession() { net::close(fd_); }

void CliSession::begin(uint16_t port, std::vector<std::string> commands) {
    port_ = port;
    commands_ = std::move(commands);
    next_ = 0;
    buffer_.clear();
    state_ = State::Connecting;
}

namespace {

/// Starts a non-blocking TCP connection to 127.0.0.1:`port`. Returns the socket (or
/// kNoSocket on failure) and whether it is still connecting.
net::Socket startTcp(uint16_t port, bool& connecting) {
    connecting = false;
    const net::Socket s = net::tcpSocket();
    if (s == net::kNoSocket) {
        return s;
    }
    const int r = net::connectStart(s, port);
    if (r < 0) {
        net::close(s);
        return net::kNoSocket;
    }
    net::setNoDelay(s);
    connecting = r == 0;
    return s;
}

}  // namespace

bool CliSession::connect() {
    if (fd_ == net::kNoSocket) {
        fd_ = startTcp(port_, connecting_);
        if (fd_ == net::kNoSocket) {
            return false;
        }
    }
    if (connecting_) {
        const int r = net::connectCheck(fd_);
        if (r < 0) {
            net::close(fd_);
            fd_ = net::kNoSocket;
            connecting_ = false;
            return false;
        }
        connecting_ = r == 0;
    }
    return !connecting_;
}

void CliSession::sendLine(const std::string& s) {
    const std::string line = s + "\r\n";
    net::send(fd_, line.data(), line.size());
}

bool CliSession::poll() {
    switch (state_) {
        case State::Idle:
        case State::Done:
            return state_ == State::Done;
        case State::Connecting:
            if (fd_ == net::kNoSocket && ++connect_attempts_ % 200 != 1) {
                return false;  // retry occasionally while SITL boots
            }
            if (connect()) {
                net::send(fd_, "#", 1);  // enter CLI mode
                state_ = State::WaitPrompt;
            }
            return false;
        case State::WaitPrompt: {
            char tmp[1024];
            const long n = net::recv(fd_, tmp, sizeof(tmp));
            if (n > 0) {
                buffer_.append(tmp, static_cast<std::size_t>(n));
                transcript_.append(tmp, static_cast<std::size_t>(n));
            } else if (n == 0) {
                // Connection closed: after "save" the firmware stores and exits.
                state_ = State::Done;
                return true;
            } else if (!net::wouldBlock()) {
                // Windows may report the firmware's exit as a reset (an error) rather than
                // an orderly close. Only after "save" is that the end.
                const int err = net::lastError();
                transcript_ += "\n[connection error " + std::to_string(err) + "]\n";
                if (next_ >= commands_.size()) {
                    state_ = State::Done;
                    return true;
                }
                // Lost mid-way: connect again and send everything from the start.
                net::close(fd_);
                fd_ = net::kNoSocket;
                connecting_ = false;
                next_ = 0;
                buffer_.clear();
                state_ = State::Connecting;
                return false;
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

// ---------------------------------------------------------------- MspClient

MspClient::~MspClient() { close(); }

void MspClient::close() {
    net::close(fd_);
    fd_ = net::kNoSocket;
    connecting_ = false;
    pending_.clear();
    buf_.clear();
}

bool MspClient::connect(uint16_t port) {
    close();
    fd_ = startTcp(port, connecting_);
    return fd_ != net::kNoSocket;
}

void MspClient::request(uint8_t cmd) {
    if (connecting()) {
        pending_.push_back(cmd);
        return;
    }
    if (!connected()) {
        return;
    }
    const uint8_t frame[6] = {'$', 'M', '<', 0, cmd, cmd};  // size 0; checksum = size ^ cmd
    net::send(fd_, frame, sizeof(frame));
}

void MspClient::poll() {
    if (fd_ == net::kNoSocket) {
        return;
    }
    if (connecting_) {
        const int r = net::connectCheck(fd_);
        if (r < 0) {
            close();  // nobody listening yet: the caller tries again later
            return;
        }
        if (r == 0) {
            return;
        }
        connecting_ = false;
        const std::vector<uint8_t> queued = std::move(pending_);
        pending_.clear();
        for (const uint8_t cmd : queued) {
            request(cmd);
        }
    }
    uint8_t tmp[1024];
    while (true) {
        const long n = net::recv(fd_, tmp, sizeof(tmp));
        if (n == 0 || (n < 0 && !net::wouldBlock())) {
            close();  // SITL went away
            break;
        }
        if (n < 0) {
            break;
        }
        feed(tmp, static_cast<std::size_t>(n));
    }
}

void MspClient::feed(const uint8_t* data, std::size_t n) {
    buf_.insert(buf_.end(), data, data + n);
    std::size_t i = 0;
    while (true) {
        // Find "$M>" (or "$M!" for an error reply).
        while (i + 3 <= buf_.size() && !(buf_[i] == '$' && buf_[i + 1] == 'M' && (buf_[i + 2] == '>' || buf_[i + 2] == '!'))) {
            ++i;
        }
        if (i + 5 > buf_.size()) {
            break;
        }
        const uint8_t size = buf_[i + 3];
        const uint8_t cmd = buf_[i + 4];
        if (i + 6 + size > buf_.size()) {
            break;  // incomplete
        }
        uint8_t check = size ^ cmd;
        for (std::size_t k = 0; k < size; ++k) {
            check ^= buf_[i + 5 + k];
        }
        if (check == buf_[i + 5 + size] && buf_[i + 2] == '>') {
            if (on_frame) {
                on_frame(cmd, buf_.data() + i + 5, size);
            }
            replies_[cmd] = std::vector<uint8_t>(buf_.begin() + static_cast<long>(i) + 5,
                                                 buf_.begin() + static_cast<long>(i) + 5 + size);
            i += 6 + size;
        } else {
            i += 1;  // bad checksum or error reply: resync
        }
    }
    buf_.erase(buf_.begin(), buf_.begin() + static_cast<long>(std::min(i, buf_.size())));
}

const std::vector<uint8_t>* MspClient::reply(uint8_t cmd) const {
    const auto it = replies_.find(cmd);
    return it == replies_.end() ? nullptr : &it->second;
}

namespace {

uint32_t readLe(const std::vector<uint8_t>& p, std::size_t at, int bytes) {
    uint32_t v = 0;
    for (int b = 0; b < bytes; ++b) {
        v |= static_cast<uint32_t>(p[at + static_cast<std::size_t>(b)]) << (8 * b);
    }
    return v;
}

}  // namespace

bool parseMspAnalog(const std::vector<uint8_t>& p, MspAnalog& out) {
    if (p.size() < 9) {
        return false;
    }
    out.mah = readLe(p, 1, 2);
    out.current = static_cast<int16_t>(readLe(p, 5, 2)) / 100.0;
    out.voltage = readLe(p, 7, 2) / 100.0;
    return true;
}

bool parseMspMotorTelemetry(const std::vector<uint8_t>& p, MspMotorTelemetry& out) {
    if (p.empty()) {
        return false;
    }
    constexpr std::size_t kStride = 13;  // rpm u32, invalid u16, temp u8, V u16, I u16, mAh u16
    const int count = std::min<int>(p[0], 8);
    if (p.size() < 1 + kStride * static_cast<std::size_t>(count)) {
        return false;
    }
    out.count = count;
    for (int m = 0; m < count; ++m) {
        const std::size_t at = 1 + kStride * static_cast<std::size_t>(m);
        out.rpm[static_cast<std::size_t>(m)] = readLe(p, at, 4);
        out.invalid_percent[static_cast<std::size_t>(m)] = readLe(p, at + 4, 2) / 100.0;
    }
    return true;
}

}  // namespace fpv::sitl
