#import "DNTEnable.h"
#import "DNTFingerprints.h"
#import "DNTEnvironment.h"
#import "DNTGeometry.h"
#import "DNTLog.h"
#import "DNTPrefs.h"
#import "DNTShape.h"
#import "DNTStatusBar.h"
#import "DNTTrace.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <pthread.h>
#import <ptrauth.h>
#import <stdatomic.h>
#import <substrate.h>

typedef BOOL (*DNTBoolFunction)(void);
// -init consumes its receiver and returns a +1 object. The hook and the stored original are typed
// the same way, so ARC neither over-releases nor leaks on the normal path.
typedef id (*DNTInitIMP)(__attribute__((ns_consumed)) id, SEL) __attribute__((ns_returns_retained));

// Written once in %ctor before the release store of sReady; read only after an acquire load of it.
static uintptr_t sSiteReturns[DNTStage1SiteCount];
static uintptr_t sSubtypeAddress;         // stripped, reads only
static uint32_t sPatchedEntry[4];         // S's first words after our patch
static DNTBoolFunction sEnableJindo;      // SBSEnableJindo, signed
static DNTInitIMP sPillInit;              // verified original, signed

static atomic_bool sReady;
static _Atomic int sLatch = DNTLatchUndecided;
static atomic_bool sPeninsulaSeen;
static _Atomic uintptr_t sPillToken;      // 0 or the owning pthread_t (DNTRules.h)
static _Atomic uint32_t sLogged;          // log-once bits, below
static _Atomic uint32_t sLoggedIsland;    // bit i: first island answer at site i (diagnostic)
static _Atomic uint32_t sLoggedOff;       // bit i: site i answered natively because Settings turned it off
static unsigned sPrefsAtLaunch;           // the options at step 9 (Face ID applies after a respring)

enum {
    DNTLoggedSiteBits = (1u << DNTStage1SiteCount) - 1,  // bit i: pre-latch/stock answer at site i
    DNTLoggedTokenUnmatched = 1u << 16,  // token consumed at a call that was not 4fe9ec
    DNTLoggedTokenMatched = 1u << 17,
    DNTLoggedTokenBusy = 1u << 18,
    DNTLoggedTokenUnused = 1u << 19,
    DNTLoggedDeferred = 1u << 20,        // tentative decision at da298 left the latch undecided
    DNTLoggedOffMain = 1u << 21,
    DNTLoggedPeninsulaAfterYes = 1u << 22,
};

static BOOL DNTFirstTime(uint32_t bit) {
    return (atomic_fetch_or(&sLogged, bit) & bit) == 0;
}

BOOL DNTLatchIsYes(void) {
    return atomic_load(&sLatch) == DNTLatchYes;
}

static const char *DNTLatchName(int state) {
    switch (state) {
        case DNTLatchUndecided: return "undecided";
        case DNTLatchDeciding: return "deciding";
        case DNTLatchYes: return "yes";
        case DNTLatchNo: return "no";
    }
    return "?";
}

#pragma mark - Latch decision (site 749360, or tentatively da298; main thread)

static BOOL DNTDecisionChecks(const char **reason) {
    if (DNTReadArming() != DNTArmingArmed) {
        *reason = "kill switch present or arm file removed";
        return NO;
    }
    uint32_t entry[4];
    if (!DNTRead(sSubtypeAddress, entry, sizeof(entry)) || !DNTWordsEqual(entry, sPatchedEntry, 4)) {
        *reason = "SBFEffectiveArtworkSubtype entry changed after our patch";
        return NO;
    }
    if (!DNTNotchMatches(reason)) return NO;
    if (!sEnableJindo()) {
        *reason = "SBSEnableJindo() is false";
        return NO;
    }
    if (atomic_load(&sPeninsulaSeen)) {
        *reason = "a DynamicPen* image loaded";
        return NO;
    }
    *reason = "all checks passed";
    return YES;
}

// Site 749360 stores "yes" or "no". Tentative (site da298): only "yes" is stored; a failed check
// returns the latch to undecided, so site 749360 then decides exactly as before (RESEARCH.md §8.10).
static int DNTDecideLatch(int site, BOOL tentative) {
    int current;
    // Fails only when the add-image callback already moved the latch to "no". A reentrant call during
    // the decision never gets here: it reads "deciding" and DNTSubtypeAnswer gives the native answer.
    if (!DNTLatchBegin(&sLatch, &current)) return current;
    const char *reason = "";
    BOOL passed = DNTDecisionChecks(&reason);
    int final = tentative ? DNTLatchFinishTentative(&sLatch, passed) : DNTLatchFinish(&sLatch, passed);
    if (final == DNTLatchUndecided) {
        if (DNTFirstTime(DNTLoggedDeferred)) {
            DNTLog("latch: not decided at %{public}s+0x%{public}x (%{public}s); left to SB+0x749360",
                   DNTSiteImage(site), DNTSiteOffset(site), reason);
        }
        return final;
    }
    // A tentative decision ends in "no" only when the add-image callback stored it.
    DNTLog("latch: decided %{public}s at %{public}s+0x%{public}x (%{public}s)", DNTLatchName(final),
           DNTSiteImage(site), DNTSiteOffset(site),
           final == DNTLatchNo && (passed || tentative) ? "a DynamicPen* image loaded during the decision" : reason);
    return final;
}

#pragma mark - SBFEffectiveArtworkSubtype replacement

// Diagnostic for device tests: shows which allowlisted sites ran after "yes" (for example whether
// da298 ran after the decision). The load keeps the fetch_or off the common path.
static void DNTLogIslandAnswer(int site) {
    uint32_t bit = 1u << site;
    if (atomic_load(&sLoggedIsland) & bit) return;
    if (atomic_fetch_or(&sLoggedIsland, bit) & bit) return;
    DNTLog("subtype: first island answer at %{public}s+0x%{public}x", DNTSiteImage(site), DNTSiteOffset(site));
}

static void DNTLogNativeAnswer(int site, int hadToken, int latch, int mainThread) {
    if (site == DNTDecisionSite && !mainThread) {
        if (DNTFirstTime(DNTLoggedOffMain)) DNTLog("latch: site SB+0x749360 reached off the main thread; native answer");
        return;
    }
    if (site >= 0 && DNTFirstTime(1u << site)) {
        DNTLog("subtype: native answer at %{public}s+0x%{public}x (latch %{public}s, %{public}s thread%{public}s)",
               DNTSiteImage(site), DNTSiteOffset(site), DNTLatchName(latch), mainThread ? "main" : "background",
               hadToken ? ", pill token" : "");
    }
}

// x30 matched 6f18c + 4, so the frame record our frame points to is SBUIIsSystemApertureEnabled's
// (built at +0x0c/+0x10, x29 untouched until +0x50: verified words, RESEARCH.md §8.11). Its saved x30
// is that function's caller. Both records must be aligned and inside this thread's stack, the
// caller's above ours, and both are read with vm_read_overwrite (DNTRead), so a bad pointer is
// refused or fails the read instead of faulting. 0 if anything does not hold.
static uintptr_t DNTEnabledCaller(uintptr_t frame) {
    pthread_t thread = pthread_self();
    uintptr_t high = (uintptr_t)pthread_get_stackaddr_np(thread);  // the stack grows down from here
    size_t size = pthread_get_stacksize_np(thread);
    if (!high || size == 0 || high < size) return 0;
    uintptr_t low = high - size;
    uintptr_t callerFrame = 0;
    if (!DNTFrameRecordInStack(frame, low, high) || !DNTRead(frame, &callerFrame, sizeof(callerFrame))) return 0;
    uintptr_t record[2];
    if (!DNTCallerRecordPlausible(callerFrame, frame, low, high) || !DNTRead(callerFrame, record, sizeof(record))) return 0;
    uintptr_t caller = (uintptr_t)ptrauth_strip((void *)record[1], ptrauth_key_return_address);
    return caller && (caller & 3) == 0 ? caller : 0;
}

// Never calls the original: S is a once-cached getter whose native value (2532) was read in %ctor.
static long DNTSubtypeReplacement(void) {
    uintptr_t ra = (uintptr_t)ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address);
    // Consumed unconditionally, before the site test, so it can never reach a later caller.
    int hadToken = DNTTokenConsume(&sPillToken, (uintptr_t)pthread_self());
    int ready = atomic_load_explicit(&sReady, memory_order_acquire);
    if (!ready) return DNTSubtypeNative;
    int site = DNTSiteIndex(sSiteReturns, ra);
    int latch = atomic_load(&sLatch);
    int mainThread = pthread_main_np() != 0;
    if (hadToken && DNTFirstTime(site == DNTPillSiteIndex ? DNTLoggedTokenMatched : DNTLoggedTokenUnmatched)) {
        DNTLog("subtype: pill token consumed at %{public}s", site == DNTPillSiteIndex ? "SB+0x4fe9ec (expected)"
                                                                                     : "another caller (unexpected x30)");
    }
    long answer = DNTSubtypeNative;
    switch (DNTSubtypeAnswer(ready, site, hadToken, latch, mainThread)) {
        case DNTAnswerIsland:
            if (site >= 0 && !DNTPrefSiteAllows(site, DNTPrefs(), sPrefsAtLaunch)) {
                // 0.4.0: the feature is off in Settings; its stock (notch) path, as before 0.3.1.
                if (!(atomic_fetch_or(&sLoggedOff, 1u << site) & (1u << site))) {
                    DNTLog("subtype: native answer at %{public}s+0x%{public}x (off in Settings)", DNTSiteImage(site),
                           DNTSiteOffset(site));
                }
                break;
            }
            if (site >= 0) DNTLogIslandAnswer(site);
            answer = DNTSubtypeIsland;
            break;
        case DNTAnswerDecide:
            answer = DNTDecideLatch(site, NO) == DNTLatchYes ? DNTSubtypeIsland : DNTSubtypeNative;
            break;
        case DNTAnswerTryDecide:
            answer = DNTDecideLatch(site, YES) == DNTLatchYes ? DNTSubtypeIsland : DNTSubtypeNative;
            break;
        case DNTAnswerNative:
            if (site >= 0 || hadToken) DNTLogNativeAnswer(site, hadToken, latch, mainThread);
            else DNTTraceUnlistedCall(ra, DNTLatchName(latch), mainThread);
            break;
    }
    // Diagnostic trace (RESEARCH.md §8.11), after the answer is fixed; it never changes it.
    if (site == DNTEnabledSite && DNTTraceEnabledFrameVerified()) {
        uintptr_t caller = DNTEnabledCaller((uintptr_t)__builtin_frame_address(0));
        if (caller) DNTTraceEnabledCall(caller, answer == DNTSubtypeIsland, DNTLatchName(latch), mainThread);
    }
    return answer;
}

#pragma mark - Pill provider -init (token)

static id DNTPillInitReplacement(__attribute__((ns_consumed)) id object, SEL _cmd) __attribute__((ns_returns_retained)) {
    uintptr_t thread = (uintptr_t)pthread_self();
    // Armed only once S is hooked and ready; before that nothing would consume it.
    int armed = atomic_load_explicit(&sReady, memory_order_acquire) && DNTTokenArm(&sPillToken, thread);
    if (!armed && atomic_load_explicit(&sReady, memory_order_acquire) && DNTFirstTime(DNTLoggedTokenBusy)) {
        DNTLogError("pill: token already held; no token for this init");
    }
    // @finally clears the token if -init unwinds: an exception caught further up must not leave it
    // armed for a later S call on this thread. Unwinding through ARC code without
    // -fobjc-arc-exceptions can leak `object`, never over-release it.
    @try {
        return sPillInit(object, _cmd);
    } @finally {
        if (armed && DNTTokenConsume(&sPillToken, thread) && DNTFirstTime(DNTLoggedTokenUnused)) {
            DNTLogError("pill: init returned without calling SBFEffectiveArtworkSubtype; token cleared");
        }
    }
}

#pragma mark - Add-image callback

static void DNTImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname || !DNTIsPeninsulaName(DNTLastComponent(info.dli_fname))) return;
    atomic_store(&sPeninsulaSeen, true);
    int state = DNTLatchRefuse(&sLatch);
    if (state == DNTLatchYes) {
        if (DNTFirstTime(DNTLoggedPeninsulaAfterYes)) DNTLogError("load: a DynamicPen* image loaded after the latch said yes (log only)");
    } else {
        DNTLogError("load: a DynamicPen* image loaded; latch %{public}s", DNTLatchName(state));
    }
}

void DNTRegisterImageCallback(void) {
    _dyld_register_func_for_add_image(DNTImageAdded);
}

#pragma mark - Installation (%ctor step 9)

static BOOL DNTInstallPillHook(const DNTTargets *targets) {
    // Set before hooking: the replacement can run as soon as MSHookMessageEx returns.
    IMP verified = targets->pillInitIMP;
    sPillInit = (DNTInitIMP)verified;
    IMP reported = NULL;
    MSHookMessageEx(targets->pillClass, method_getName(targets->pillInit), (IMP)DNTPillInitReplacement, &reported);
    if (DNTStrip((const void *)reported) != DNTStrip((const void *)verified)) {
        DNTLogError("hooks: pill init original differs from the verified implementation");
        return NO;
    }
    return YES;
}

void DNTInstallHooks(const DNTTargets *targets) {
    if (atomic_load(&sPeninsulaSeen)) {
        DNTLogError("hooks: not installed, a DynamicPen* image loaded during startup");
        return;
    }
    memcpy(sSiteReturns, targets->siteReturns, sizeof(sSiteReturns));
    sPrefsAtLaunch = DNTPrefs();
    DNTTraceConfigure(targets);
    sSubtypeAddress = targets->subtypeAddress;
    sEnableJindo = (DNTBoolFunction)targets->enableJindoSymbol;

    // Stop at the first mismatch: no further hook is installed.
    if (!DNTInstallPillHook(targets) || !DNTInstallGeometryHooks(targets)) {
        // The hooks already installed never change a value (without `ready` the latch is never decided).
        // They forward to the step-5 verified Apple implementations, so whatever was swizzled in between
        // is bypassed for those methods: not strictly stock, deliberately the verified code.
        DNTLogError("hooks: an Objective-C hook reported an unexpected original; S not hooked, staying stock");
        return;
    }

    // Last: the replacement never calls the original, so no trampoline is requested (NULL).
    MSHookFunction(targets->subtypeSymbol, (void *)DNTSubtypeReplacement, NULL);
    uint32_t entry[4];
    if (!DNTRead(sSubtypeAddress, entry, sizeof(entry)) || DNTWordsEqual(entry, kDNTSubtypeWords, 4)) {
        DNTLogError("hooks: SBFEffectiveArtworkSubtype entry unchanged after MSHookFunction; staying stock");
        return;
    }
    memcpy(sPatchedEntry, entry, sizeof(sPatchedEntry));
    atomic_store_explicit(&sReady, true, memory_order_release);
    DNTLog("hooks: installed; ready (latch undecided until SB+0xda298 or SB+0x749360)");
    DNTInstallShapeHook(targets->springBoardBase);  // cosmetic, inert until the latch says yes
    DNTInstallStatusBarHook();                      // cosmetic, follows the shape hook's island span
    DNTPrefsObserve(^{ DNTStatusBarPrefsChanged(); });  // 0.4.0: the status-bar options apply at once
    DNTPrefsPublishActive(true);                         // for the Settings pane's status row
}
