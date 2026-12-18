#pragma once

// WebSocket to TCP bridge for the Betaflight App.
//
// The App in a browser (app.betaflight.com) cannot open raw TCP sockets, but it connects
// to "ws://" addresses (Options: enable manual connection mode, then type the address in
// the port field). This bridge accepts WebSocket clients on 127.0.0.1 and pipes each one to
// SITL's UART1 (TCP 5761, MSP and CLI), so the App talks to the simulated flight
// controller as if it were plugged in over USB. Desktop builds of the App can also connect
// to tcp://127.0.0.1:5761 directly.
//
// While SITL reboots (the App's "Save and reboot") the upstream connection drops; the
// WebSocket is then closed, like a USB port disappearing, and the App reconnects.

#include <atomic>
#include <cstdint>
#include <string>
#include <thread>
#include <vector>

#include "fpv/sitl/net.hpp"

namespace fpv::sitl {

inline constexpr uint16_t kPortWebSocket = 5770;

class WsBridge {
public:
    WsBridge() = default;
    ~WsBridge();
    WsBridge(const WsBridge&) = delete;
    WsBridge& operator=(const WsBridge&) = delete;

    /// Listens on 127.0.0.1:`listen_port` and forwards to 127.0.0.1:`target_port`.
    /// Returns false when the port cannot be bound.
    bool start(uint16_t listen_port = kPortWebSocket, uint16_t target_port = 5761);
    void stop();
    [[nodiscard]] int clients() const { return clients_; }

private:
    void run();

    std::thread thread_;
    std::atomic<bool> stop_{false};
    std::atomic<int> clients_{0};
    net::Socket listen_fd_ = net::kNoSocket;
    uint16_t target_port_ = 5761;
};

// ---------------------------------------------------------------- protocol helpers
// (exposed for the unit tests)

/// Whether a browser page from `origin` may connect (the Betaflight App's origins, local
/// pages, the desktop shells, or no Origin header at all).
bool webSocketOriginAllowed(const std::string& origin);
/// The Sec-WebSocket-Accept value for a Sec-WebSocket-Key (RFC 6455 section 4.2.2).
std::string webSocketAccept(const std::string& key);

/// One decoded client frame.
struct WsFrame {
    int opcode = 0;
    bool fin = true;
    std::vector<uint8_t> payload;
};
/// Decodes one frame from the front of `buf`. Returns the bytes it used, 0 when the frame
/// is not complete yet, or -1 on a protocol error.
long decodeWsFrame(const uint8_t* buf, std::size_t n, WsFrame& out);
/// Encodes an unmasked server frame.
std::vector<uint8_t> encodeWsFrame(int opcode, const uint8_t* data, std::size_t n);

}  // namespace fpv::sitl
