// DNCRules.h: fingerprints and pure rules of the ClockAngel dylib (RESEARCH.md §8.13, §8.14). Pure C,
// no I/O, so scripts/test-tweak-rules.sh checks this exact table on the Mac.
#pragma once

#include <stdint.h>
#include <string.h>

// Installed name. '-' sorts before '.', so this file sorts just before zDynamicNotch.dylib and never
// counts as "sorts after ours" in the SpringBoard dylib's load-order rules (RESEARCH.md §7.6).
static const char DNCOwnImageName[] = "zDynamicNotch-ClockAngel.dylib";

// The shared-cache images that must own the three functions (dladdr dli_fname).
static const char kDNCUIServicesPath[] = "/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices";
static const char kDNCServicesPath[] = "/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices";

// SBUIIsSystemApertureEnabled, the whole function (run 2, 46 words). +0x00…+0x48: main bundle
// identifier compared with com.apple.springboard (w21). +0x4c cbz w21 → +0x84. SpringBoard path
// (+0x50…+0x80): subtype check, tail call SBSEnableJindo at +0x80. Every other process: +0x84…+0xa0,
// tail call SBSIsSystemApertureAvailable at +0xa0. So outside SpringBoard the function returns exactly
// SBSIsSystemApertureAvailable(). Its first 16 words are kDNTEnabledWords (checked by the host test).
enum { DNCEnabledWordCount = 46, DNCEnableJindoBranch = 0x80, DNCAvailableBranch = 0xa0 };
static const uint32_t kDNCEnabledWords[DNCEnabledWordCount] = {
    0xd503237f, 0xa9bd57f6, 0xa9014ff4, 0xa9027bfd, 0x910083fd, 0x901acde8, 0xf940a500, 0x940150ea,
    0x947902a1, 0xaa0003f3, 0x94013fc7, 0x9479029e, 0xaa0003f4, 0xb01e0e82, 0x912f8042, 0x94014e72,
    0xaa0003f5, 0x947902ec, 0x947902e3, 0x340001d5, 0x947900d1, 0xf12bb01f, 0x54000060, 0xf127f01f,
    0x54000221, 0xa9427bfd, 0xa9414ff4, 0xa8c357f6, 0xd50323ff, 0xca1e07d0, 0xb6f00050, 0xd4388e20,
    0x14790129, 0xa9427bfd, 0xa9414ff4, 0xa8c357f6, 0xd50323ff, 0xca1e07d0, 0xb6f00050, 0xd4388e20,
    0x14790129, 0x52800000, 0xa9427bfd, 0xa9414ff4, 0xa8c357f6, 0xd65f0fff,
};

// SBSIsSystemApertureAvailable (run 2, 17 words): dispatch_once, then the cached byte. Not hooked;
// fingerprinted because the replacement calls it for the original result.
static const uint32_t kDNCAvailableWords[17] = {
    0xd503237f, 0xa9bf7bfd, 0x910003fd, 0xb0243ba8, 0xf9402908, 0xb100051f, 0x540000a1, 0x90243ba8, 0x397f6100,
    0xa8c17bfd, 0xd65f0fff, 0xb0243ba0, 0x91014000, 0xf02731c1, 0x91178021, 0x9400499f, 0x17fffff7,
};

static inline int DNCHasPrefix(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

static inline int DNCHasSuffix(const char *s, const char *suffix) {
    size_t a = strlen(s), b = strlen(suffix);
    return a >= b && strcmp(s + a - b, suffix) == 0;
}

// The resolved (realpath) main executable must be ClockAngel.app/ClockAngel on the sealed system
// volume: /Applications/ or /System/Library/. Never under /var (jailbreak root, containers) or with
// a relative component. The exact location is logged at start and recorded after the first test.
static inline int DNCIsClockAngelExecutablePath(const char *path) {
    if (!path || path[0] != '/' || strstr(path, "/./") || strstr(path, "/../") || strstr(path, "//")) return 0;
    if (strcmp(path, "/Applications/ClockAngel.app/ClockAngel") == 0) return 1;
    return DNCHasPrefix(path, "/System/Library/") && DNCHasSuffix(path, "/ClockAngel.app/ClockAngel");
}

// The hooked answer: YES if the original already says YES (an island device), else the native
// Jindo flag, which is what SBSIsSystemApertureAvailable returns on an island phone. Before `ready`,
// or once a DynamicPen* image has loaded, the original stands.
static inline int DNCEnabledAnswer(int ready, int peninsulaSeen, int original, int enableJindo) {
    if (!ready || peninsulaSeen) return original;
    return original || enableJindo;
}

// Crash guard, two tiers (RESEARCH.md §8.18). Each trips on the third launch within its window and
// then keeps ClockAngel stock until its file is deleted.
// - Unconfirmed launches (10 minutes): a launch counts until the main queue runs DNCStableSeconds
//   after `ready`; then its record is cleared. In device test 6 the hooked work (first call, scene
//   connection, element registration) finished within 0.12 s of `ready`. ClockAngel may be suspended
//   sooner than 3 s (+1.17 s in test 6); the timer then fires at its first resume after the deadline
//   (a suspended process cannot crash). Main queue: a hung main thread never confirms.
// - Launch rate (DNCRateWindowSeconds): every launch counts and is never cleared, so crashes after
//   the confirmation (for example on every expansion) still trip when ClockAngel keeps relaunching.
enum { DNCStableSeconds = 3, DNCRateWindowSeconds = 120, DNCTraceSlotCount = 32 };
_Static_assert(DNCRateWindowSeconds % 60 == 0, "the guard logs its window in minutes");
