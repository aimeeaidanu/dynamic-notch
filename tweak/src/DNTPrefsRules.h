// DNTPrefsRules.h: the Settings pane's options (0.4.0, RESEARCH.md §8.46). Pure C, no I/O, so
// scripts/test-tweak-rules.sh checks this exact table, and that the pane's Root.plist uses the same keys.
#pragma once

// One bit per option. Every option defaults to on, which is 0.3.8's behavior.
enum {
    DNTPrefEnabled = 1u << 0,          // master switch (respring)
    DNTPrefStatusBarMove = 1u << 1,    // move status-bar items aside for the compact island
    DNTPrefStatusBarFade = 1u << 2,    // fade items that still touch it
    DNTPrefCharging = 1u << 3,         // SpringBoard: charging alert
    DNTPrefSilentMode = 1u << 4,       // SpringBoard: ringer alert
    DNTPrefFaceID = 1u << 5,           // SpringBoard: Face ID padlock (respring)
    DNTPrefAirPods = 1u << 6,          // BluetoothUIService
    DNTPrefTimer = 1u << 7,            // ClockAngel
    DNTPrefNowPlaying = 1u << 8,       // MediaRemoteUI
    DNTPrefMaps = 1u << 9,             // Maps navigation
    DNTPrefAll = (1u << 10) - 1,
};
static const unsigned DNTPrefDefaults = DNTPrefAll;

typedef struct {
    const char *key;  // the Root.plist `key`
    unsigned bit;
} DNTPrefKey;

static const DNTPrefKey kDNTPrefKeys[] = {
    { "enabled", DNTPrefEnabled },
    { "statusBarMove", DNTPrefStatusBarMove },
    { "statusBarFade", DNTPrefStatusBarFade },
    { "charging", DNTPrefCharging },
    { "silentMode", DNTPrefSilentMode },
    { "faceID", DNTPrefFaceID },
    { "airPods", DNTPrefAirPods },
    { "timer", DNTPrefTimer },
    { "nowPlaying", DNTPrefNowPlaying },
    { "maps", DNTPrefMaps },
};
enum { DNTPrefKeyCount = sizeof(kDNTPrefKeys) / sizeof(kDNTPrefKeys[0]) };

// One stored value: 1 on, 0 off, anything else (missing, not a boolean) leaves the default.
static inline unsigned DNTPrefApply(unsigned bits, unsigned bit, int value) {
    if (value == 1) return bits | bit;
    if (value == 0) return bits & ~bit;
    return bits;
}

// The option behind a SpringBoard stage-1 site (DNTRules.h indices 10–13), else 0 (always on).
static inline unsigned DNTPrefSiteBit(int site) {
    switch (site) {
        case 10:  // +[SBLockElementViewProvider deviceSupportsElement]
        case 11:  // -[SBUIPasscodeLockViewBase _accountingForExternallyShownProudLock]
            return DNTPrefFaceID;
        case 12:  // -[SBRingerControl activateRingerHUD:withInitialVolume:fromSource:]
            return DNTPrefSilentMode;
        case 13:  // -[SBStatusBarStateAggregator setBatteryChargingState:]
            return DNTPrefCharging;
        default:
            return 0;
    }
}

// A site answers with the island only if its option is on. Face ID uses the value read at launch, so a
// lock element and its passcode side never disagree; the others use the live value.
static inline int DNTPrefSiteAllows(int site, unsigned live, unsigned atLaunch) {
    unsigned bit = DNTPrefSiteBit(site);
    if (!bit) return 1;
    return ((bit == DNTPrefFaceID ? atLaunch : live) & bit) != 0;
}
