#include "fpv/sitl/ws_bridge.hpp"

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <cstring>
#include <memory>

namespace fpv::sitl {

namespace {

// ---------------------------------------------------------------- SHA-1 and base64

std::array<uint8_t, 20> sha1(const std::string& msg) {
    uint32_t h[5] = {0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0};
    std::vector<uint8_t> m(msg.begin(), msg.end());
    const uint64_t bits = static_cast<uint64_t>(m.size()) * 8;
    m.push_back(0x80);
    while (m.size() % 64 != 56) {
        m.push_back(0);
    }
    for (int i = 7; i >= 0; --i) {
        m.push_back(static_cast<uint8_t>(bits >> (i * 8)));
    }
    auto rol = [](uint32_t x, int n) { return (x << n) | (x >> (32 - n)); };
    for (std::size_t off = 0; off < m.size(); off += 64) {
        uint32_t w[80];
        for (std::size_t i = 0; i < 16; ++i) {
            w[i] = (uint32_t{m[off + 4 * i]} << 24) | (uint32_t{m[off + 4 * i + 1]} << 16) |
                   (uint32_t{m[off + 4 * i + 2]} << 8) | uint32_t{m[off + 4 * i + 3]};
        }
        for (int i = 16; i < 80; ++i) {
            w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
        for (int i = 0; i < 80; ++i) {
            uint32_t f = 0;
            uint32_t k = 0;
            if (i < 20) {
                f = (b & c) | (~b & d);
                k = 0x5A827999;
            } else if (i < 40) {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1;
            } else if (i < 60) {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDC;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6;
            }
            const uint32_t t = rol(a, 5) + f + e + k + w[i];
            e = d;
            d = c;
            c = rol(b, 30);
            b = a;
            a = t;
        }
        h[0] += a;
        h[1] += b;
        h[2] += c;
        h[3] += d;
        h[4] += e;
    }
    std::array<uint8_t, 20> out{};
    for (std::size_t i = 0; i < 5; ++i) {
        for (std::size_t j = 0; j < 4; ++j) {
            out[4 * i + j] = static_cast<uint8_t>(h[i] >> (24 - 8 * j));
        }
    }
    return out;
}

std::string base64(const uint8_t* p, std::size_t n) {
    static const char* t = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string s;
    for (std::size_t i = 0; i < n; i += 3) {
        const uint32_t v = (uint32_t{p[i]} << 16) | (i + 1 < n ? uint32_t{p[i + 1]} << 8 : 0) |
                           (i + 2 < n ? uint32_t{p[i + 2]} : 0);
        s.push_back(t[(v >> 18) & 63]);
        s.push_back(t[(v >> 12) & 63]);
        s.push_back(i + 1 < n ? t[(v >> 6) & 63] : '=');
        s.push_back(i + 2 < n ? t[v & 63] : '=');
    }
    return s;
}

// ---------------------------------------------------------------- sockets

void nonBlocking(int fd) { ::fcntl(fd, F_SETFL, ::fcntl(fd, F_GETFL, 0) | O_NONBLOCK); }

int connectLocal(uint16_t port) {
    const int fd = ::socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -1;
    }
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_port = htons(port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (::connect(fd, reinterpret_cast<const sockaddr*>(&a), sizeof(a)) != 0) {
        ::close(fd);
        return -1;
    }
    const int one = 1;
    ::setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    nonBlocking(fd);
    return fd;
}

/// Writes everything (the sockets are local and the messages small; a full buffer is
/// waited out briefly rather than queued).
bool sendAll(int fd, const uint8_t* p, std::size_t n) {
    while (n > 0) {
        const ssize_t w = ::send(fd, p, n, MSG_NOSIGNAL);
        if (w > 0) {
            p += w;
            n -= static_cast<std::size_t>(w);
        } else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            pollfd pf{fd, POLLOUT, 0};
            if (::poll(&pf, 1, 200) <= 0) {
                return false;
            }
        } else {
            return false;
        }
    }
    return true;
}

std::string headerValue(const std::string& req, const std::string& name) {
    std::string lower = req;
    std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return std::tolower(c); });
    std::string key = name;
    std::transform(key.begin(), key.end(), key.begin(), [](unsigned char c) { return std::tolower(c); });
    const std::size_t at = lower.find("\r\n" + key + ":");
    if (at == std::string::npos) {
        return {};
    }
    std::size_t v = at + 3 + key.size();
    const std::size_t end = req.find("\r\n", v);
    while (v < end && req[v] == ' ') {
        ++v;
    }
    std::size_t e = end;
    while (e > v && req[e - 1] == ' ') {
        --e;
    }
    return req.substr(v, e - v);
}

/// Web pages may open WebSockets to localhost too, so only the Betaflight App's origins
/// (its site, a local build, the desktop shells) and non-browser clients get through.
bool originAllowed(const std::string& origin) {
    if (origin.empty()) {
        return true;
    }
    std::string o = origin;
    std::transform(o.begin(), o.end(), o.begin(), [](unsigned char c) { return std::tolower(c); });
    const std::size_t scheme = o.find("://");
    std::string host = scheme == std::string::npos ? o : o.substr(scheme + 3);
    host = host.substr(0, host.find_first_of(":/"));
    auto endsWith = [&](const std::string& suffix) {
        return host.size() >= suffix.size() && host.compare(host.size() - suffix.size(), suffix.size(), suffix) == 0;
    };
    return host == "betaflight.com" || endsWith(".betaflight.com") || host == "localhost" || host == "127.0.0.1" ||
           endsWith(".localhost") || o.rfind("tauri://", 0) == 0 || o.rfind("capacitor://", 0) == 0;
}

struct Client {
    int ws = -1;
    int tcp = -1;
    bool open = false;  // handshake done
    std::string request;
    std::vector<uint8_t> in;
};

void closeClient(Client& c) {
    if (c.ws >= 0) {
        if (c.open) {
            const std::vector<uint8_t> bye = encodeWsFrame(8, nullptr, 0);
            ::send(c.ws, bye.data(), bye.size(), MSG_NOSIGNAL);
        }
        ::close(c.ws);
    }
    if (c.tcp >= 0) {
        ::close(c.tcp);
    }
    c.ws = c.tcp = -1;
}

}  // namespace

bool webSocketOriginAllowed(const std::string& origin) { return originAllowed(origin); }

std::string webSocketAccept(const std::string& key) {
    const auto d = sha1(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    return base64(d.data(), d.size());
}

long decodeWsFrame(const uint8_t* buf, std::size_t n, WsFrame& out) {
    if (n < 2) {
        return 0;
    }
    out.fin = (buf[0] & 0x80) != 0;
    out.opcode = buf[0] & 0x0F;
    const bool masked = (buf[1] & 0x80) != 0;
    uint64_t len = buf[1] & 0x7F;
    std::size_t pos = 2;
    if (len == 126) {
        if (n < 4) {
            return 0;
        }
        len = (uint64_t{buf[2]} << 8) | buf[3];
        pos = 4;
    } else if (len == 127) {
        if (n < 10) {
            return 0;
        }
        len = 0;
        for (int i = 0; i < 8; ++i) {
            len = (len << 8) | buf[2 + i];
        }
        pos = 10;
    }
    if (len > (1u << 20)) {
        return -1;  // MSP frames are small; anything this big is not the App
    }
    uint8_t mask[4] = {0, 0, 0, 0};
    if (masked) {
        if (n < pos + 4) {
            return 0;
        }
        std::memcpy(mask, buf + pos, 4);
        pos += 4;
    }
    if (n < pos + len) {
        return 0;
    }
    out.payload.resize(static_cast<std::size_t>(len));
    for (std::size_t i = 0; i < len; ++i) {
        out.payload[i] = buf[pos + i] ^ mask[i % 4];
    }
    return static_cast<long>(pos + len);
}

std::vector<uint8_t> encodeWsFrame(int opcode, const uint8_t* data, std::size_t n) {
    std::vector<uint8_t> f;
    f.push_back(static_cast<uint8_t>(0x80 | (opcode & 0x0F)));
    if (n < 126) {
        f.push_back(static_cast<uint8_t>(n));
    } else if (n < 65536) {
        f.push_back(126);
        f.push_back(static_cast<uint8_t>(n >> 8));
        f.push_back(static_cast<uint8_t>(n));
    } else {
        f.push_back(127);
        for (int i = 7; i >= 0; --i) {
            f.push_back(static_cast<uint8_t>(static_cast<uint64_t>(n) >> (8 * i)));
        }
    }
    if (n > 0) {
        f.insert(f.end(), data, data + n);
    }
    return f;
}

WsBridge::~WsBridge() { stop(); }

bool WsBridge::start(uint16_t listen_port, uint16_t target_port) {
    stop();
    target_port_ = target_port;
    listen_fd_ = ::socket(AF_INET, SOCK_STREAM, 0);
    if (listen_fd_ < 0) {
        return false;
    }
    const int one = 1;
    ::setsockopt(listen_fd_, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_port = htons(listen_port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (::bind(listen_fd_, reinterpret_cast<const sockaddr*>(&a), sizeof(a)) != 0 || ::listen(listen_fd_, 4) != 0) {
        ::close(listen_fd_);
        listen_fd_ = -1;
        return false;
    }
    nonBlocking(listen_fd_);
    stop_ = false;
    thread_ = std::thread([this] { run(); });
    return true;
}

void WsBridge::stop() {
    stop_ = true;
    if (thread_.joinable()) {
        thread_.join();
    }
    if (listen_fd_ >= 0) {
        ::close(listen_fd_);
        listen_fd_ = -1;
    }
}

void WsBridge::run() {
    std::vector<std::unique_ptr<Client>> clients;
    std::vector<pollfd> fds;
    uint8_t buf[4096];
    while (!stop_) {
        fds.clear();
        fds.push_back({listen_fd_, POLLIN, 0});
        for (auto& c : clients) {
            fds.push_back({c->ws, POLLIN, 0});
            fds.push_back({c->tcp, POLLIN, 0});  // -1 until the handshake: poll ignores it
        }
        if (::poll(fds.data(), static_cast<nfds_t>(fds.size()), 50) < 0) {
            continue;
        }
        if (fds[0].revents & POLLIN) {
            const int fd = ::accept(listen_fd_, nullptr, nullptr);
            if (fd >= 0) {
                nonBlocking(fd);
                auto c = std::make_unique<Client>();
                c->ws = fd;
                clients.push_back(std::move(c));
            }
        }
        for (std::size_t i = 0; i < clients.size() && 1 + 2 * i < fds.size(); ++i) {
            Client& c = *clients[i];
            const short ws_ev = fds[1 + 2 * i].revents;
            const short tcp_ev = fds[2 + 2 * i].revents;
            bool drop = false;
            if (ws_ev & (POLLIN | POLLHUP | POLLERR)) {
                const ssize_t r = ::recv(c.ws, buf, sizeof(buf), 0);
                if (r <= 0) {
                    drop = r == 0 || (errno != EAGAIN && errno != EWOULDBLOCK);
                } else if (!c.open) {
                    c.request.append(reinterpret_cast<const char*>(buf), static_cast<std::size_t>(r));
                    if (c.request.size() > 16384) {
                        drop = true;
                    } else if (c.request.find("\r\n\r\n") != std::string::npos) {
                        const std::string key = headerValue(c.request, "Sec-WebSocket-Key");
                        const bool allowed = originAllowed(headerValue(c.request, "Origin"));
                        c.tcp = key.empty() || !allowed ? -1 : connectLocal(target_port_);
                        if (!allowed) {
                            static const char* kForbidden =
                                "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                            sendAll(c.ws, reinterpret_cast<const uint8_t*>(kForbidden), std::strlen(kForbidden));
                            drop = true;
                        } else if (c.tcp < 0) {
                            static const char* kBusy =
                                "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                            sendAll(c.ws, reinterpret_cast<const uint8_t*>(kBusy), std::strlen(kBusy));
                            drop = true;
                        } else {
                            std::string resp =
                                "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                                "Sec-WebSocket-Accept: " +
                                webSocketAccept(key) + "\r\n";
                            const std::string proto = headerValue(c.request, "Sec-WebSocket-Protocol");
                            if (!proto.empty()) {
                                resp += "Sec-WebSocket-Protocol: " + proto.substr(0, proto.find(',')) + "\r\n";
                            }
                            resp += "\r\n";
                            c.open = sendAll(c.ws, reinterpret_cast<const uint8_t*>(resp.data()), resp.size());
                            drop = !c.open;
                            if (c.open) {
                                ++clients_;
                            }
                        }
                    }
                } else {
                    c.in.insert(c.in.end(), buf, buf + r);
                    while (!drop) {
                        WsFrame f;
                        const long used = decodeWsFrame(c.in.data(), c.in.size(), f);
                        if (used == 0) {
                            break;
                        }
                        if (used < 0 || f.opcode == 8) {
                            drop = true;
                            break;
                        }
                        c.in.erase(c.in.begin(), c.in.begin() + used);
                        if (f.opcode == 9) {
                            const auto pong = encodeWsFrame(10, f.payload.data(), f.payload.size());
                            drop = !sendAll(c.ws, pong.data(), pong.size());
                        } else if (f.opcode <= 2 && !f.payload.empty()) {
                            drop = !sendAll(c.tcp, f.payload.data(), f.payload.size());
                        }
                    }
                }
            }
            if (!drop && c.open && (tcp_ev & (POLLIN | POLLHUP | POLLERR))) {
                const ssize_t r = ::recv(c.tcp, buf, sizeof(buf), 0);
                if (r > 0) {
                    const auto f = encodeWsFrame(2, buf, static_cast<std::size_t>(r));
                    drop = !sendAll(c.ws, f.data(), f.size());
                } else if (r == 0 || (errno != EAGAIN && errno != EWOULDBLOCK)) {
                    drop = true;  // SITL closed the UART: rebooting or stopped
                }
            }
            if (drop) {
                if (c.open) {
                    --clients_;
                }
                closeClient(c);
            }
        }
        clients.erase(std::remove_if(clients.begin(), clients.end(), [](const auto& c) { return c->ws < 0; }),
                      clients.end());
    }
    for (auto& c : clients) {
        closeClient(*c);
    }
    clients_ = 0;
}

}  // namespace fpv::sitl
