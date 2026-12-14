#import "DNTEnvironment.h"
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <unistd.h>

// Shared by both dylibs (RESEARCH.md §8.15): Dopamine issues every process a read extension for the
// jailbreak root, so ClockAngel's sandbox can lstat these; it cannot see /var/mobile/Library/Preferences.
static const char kDNTKillSwitchPath[] = "/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled";
static const char kDNTArmPath[] = "/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed";
// Pre-0.1.4 kill switch: still honored (fail closed). The pre-0.1.4 arm file no longer arms.
static const char kDNTLegacyKillSwitchPath[] = "/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled";

// sysctl string equality; NO if it cannot be read or does not fit.
static BOOL DNTSysctlEquals(const char *name, const char *expected) {
    char buffer[64] = {0};
    size_t size = sizeof(buffer) - 1;
    if (sysctlbyname(name, buffer, &size, NULL, 0) != 0) return NO;
    return strcmp(buffer, expected) == 0;
}

BOOL DNTIsExactTarget(const char **reason) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        *reason = "process is not SpringBoard";
        return NO;
    }
    return DNTIsExactDevice(reason);
}

BOOL DNTIsExactDevice(const char **reason) {
    if (!DNTSysctlEquals("hw.machine", "iPhone14,7")) {
        *reason = "device is not iPhone14,7";
        return NO;
    }
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    if (v.majorVersion != 16 || v.minorVersion != 4 || v.patchVersion != 1) {
        *reason = "iOS version is not 16.4.1";
        return NO;
    }
    if (!DNTSysctlEquals("kern.osversion", "20E252")) {  // also excludes Rapid Security Response 16.4.1 (a)
        *reason = "build is not 20E252";
        return NO;
    }
    if (access("/var/jb", F_OK) != 0) {
        *reason = "/var/jb missing (not a rootless jailbreak)";
        return NO;
    }
    return YES;
}

DNTArming DNTReadArming(void) {
    int legacyKillErrno, killErrno, armErrno;
    return DNTReadArmingErrors(&legacyKillErrno, &killErrno, &armErrno);
}

DNTArming DNTReadArmingErrors(int *legacyKillErrno, int *killErrno, int *armErrno) {
    // lstat: a symlink (even a dangling one) at a kill-switch path counts as present, and only a
    // regular file, not a symlink, arms. /var/jb itself is a symlink; lstat follows it (not final).
    struct stat st;
    int legacyKillResult = lstat(kDNTLegacyKillSwitchPath, &st);
    *legacyKillErrno = legacyKillResult == 0 ? 0 : errno;
    int killResult = lstat(kDNTKillSwitchPath, &st);
    *killErrno = killResult == 0 ? 0 : errno;
    int armResult = lstat(kDNTArmPath, &st);
    *armErrno = armResult == 0 ? 0 : errno;
    return DNTArmingDecideShared(legacyKillResult, *legacyKillErrno, killResult, *killErrno, armResult,
                                 armResult == 0 && S_ISREG(st.st_mode));
}

const char *DNTArmingName(DNTArming arming) {
    switch (arming) {
        case DNTArmingArmed: return "armed";
        case DNTArmingNotArmed: return "not armed (no arm file)";
        case DNTArmingKilled: return "kill switch present";
    }
    return "unknown";
}
