/*
 * Windows (Cygwin) build of Betaflight SITL only: placeholders for symbols that SITL code
 * references but SITL never builds (GPS, HoTT text mode, I2C pins, beeper audio, MPU
 * gyros, DMA). The Linux and macOS builds use link-time optimisation, which drops the
 * unreachable code that references them; Cygwin's gcc crashes in LTO, and the Windows
 * (PE) linker reports undefined symbols before removing unused sections, so they need a
 * definition. None of them is reached in SITL. scripts/build_sitl.sh adds this file to
 * the SITL sources on Cygwin only.
 */

#include <stdint.h>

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
