// DNTTweak.m: %ctor order (RESEARCH.md §8.2, revised for risk 10 in M1b). Every failed step logs one
// reason and returns with nothing installed. Steps 1–5 only read; step 6 is the first write (the
// crash-guard record) and comes before the first call into SpringBoard code (step 7).
#import "DNTCrashGuard.h"
#import "DNTEnable.h"
#import "DNTEnvironment.h"
#import "DNTLoadOrder.h"
#import "DNTLog.h"
#import "DNTPrefs.h"
#import "DNTResolve.h"

typedef long (*DNTSubtypeFunction)(void);

static const char kDNTGuardPath[] = "/var/mobile/Library/Logs/DynamicNotch/tweak.launches";

static void DNTStart(void) {
    const char *reason = "";
    if (!DNTIsExactTarget(&reason)) {  // 1
        DNTLog("start: inert, %{public}s", reason);
        return;
    }
    DNTPrefsPublishActive(false);  // the state outlives SpringBoard: clear the last launch's
    DNTArming arming = DNTReadArming();  // 2
    if (arming != DNTArmingArmed) {
        DNTLog("start: inert, %{public}s", DNTArmingName(arming));
        return;
    }
    DNTPrefsLoad();  // 2b: the Settings master switch (the kill switch above always wins)
    if (!(DNTPrefs() & DNTPrefEnabled)) {
        DNTLog("start: inert, turned off in Settings");
        return;
    }
    DNTGuardState history;
    if (!DNTCrashGuardCheck(kDNTGuardPath, &history)) return;  // 3
    if (!DNTLoadOrderAllows()) return;          // 4
    DNTTargets targets;
    if (!DNTResolveTargets(&targets)) return;   // 5
    if (!DNTCrashGuardRecordAttempt(kDNTGuardPath, &history)) return;  // 6: counted from here on
    // A launch that keeps SpringBoard's main queue running this long is not a crash loop: its record
    // is cleared, so deliberate resprings never accumulate toward the trip.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, DNTGuardStableSeconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        DNTCrashGuardConfirm(kDNTGuardPath);
    });
    long native = ((DNTSubtypeFunction)targets.subtypeSymbol)();  // 7: may run S's once-block
    if (native != DNTSubtypeNative) {
        DNTLogError("start: refusing, native SBFEffectiveArtworkSubtype() = %{public}ld, expected 2532", native);
        return;
    }
    DNTLog("start: native SBFEffectiveArtworkSubtype() = 2532");
    DNTRegisterImageCallback();  // 8
    DNTInstallHooks(&targets);   // 9
}

__attribute__((constructor)) static void DNTConstructor(void) {
    @autoreleasepool {
        DNTStart();
    }
}
