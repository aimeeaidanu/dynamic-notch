#import "DNTTrace.h"
#import "DNTGateMap.h"
#import "DNTLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <stdatomic.h>

// -[SBActivityManager _activityStartedWithContentUpdate:]+0x2cc calls SBUIIsSystemApertureEnabled
// (RESEARCH.md §7.7). Its first island answer schedules the second state dump.
static const uint32_t kDNTActivityStartedCall = 0x25b980;

// Written once in DNTTraceConfigure, before the release store of `ready` in DNTInstallHooks.
static uintptr_t sSpringBoardBase, sUIServicesBase;
static BOOL sEnabledFrameVerified;

static _Atomic uintptr_t sSlots[DNTTraceSlotCount];
static atomic_bool sFullLogged, sGateDumped, sActivityDumped;

void DNTTraceConfigure(const DNTTargets *targets) {
    sSpringBoardBase = targets->springBoardBase;
    sUIServicesBase = targets->uiServicesBase;
    sEnabledFrameVerified = targets->enabledFrameVerified;
}

BOOL DNTTraceEnabledFrameVerified(void) {
    return sEnabledFrameVerified;
}

static BOOL DNTTraceFirst(uintptr_t key) {
    DNTTraceResult result = DNTTraceRecord(sSlots, DNTTraceSlotCount, key);
    if (result == DNTTraceFull && !atomic_exchange(&sFullLogged, true)) {
        DNTLog("trace: all %{public}d entries used; later new callers are not logged", DNTTraceSlotCount);
    }
    return result == DNTTraceNew;
}

// The call instruction (return address - 4) as "SB+0x…", "SBUI+0x…" or "<Apple image>+0x…".
static void DNTDescribeCall(uintptr_t returnAddress, char *buffer, size_t size) {
    uintptr_t call = returnAddress - 4;
    Dl_info info;
    if (!returnAddress || !dladdr((const void *)call, &info) || !info.dli_fbase || !info.dli_fname) {
        snprintf(buffer, size, "an unknown address");
        return;
    }
    uintptr_t base = (uintptr_t)info.dli_fbase;
    const char *name = base == sSpringBoardBase  ? "SB"
                       : base == sUIServicesBase ? "SBUI"
                       : DNTIsSystemImagePath(info.dli_fname) ? DNTLastComponent(info.dli_fname)
                                                               : NULL;
    if (!name) {
        snprintf(buffer, size, "a non-system image");
        return;
    }
    snprintf(buffer, size, "%s+0x%lx", name, (unsigned long)(call - base));
}

void DNTTraceUnlistedCall(uintptr_t returnAddress, const char *latch, int mainThread) {
    if (!DNTTraceFirst(DNTTraceKey(returnAddress, 0, 0))) return;
    char call[96];
    DNTDescribeCall(returnAddress, call, sizeof(call));
    DNTLog("trace: S native for unlisted call at %{public}s (latch %{public}s, %{public}s thread)", call, latch,
           mainThread ? "main" : "background");
    DNTGateMapNoteSite(returnAddress - 4);
}

#pragma mark - Activity observer state (main queue)

static void DNTScheduleDump(const char *when, int64_t delayNanoseconds);

void DNTTraceEnabledCall(uintptr_t callerReturnAddress, int island, const char *latch, int mainThread) {
    // Before the table: the dump is scheduled even when every trace slot is used.
    if (island && sSpringBoardBase && callerReturnAddress == sSpringBoardBase + kDNTActivityStartedCall + 4 &&
        !atomic_load(&sActivityDumped) && !atomic_exchange(&sActivityDumped, true)) {
        DNTScheduleDump("1 s after the first activity start", NSEC_PER_SEC);
    }
    if (!DNTTraceFirst(DNTTraceKey(callerReturnAddress, island, 1))) return;
    char call[96];
    DNTDescribeCall(callerReturnAddress, call, sizeof(call));
    DNTLog("trace: SBUIIsSystemApertureEnabled %{public}s for call at %{public}s (latch %{public}s, %{public}s thread)",
           island ? "island (YES)" : "native (NO)", call, latch, mainThread ? "main" : "background");
    if (!island) DNTGateMapNoteSite(callerReturnAddress - 4);
}

void DNTTraceActivityGate(void) {
    if (!atomic_exchange(&sGateDumped, true)) DNTScheduleDump("after _enableActivities:", 0);
}

// Verified state only: SpringBoard's `_activitySystemApertureElementObserver` ivar, whose name and type
// run 2 recorded (RESEARCH.md §7.7). The observer's own ivars were never dumped, so only their names
// and type encodings (class metadata, no instance reads) are logged, once, for a later check.
static void DNTDumpActivityState(const char *when) {
    static BOOL layoutLogged;  // main queue only
    Class springBoard = objc_getClass("SpringBoard");
    Class observerClass = objc_getClass("SBActivitySystemApertureElementObserver");
    UIApplication *app = UIApplication.sharedApplication;
    if (!springBoard || !observerClass || ![app isKindOfClass:springBoard]) {
        DNTLog("activity (%{public}s): SpringBoard or the observer class not found", when);
        return;
    }
    Ivar ivar = class_getInstanceVariable(springBoard, "_activitySystemApertureElementObserver");
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || strcmp(type, "@\"SBActivitySystemApertureElementObserver\"") != 0) {
        DNTLog("activity (%{public}s): observer ivar missing or of an unexpected type", when);
        return;
    }
    id observer = object_getIvar(app, ivar);
    DNTLog("activity (%{public}s): SpringBoard._activitySystemApertureElementObserver = %{public}s", when,
           !observer ? "nil" : object_getClass(observer) == observerClass ? "SBActivitySystemApertureElementObserver"
                                                                          : "an object of another class");
    if (!observer || layoutLogged) return;
    layoutLogged = YES;
    unsigned count = 0;
    Ivar *ivars = class_copyIvarList(observerClass, &count);
    char line[800];
    size_t used = 0;
    line[0] = '\0';
    for (unsigned i = 0; ivars && i < count; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *encoding = ivar_getTypeEncoding(ivars[i]);
        int written = snprintf(line + used, sizeof(line) - used, "%s%s:%s", used ? " " : "", name ? name : "?",
                               encoding ? encoding : "?");
        if (written < 0 || (size_t)written >= sizeof(line) - used) {
            line[used] = '\0';
            DNTLog("activity: observer class ivars (list truncated): %{public}s", line);
            free(ivars);
            return;
        }
        used += (size_t)written;
    }
    free(ivars);
    DNTLog("activity: observer class ivars (%{public}u): %{public}s", count, used ? line : "none");
}

static void DNTScheduleDump(const char *when, int64_t delayNanoseconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delayNanoseconds), dispatch_get_main_queue(), ^{
        @autoreleasepool {
            DNTDumpActivityState(when);
        }
    });
}
