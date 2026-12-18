/*
 * Windows (Cygwin) build of Betaflight SITL only. scripts/build_sitl.sh adds this file to
 * the SITL sources on Cygwin.
 *
 * 1. Unbuffered output, and a 1 ms system timer. Windows sleeps in 15.6 ms steps by default (per process since
 *    Windows 10 2004), which would make every usleep() in SITL, such as the TCP thread's
 *    poll for the Betaflight App and the OSD, take 15 ms.
 *
 * 2. Placeholders for symbols that SITL code
 * references but SITL never builds (GPS, HoTT text mode, I2C pins, beeper audio, MPU
 * gyros, DMA). The Linux and macOS builds use link-time optimisation, which drops the
 * unreachable code that references them; Cygwin's gcc crashes in LTO, and the Windows
 * (PE) linker reports undefined symbols before removing unused sections, so they need a
 * definition. None of them is reached in SITL.
 */

#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <ucontext.h>
#include <unistd.h>

/* kernel32 (linked by default; x86_64 has one calling convention); winmm is loaded at run time so the link needs no change. */
extern void *LoadLibraryA(const char *name);
extern void *GetProcAddress(void *module, const char *name);

typedef unsigned int (*timeBeginPeriodFn)(unsigned int);

/* A crash (integer division by zero, bad pointer) writes where it happened to the log:
   "[crash] signal 8 rip=0x..." and the words on top of the stack, which addr2line turns
   into source lines (CI does). Cygwin writes no stack dump without a console. */
static void writeHex(const char *label, uint64_t v)
{
    char buf[40];
    int n = 0;
    for (const char *p = label; *p; ++p) {
        buf[n++] = *p;
    }
    buf[n++] = '0';
    buf[n++] = 'x';
    for (int shift = 60; shift >= 0; shift -= 4) {
        buf[n++] = "0123456789abcdef"[(v >> shift) & 0xf];
    }
    buf[n++] = '\n';
    if (write(2, buf, (size_t)n) < 0) {
        return;
    }
}

static void crashHandler(int sig, siginfo_t *info, void *ctx)
{
    (void)info;
    const ucontext_t *uc = (const ucontext_t *)ctx;
    writeHex(sig == SIGFPE ? "[crash] SIGFPE rip=" : sig == SIGSEGV ? "[crash] SIGSEGV rip=" : "[crash] signal rip=",
             uc->uc_mcontext.rip);
    const uint64_t *sp = (const uint64_t *)uc->uc_mcontext.rsp;
    for (int i = 0; i < 64; ++i) {
        writeHex("[crash] stack ", sp[i]);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

__attribute__((constructor)) static void cygwinFineTimer(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = crashHandler;
    sa.sa_flags = SA_SIGINFO;
    sigaction(SIGFPE, &sa, NULL);
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGILL, &sa, NULL);

    /* The game may end SITL with TerminateProcess, which loses buffered output: keep
       sitl.log complete. */
    setvbuf(stdout, NULL, _IONBF, 0);
    void *winmm = LoadLibraryA("winmm.dll");
    if (winmm) {
        const timeBeginPeriodFn begin = (timeBeginPeriodFn)GetProcAddress(winmm, "timeBeginPeriod");
        if (begin) {
            begin(1);
        }
    }
}

/* Data: never read in SITL; sized generously. */
uint8_t dmaDescriptors[4096] __attribute__((aligned(16)));
uint8_t gpsSol[512] __attribute__((aligned(16)));
uint8_t gpsLapTimerConfig_System[64] __attribute__((aligned(16)));

/* Functions: never called in SITL. */
void GPS_distance2d(void) {}
void GPS_distance_cm_bearing(void) {}
int IORead(void) { return 0; }
void audioGenerateWhiteNoise(void) {}
void audioPlayTone(void) {}
void audioSetupIO(void) {}
void audioSilence(void) {}
float clockCyclesToMicrosf(void) { return 0.0f; }
float getGpsDataFrequencyHz(void) { return 0.0f; }
float getGpsDataIntervalSeconds(void) { return 0.0f; }
int gpsHasNewData(void) { return 0; }
void hottTextmodeExit(void) {}
void hottTextmodeGrab(void) {}
int hottTextmodeIsAlive(void) { return 0; }
void hottTextmodeWriteChar(void) {}
uint8_t mpuGyroReadRegister(void) { return 0; }
