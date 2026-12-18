#include "fpv/sitl/net.hpp"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <cerrno>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#include <chrono>
#include <thread>
#include <vector>

namespace fpv::net {

namespace {

sockaddr_in localhost(uint16_t port) {
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_port = htons(port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return a;
}

#ifdef _WIN32
SOCKET native(Socket s) { return static_cast<SOCKET>(s); }
int len(std::size_t n) { return static_cast<int>(n); }
#else
int native(Socket s) { return s; }
std::size_t len(std::size_t n) { return n; }
#endif

#if defined(MSG_NOSIGNAL)
constexpr int kSendFlags = MSG_NOSIGNAL;
#else
constexpr int kSendFlags = 0;  // macOS: SO_NOSIGPIPE is set on each socket instead
#endif

Socket make(int type) {
    if (!init()) {
        return kNoSocket;
    }
#ifdef _WIN32
    const SOCKET s = ::socket(AF_INET, type, 0);
    if (s == INVALID_SOCKET) {
        return kNoSocket;
    }
    return static_cast<Socket>(s);
#else
    const int s = ::socket(AF_INET, type, 0);
#if defined(SO_NOSIGPIPE)
    if (s >= 0) {
        const int one = 1;
        ::setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    }
#endif
    return s < 0 ? kNoSocket : s;
#endif
}

}  // namespace

bool init() {
#ifdef _WIN32
    static const bool ok = [] {
        WSADATA data{};
        return ::WSAStartup(MAKEWORD(2, 2), &data) == 0;
    }();
    return ok;
#else
    return true;
#endif
}

Socket udpSocket() { return make(SOCK_DGRAM); }
Socket tcpSocket() { return make(SOCK_STREAM); }

void close(Socket s) {
    if (s == kNoSocket) {
        return;
    }
#ifdef _WIN32
    ::closesocket(native(s));
#else
    ::close(s);
#endif
}

void setNonBlocking(Socket s) {
#ifdef _WIN32
    u_long on = 1;
    ::ioctlsocket(native(s), FIONBIO, &on);
#else
    ::fcntl(s, F_SETFL, ::fcntl(s, F_GETFL, 0) | O_NONBLOCK);
#endif
}

void setNoDelay(Socket s) {
    const int one = 1;
    ::setsockopt(native(s), IPPROTO_TCP, TCP_NODELAY, reinterpret_cast<const char*>(&one), sizeof(one));
}

void setReuseAddr(Socket s) {
#ifdef _WIN32
    // On Windows SO_REUSEADDR lets a second process steal a bound port, which is the
    // opposite of what is wanted (a second sim must fail to bind). A port in TIME_WAIT
    // can be bound again there anyway.
    const int one = 1;
    ::setsockopt(native(s), SOL_SOCKET, SO_EXCLUSIVEADDRUSE, reinterpret_cast<const char*>(&one), sizeof(one));
#else
    const int one = 1;
    ::setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
#endif
}

bool bindLocal(Socket s, uint16_t port) {
    const sockaddr_in a = localhost(port);
    return ::bind(native(s), reinterpret_cast<const sockaddr*>(&a), sizeof(a)) == 0;
}

bool connectLocal(Socket s, uint16_t port) {
    const sockaddr_in a = localhost(port);
    return ::connect(native(s), reinterpret_cast<const sockaddr*>(&a), sizeof(a)) == 0;
}

int connectStart(Socket s, uint16_t port) {
    setNonBlocking(s);
    const sockaddr_in a = localhost(port);
    if (::connect(native(s), reinterpret_cast<const sockaddr*>(&a), sizeof(a)) == 0) {
        return 1;
    }
#ifdef _WIN32
    return ::WSAGetLastError() == WSAEWOULDBLOCK ? 0 : -1;
#else
    return errno == EINPROGRESS ? 0 : -1;
#endif
}

int connectCheck(Socket s) {
#ifdef _WIN32
    // select(), not WSAPoll: older Windows 10 builds never report a failed connect to WSAPoll.
    fd_set wr;
    fd_set ex;
    FD_ZERO(&wr);
    FD_ZERO(&ex);
    FD_SET(native(s), &wr);
    FD_SET(native(s), &ex);
    timeval tv{0, 0};
    if (::select(0, nullptr, &wr, &ex, &tv) <= 0) {
        return 0;
    }
    if (FD_ISSET(native(s), &ex)) {
        return -1;
    }
    return FD_ISSET(native(s), &wr) ? 1 : 0;
#else
    pollfd p{s, POLLOUT, 0};
    if (::poll(&p, 1, 0) <= 0) {
        return 0;
    }
    int err = 0;
    socklen_t len = sizeof(err);
    if (::getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &len) != 0 || err != 0) {
        return -1;
    }
    return 1;
#endif
}

bool listen(Socket s, int backlog) { return ::listen(native(s), backlog) == 0; }

Socket accept(Socket s) {
#ifdef _WIN32
    const SOCKET c = ::accept(native(s), nullptr, nullptr);
    return c == INVALID_SOCKET ? kNoSocket : static_cast<Socket>(c);
#else
    const int c = ::accept(s, nullptr, nullptr);
#if defined(SO_NOSIGPIPE)
    if (c >= 0) {
        const int one = 1;
        ::setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    }
#endif
    return c < 0 ? kNoSocket : c;
#endif
}

long send(Socket s, const void* data, std::size_t size) {
    return static_cast<long>(::send(native(s), static_cast<const char*>(data), len(size), kSendFlags));
}

long recv(Socket s, void* data, std::size_t size) {
    return static_cast<long>(::recv(native(s), static_cast<char*>(data), len(size), 0));
}

long sendTo(Socket s, uint16_t port, const void* data, std::size_t size) {
    const sockaddr_in a = localhost(port);
    return static_cast<long>(::sendto(native(s), static_cast<const char*>(data), len(size), 0,
                                      reinterpret_cast<const sockaddr*>(&a), sizeof(a)));
}

bool wouldBlock() {
#ifdef _WIN32
    return ::WSAGetLastError() == WSAEWOULDBLOCK;
#else
    return errno == EAGAIN || errno == EWOULDBLOCK;
#endif
}

int lastError() {
#ifdef _WIN32
    return ::WSAGetLastError();
#else
    return errno;
#endif
}

int poll(PollEntry* entries, std::size_t count, int timeout_ms) {
#ifdef _WIN32
    using Native = WSAPOLLFD;
#else
    using Native = pollfd;
#endif
    thread_local std::vector<Native> fds;
    thread_local std::vector<std::size_t> index;
    fds.clear();
    index.clear();
    for (std::size_t i = 0; i < count; ++i) {
        entries[i].revents = 0;
        if (entries[i].socket == kNoSocket) {
            continue;
        }
        Native p{};
        p.fd = native(entries[i].socket);
        p.events = static_cast<short>(((entries[i].events & kPollIn) ? POLLIN : 0) |
                                      ((entries[i].events & kPollOut) ? POLLOUT : 0));
        fds.push_back(p);
        index.push_back(i);
    }
    if (fds.empty()) {
        // WSAPoll rejects an empty set; behave like poll() with nothing to watch.
        if (timeout_ms > 0) {
            std::this_thread::sleep_for(std::chrono::milliseconds(timeout_ms));
        }
        return 0;
    }
#ifdef _WIN32
    const int r = ::WSAPoll(fds.data(), static_cast<ULONG>(fds.size()), timeout_ms);
#else
    const int r = ::poll(fds.data(), static_cast<nfds_t>(fds.size()), timeout_ms);
#endif
    if (r <= 0) {
        return r < 0 ? -1 : 0;
    }
    for (std::size_t k = 0; k < fds.size(); ++k) {
        const auto ev = fds[k].revents;
        short out = 0;
        if (ev & POLLIN) {
            out |= kPollIn;
        }
        if (ev & POLLOUT) {
            out |= kPollOut;
        }
        if (ev & POLLERR) {
            out |= kPollErr;
        }
        if (ev & POLLHUP) {
            out |= kPollHup;
        }
        entries[index[k]].revents = out;
    }
    return r;
}

}  // namespace fpv::net
