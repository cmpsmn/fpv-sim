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

#include <stdint.h>
#include <stdio.h>

/* kernel32 (linked by default; x86_64 has one calling convention); winmm is loaded at run time so the link needs no change. */
extern void *LoadLibraryA(const char *name);
extern void *GetProcAddress(void *module, const char *name);

typedef unsigned int (*timeBeginPeriodFn)(unsigned int);

__attribute__((constructor)) static void cygwinFineTimer(void)
{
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
