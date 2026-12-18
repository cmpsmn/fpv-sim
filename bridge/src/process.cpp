// SitlProcess: the Betaflight SITL as a child process (see link.hpp).

#include "fpv/sitl/link.hpp"

#include <chrono>
#include <thread>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <filesystem>
#else
#include <fcntl.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

namespace fpv::sitl {

SitlProcess::~SitlProcess() { stop(); }

bool SitlProcess::waitExit(int timeout_ms) {
    for (int waited = 0; waited < timeout_ms; waited += 5) {
        if (!running()) {
            return true;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return !running();
}

#ifdef _WIN32

namespace {

std::wstring widen(const std::string& utf8) {
    if (utf8.empty()) {
        return {};
    }
    const int n = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
    std::wstring w(static_cast<std::size_t>(n), L'\0');
    ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), w.data(), n);
    return w;
}

}  // namespace

bool SitlProcess::start(const std::string& binary, const std::string& workdir, const std::string& log_path) {
    stop();
    // The log is inherited as the child's stdout and stderr.
    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;
    const std::wstring wlog = widen(log_path);
    // A plain writable handle positioned at the end: Cygwin programs (SITL is one) write
    // nothing through an append-only handle.
    HANDLE log = ::CreateFileW(wlog.c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               &sa, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (log != INVALID_HANDLE_VALUE) {
        ::SetFilePointer(log, 0, nullptr, FILE_END);
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    if (log != INVALID_HANDLE_VALUE) {
        si.dwFlags = STARTF_USESTDHANDLES;
        si.hStdInput = nullptr;
        si.hStdOutput = log;
        si.hStdError = log;
    }
    PROCESS_INFORMATION pi{};
    const std::wstring wbin = std::filesystem::path(widen(binary)).make_preferred().wstring();
    const std::wstring wdir = widen(workdir);
    // Argument 1 is the IP SITL sends motor outputs to.
    std::wstring cmd = L"\"" + wbin + L"\" 127.0.0.1";
    // CREATE_NO_WINDOW: SITL is a console program; without it a console window pops up
    // next to the game.
    const BOOL ok = ::CreateProcessW(wbin.c_str(), cmd.data(), nullptr, nullptr, log != INVALID_HANDLE_VALUE,
                                     CREATE_NO_WINDOW | CREATE_SUSPENDED, nullptr,
                                     wdir.empty() ? nullptr : wdir.c_str(), &si, &pi);
    if (log != INVALID_HANDLE_VALUE) {
        ::CloseHandle(log);
    }
    if (!ok) {
        return false;
    }
    // A job that kills SITL when its last handle closes, so a crashed or force-quit game
    // never leaves a firmware holding the UDP ports.
    HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
    if (job != nullptr) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        ::SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info, sizeof(info));
        if (!::AssignProcessToJobObject(job, pi.hProcess)) {
            ::CloseHandle(job);
            job = nullptr;
        }
    }
    ::ResumeThread(pi.hThread);
    ::CloseHandle(pi.hThread);
    process_ = pi.hProcess;
    job_ = job;
    exit_code_ = -1;
    return true;
}

bool SitlProcess::running() {
    if (process_ == nullptr) {
        return false;
    }
    if (::WaitForSingleObject(static_cast<HANDLE>(process_), 0) == WAIT_OBJECT_0) {
        DWORD code = 0;
        exit_code_ = ::GetExitCodeProcess(static_cast<HANDLE>(process_), &code) ? static_cast<int>(code) : -1;
        ::CloseHandle(static_cast<HANDLE>(process_));
        process_ = nullptr;
        if (job_ != nullptr) {
            ::CloseHandle(static_cast<HANDLE>(job_));
            job_ = nullptr;
        }
        return false;
    }
    return true;
}

void SitlProcess::stop() {
    if (process_ == nullptr) {
        return;
    }
    // Windows has no SIGTERM for a console program without a console. Betaflight writes
    // its EEPROM file when settings are saved, never on exit, so ending it is safe.
    ::TerminateProcess(static_cast<HANDLE>(process_), 1);
    ::WaitForSingleObject(static_cast<HANDLE>(process_), 2000);
    ::CloseHandle(static_cast<HANDLE>(process_));
    process_ = nullptr;
    if (job_ != nullptr) {
        ::CloseHandle(static_cast<HANDLE>(job_));
        job_ = nullptr;
    }
}

#else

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
    exit_code_ = -1;
    return true;
}

bool SitlProcess::running() {
    if (pid_ <= 0) {
        return false;
    }
    int status = 0;
    if (::waitpid(pid_, &status, WNOHANG) == pid_) {
        pid_ = -1;
        exit_code_ = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
        return false;
    }
    return true;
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

#endif

}  // namespace fpv::sitl
