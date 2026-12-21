// Betaflight App link: the WebSocket bridge and keeping the flight controller's settings.

#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <atomic>
#include <filesystem>
#include <fstream>
#include <catch2/catch_test_macros.hpp>
#include <string>
#include <thread>
#include <vector>

#include "fpv/presets.hpp"
#include "fpv/sitl/flight_log.hpp"
#include "fpv/sitl/session.hpp"
#include "fpv/sitl/ws_bridge.hpp"

using namespace fpv::sitl;

TEST_CASE("WebSocket handshake key and frames", "[app]") {
    // RFC 6455 section 1.3 example.
    CHECK(webSocketAccept("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");

    // A masked client frame "$M<" (an MSP request header), as browsers send it.
    const uint8_t mask[4] = {0x37, 0xfa, 0x21, 0x3d};
    const uint8_t text[3] = {'$', 'M', '<'};
    std::vector<uint8_t> frame = {0x82, 0x83, mask[0], mask[1], mask[2], mask[3]};
    for (int i = 0; i < 3; ++i) {
        frame.push_back(text[i] ^ mask[i % 4]);
    }
    WsFrame f;
    CHECK(decodeWsFrame(frame.data(), 5, f) == 0);  // incomplete
    REQUIRE(decodeWsFrame(frame.data(), frame.size(), f) == static_cast<long>(frame.size()));
    CHECK(f.opcode == 2);
    CHECK(f.payload == std::vector<uint8_t>(text, text + 3));

    CHECK(webSocketOriginAllowed(""));
    CHECK(webSocketOriginAllowed("https://app.betaflight.com"));
    CHECK(webSocketOriginAllowed("http://localhost:8080"));
    CHECK(webSocketOriginAllowed("tauri://localhost"));
    CHECK_FALSE(webSocketOriginAllowed("https://evil.example"));
    CHECK_FALSE(webSocketOriginAllowed("https://betaflight.com.evil.example"));

    std::vector<uint8_t> big(300, 0xAB);
    const auto enc = encodeWsFrame(2, big.data(), big.size());
    CHECK(enc[1] == 126);
    REQUIRE(decodeWsFrame(enc.data(), enc.size(), f) == static_cast<long>(enc.size()));
    CHECK(f.payload == big);
}

TEST_CASE("The bridge pipes a WebSocket client to a TCP port", "[app]") {
    // A stand-in for SITL's UART1: echoes with every byte + 1.
    const int srv = ::socket(AF_INET, SOCK_STREAM, 0);
    const int one = 1;
    ::setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    REQUIRE(::bind(srv, reinterpret_cast<sockaddr*>(&a), sizeof(a)) == 0);
    REQUIRE(::listen(srv, 1) == 0);
    socklen_t len = sizeof(a);
    ::getsockname(srv, reinterpret_cast<sockaddr*>(&a), &len);
    const uint16_t target = ntohs(a.sin_port);
    std::thread echo([srv] {
        const int c = ::accept(srv, nullptr, nullptr);
        uint8_t b[256];
        const ssize_t r = ::recv(c, b, sizeof(b), 0);
        for (ssize_t i = 0; i < r; ++i) {
            ++b[i];
        }
        ::send(c, b, static_cast<std::size_t>(r), 0);
        ::close(c);
    });

    WsBridge bridge;
    const uint16_t port = 57701;
    REQUIRE(bridge.start(port, target));

    const int ws = ::socket(AF_INET, SOCK_STREAM, 0);
    a.sin_port = htons(port);
    REQUIRE(::connect(ws, reinterpret_cast<sockaddr*>(&a), sizeof(a)) == 0);
    const std::string req =
        "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";
    ::send(ws, req.data(), req.size(), 0);
    auto readSome = [ws](std::string& into, const std::string& until) {
        char b[512];
        for (int i = 0; i < 40 && into.find(until) == std::string::npos; ++i) {
            pollfd pf{ws, POLLIN, 0};
            if (::poll(&pf, 1, 50) > 0) {
                const ssize_t r = ::recv(ws, b, sizeof(b), 0);
                if (r <= 0) {
                    break;
                }
                into.append(b, static_cast<std::size_t>(r));
            }
        }
    };
    std::string resp;
    readSome(resp, "\r\n\r\n");
    CHECK(resp.find("101 Switching Protocols") != std::string::npos);
    CHECK(resp.find("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=") != std::string::npos);
    CHECK(bridge.clients() == 1);

    const uint8_t mask[4] = {1, 2, 3, 4};
    std::vector<uint8_t> frame = {0x82, 0x83, 1, 2, 3, 4};
    const uint8_t msg[3] = {10, 20, 30};
    for (int i = 0; i < 3; ++i) {
        frame.push_back(msg[i] ^ mask[i]);
    }
    ::send(ws, frame.data(), frame.size(), 0);
    std::string back;
    readSome(back, std::string("\x0b\x15\x1f", 3));
    REQUIRE(back.size() >= 5);
    CHECK(static_cast<uint8_t>(back[0]) == 0x82);
    CHECK(back.substr(2, 3) == std::string("\x0b\x15\x1f", 3));

    echo.join();
    ::close(ws);
    ::close(srv);
    bridge.stop();
}

TEST_CASE("Only changed drone settings are applied to an existing flight controller", "[app]") {
    const std::vector<std::string> before = {"set motor_idle = 950", "profile 1", "set p_roll = 40",
                                             "rateprofile 0", "set roll_srate = 20", "profile 1", "rateprofile 0"};
    CHECK(cliChanges(before, before).empty());

    // Quick tune changed one rate; App changes to other settings must not be touched.
    std::vector<std::string> after = before;
    after.insert(after.end() - 2, "set roll_srate = 40");
    after.erase(after.begin() + 4);
    const std::vector<std::string> want = {"profile 1", "rateprofile 0", "set roll_srate = 40", "profile 1",
                                           "rateprofile 0"};
    CHECK(cliChanges(before, after) == want);

    // The same line in another profile is a change. (Context is both profiles, so the rate
    // line after it is applied again too: harmless, it holds the same value.)
    const std::vector<std::string> other = {"set motor_idle = 950", "profile 0", "set p_roll = 40",
                                            "rateprofile 0", "set roll_srate = 20", "profile 1", "rateprofile 0"};
    const auto c = cliChanges(before, other);
    REQUIRE(c.size() == 6);
    CHECK(c[0] == "profile 0");
    CHECK(c[2] == "set p_roll = 40");

    // Removing a quick-tune line that overrode the file's value applies that value again.
    std::vector<std::string> tuned = before;
    tuned.insert(tuned.end(), {"rateprofile 0", "set roll_srate = 40", "profile 1", "rateprofile 0"});
    CHECK(cliChanges(tuned, before) ==
          std::vector<std::string>{"profile 1", "rateprofile 0", "set roll_srate = 20", "profile 1", "rateprofile 0"});

    // A different profile selection alone is applied too.
    std::vector<std::string> sel = before;
    sel[5] = "profile 2";
    CHECK(cliChanges(before, sel) == std::vector<std::string>{"profile 2", "rateprofile 0"});
}

TEST_CASE("Default modes only for drones without their own", "[app]") {
    auto has_aux = [](const std::vector<std::string>& v) {
        for (const auto& l : v) {
            if (l.rfind("aux ", 0) == 0) {
                return true;
            }
        }
        return false;
    };
    CHECK(has_aux(defaultSetupCommands(true)));
    CHECK_FALSE(has_aux(defaultSetupCommands(false)));
}

TEST_CASE("The flight log writes a CSV per pack and keeps the newest", "[log]") {
    const auto dir = std::filesystem::temp_directory_path() / "fpv-flight-log-test";
    std::filesystem::remove_all(dir);
    fpv::Drone d(fpv::pavo20ProII4SIdeal());
    fpv::sitl::MotorOutputs m{};
    const fpv::sitl::RcChannels rc = fpv::sitl::neutralRc();
    fpv::sitl::FlightLog log;
    for (int n = 0; n < fpv::sitl::FlightLog::kKeep + 3; ++n) {
        REQUIRE(log.open(dir));
    }
    for (int i = 0; i < 1000; ++i) {
        log.sample(i / 8000.0, d, m, rc, 0);
    }
    const auto path = log.path();
    log.close();
    int files = 0;
    for (const auto& e : std::filesystem::directory_iterator(dir)) {
        files += e.path().extension() == ".csv" ? 1 : 0;
    }
    CHECK(files == fpv::sitl::FlightLog::kKeep);
    std::ifstream in(path);
    std::string line;
    int rows = -1;  // header
    while (std::getline(in, line)) {
        ++rows;
    }
    CHECK(rows == 32);  // 1000 steps of 1/8000 s = 0.125 s at 250 rows/s, both ends
    std::filesystem::remove_all(dir);
}
