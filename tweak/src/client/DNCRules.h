// DNCRules.h: fingerprints and pure rules of the Live Activity client dylib (RESEARCH.md §8.14, §8.20).
// Pure C, no I/O, so scripts/test-tweak-rules.sh checks this exact table on the Mac.
#pragma once

#include <stdint.h>
#include <string.h>

// Installed name. '-' sorts before '.', so this file sorts just before zDynamicNotch.dylib and never
// counts as "sorts after ours" in the SpringBoard dylib's load-order rules (RESEARCH.md §7.6).
static const char DNCOwnImageName[] = "zDynamicNotch-Client.dylib";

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

// The exact allowlist: island content providers outside SpringBoard whose aperture scene needs
// SBUIIsSystemApertureEnabled to say YES. ClockAngel and MediaRemoteUI are named in the filter plist;
// Maps and BluetoothUIService load through its SpringBoardUIServices entry.
typedef struct {
    const char *bundle;
    const char *executable;  // realpath of the main executable; '*' stands for one whole path component
    const char *name;        // for log lines
} DNCClient;
// M3 (0.3.1, RESEARCH.md §8.36): Maps (navigation) and BluetoothUIService (AirPods) asked in test 23 and
// got NO. Maps is a removable app, so its container directory is a per-install UUID. BluetoothUIService's
// path is the one test 24 logged (0.3.2; 0.3.1 guessed /Applications and stayed an observer).
static const DNCClient kDNCClients[] = {
    { "com.apple.ClockAngel", "/Applications/ClockAngel.app/ClockAngel", "ClockAngel" },
    { "com.apple.MediaRemoteUI", "/Applications/MediaRemoteUI.app/MediaRemoteUI", "MediaRemoteUI" },
    { "com.apple.Maps", "/private/var/containers/Bundle/Application/*/Maps.app/Maps", "Maps" },
    { "com.apple.BluetoothUIService", "/System/Library/CoreServices/BluetoothUIService.app/BluetoothUIService", "BluetoothUIService" },
    // 0.3.6 (RESEARCH.md §8.42): calls. SpringBoard already creates the call's element; with InCallService
    // answering NO, the island showed only the call's status-bar pill (a phone icon, no timer or expansion).
    { "com.apple.InCallService", "/Applications/InCallService.app/InCallService", "InCallService" },
};
enum { DNCClientCount = sizeof(kDNCClients) / sizeof(kDNCClients[0]), DNCTraceSlotCount = 32 };

// Exact match, except that a '*' component in the pattern matches one non-empty component without '/'.
static inline int DNCPathMatches(const char *pattern, const char *path) {
    const char *start = pattern;
    while (*pattern) {
        if (pattern > start && pattern[-1] == '/' && pattern[0] == '*' && (pattern[1] == '/' || pattern[1] == 0)) {
            const char *end = strchr(path, '/');
            if (!end) end = path + strlen(path);
            if (end == path) return 0;
            path = end;
            pattern++;
            continue;
        }
        if (*pattern++ != *path++) return 0;
    }
    return *path == 0;
}

// The client whose bundle identifier and executable path both match, else NULL.
static inline const DNCClient *DNCClientFor(const char *bundle, const char *executable) {
    if (!bundle || !executable) return NULL;
    for (int i = 0; i < DNCClientCount; i++) {
        if (strcmp(bundle, kDNCClients[i].bundle) == 0 && DNCPathMatches(kDNCClients[i].executable, executable)) {
            return &kDNCClients[i];
        }
    }
    return NULL;
}

// M3 (RESEARCH.md §8.35): every other process that loads SpringBoardUIServices (filter plist) observes
// only: the answer stays native and the callers are logged, to find which processes would show island
// content (calls, Maps, AirPods, …). The name used in logs: an Apple bundle identifier, else an Apple
// executable's name, else "a third-party process" (no third-party identity). NULL: stay inert
// (SpringBoard, where zDynamicNotch.dylib owns the gates).
static inline const char *DNCObserverName(const char *bundle, const char *executable) {
    if (bundle && strcmp(bundle, "com.apple.springboard") == 0) return NULL;
    if (!executable) return NULL;
    if (bundle && strncmp(bundle, "com.apple.", 10) == 0) return bundle;
    if (strncmp(executable, "/System/", 8) == 0 || strncmp(executable, "/usr/", 5) == 0) {
        const char *slash = strrchr(executable, '/');
        return slash ? slash + 1 : executable;
    }
    return "a third-party process";
}

// The hooked answer: YES if the original already says YES, else the native Jindo flag, which is what
// SBSIsSystemApertureAvailable returns on an island phone. Before `ready` the original stands.
static inline int DNCEnabledAnswer(int ready, int original, int enableJindo) {
    if (!ready) return original;
    return original || enableJindo;
}
