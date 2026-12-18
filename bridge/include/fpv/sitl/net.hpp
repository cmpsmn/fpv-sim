#pragma once

// Small portable layer over BSD sockets (Linux, macOS) and Winsock (Windows), just what
// the SITL link and the Betaflight App bridge need: local TCP and UDP on 127.0.0.1.
// It keeps <winsock2.h> and the POSIX socket headers out of every other file.

#include <cstddef>
#include <cstdint>

namespace fpv::net {

#ifdef _WIN32
using Socket = std::uintptr_t;  // SOCKET
#else
using Socket = int;
#endif
inline constexpr Socket kNoSocket = static_cast<Socket>(-1);

/// Starts Winsock once per process (no-op elsewhere). The functions below call it.
bool init();

Socket udpSocket();
Socket tcpSocket();
void close(Socket s);

void setNonBlocking(Socket s);
void setNoDelay(Socket s);
void setReuseAddr(Socket s);

/// Binds to 127.0.0.1:`port`.
bool bindLocal(Socket s, uint16_t port);
/// Connects to 127.0.0.1:`port` (blocking).
bool connectLocal(Socket s, uint16_t port);
/// Starts a non-blocking connection to 127.0.0.1:`port` (the socket becomes non-blocking).
/// Returns 1 when connected, 0 while in progress (see connectCheck), -1 on failure.
/// Windows takes about two seconds to report a refused local connection, so a blocking
/// connect to a port nobody listens on yet would stall the caller that long.
int connectStart(Socket s, uint16_t port);
/// For a connection in progress: 1 connected, 0 still in progress, -1 failed.
int connectCheck(Socket s);
bool listen(Socket s, int backlog);
Socket accept(Socket s);

/// send/recv: bytes moved, 0 when the peer closed (recv), or -1 (see wouldBlock()).
/// A closed peer never raises SIGPIPE.
long send(Socket s, const void* data, std::size_t size);
long recv(Socket s, void* data, std::size_t size);
long sendTo(Socket s, uint16_t port, const void* data, std::size_t size);
/// The last call failed only because a non-blocking socket had nothing to do.
bool wouldBlock();
/// The last socket error (errno, or WSAGetLastError on Windows), for messages.
int lastError();

inline constexpr short kPollIn = 1;
inline constexpr short kPollOut = 2;
inline constexpr short kPollErr = 4;
inline constexpr short kPollHup = 8;

struct PollEntry {
    Socket socket = kNoSocket;  ///< kNoSocket entries are ignored
    short events = 0;
    short revents = 0;
};
/// Waits up to `timeout_ms` (0 = check, -1 = forever). Returns the number of ready
/// entries, 0 on timeout, -1 on error.
int poll(PollEntry* entries, std::size_t count, int timeout_ms);

}  // namespace fpv::net
