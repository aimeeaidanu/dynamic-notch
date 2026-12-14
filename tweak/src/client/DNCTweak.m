// DNCTweak.m: the Live Activity client dylib (RESEARCH.md §8.14, §8.20, §8.35). One hook. In the
// allowlisted processes (kDNCClients): SBUIIsSystemApertureEnabled returns the native Jindo flag, as it does on
// an island phone, so the process's aperture scene publishes its element (the timer in ClockAngel,
// Now Playing in MediaRemoteUI, navigation in Maps, AirPods in BluetoothUIService; 0.3.1). In every other process that loads SpringBoardUIServices, except
// SpringBoard, it only observes: the answer stays native and each caller is logged once (M3 discovery).
// Every failed step logs one reason and returns with nothing installed.
#import "DNCControls.h"
#import "DNCRules.h"
#import "../DNTEnvironment.h"
#import "../DNTFingerprints.h"
#import "../DNTLog.h"
#import "../DNTMemory.h"
#import <dlfcn.h>
#import <limits.h>
#import <mach-o/dyld.h>
#import <pthread.h>
#import <ptrauth.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import <substrate.h>

typedef BOOL (*DNCBoolFunction)(void);

typedef struct {
    void *enabledSymbol;    // SBUIIsSystemApertureEnabled as dlsym returned it (signed)
    uintptr_t enabledAddress;
    void *availableSymbol;  // SBSIsSystemApertureAvailable, signed
    void *enableJindoSymbol;
} DNCTargets;

// Written in %ctor before MSHookFunction, so before the replacement can run at all; sReady (release
// store, acquire load) then says whether the hook was verified.
static DNCBoolFunction sAvailable;
static DNCBoolFunction sEnableJindo;
static uintptr_t sMainBase;
static const DNCClient *sClient;
static atomic_bool sReady;
static _Atomic uintptr_t sSlots[DNCTraceSlotCount];
static atomic_bool sFullLogged;
static char sObserverName[128];
static DNCClient sObserver;  // sClient == &sObserver: observe only, answers stay native
static char sObserverPath[PATH_MAX];
static atomic_bool sObserverNamed;

static BOOL DNCObserving(void) {
    return sClient == &sObserver;
}

#pragma mark - Identity, load rules, resolution (read-only)

// Step 1: an allowlisted process (bundle identifier and resolved main executable both match), else an
// observer (any other process that loads SpringBoardUIServices, except SpringBoard), else inert.
static const DNCClient *DNCIdentify(const char **reason) {
    char dyldPath[PATH_MAX], resolved[PATH_MAX];
    uint32_t size = sizeof(dyldPath);
    const char *bundle = NSBundle.mainBundle.bundleIdentifier.UTF8String;
    if (_NSGetExecutablePath(dyldPath, &size) != 0 || !realpath(dyldPath, resolved)) {
        *reason = "main executable path unresolved";
        return NULL;
    }
    const DNCClient *client = DNCClientFor(bundle, resolved);
    if (client) {
        DNTLog("start: process %{public}s, executable %{public}s", client->bundle, resolved);
        return client;
    }
    const char *name = DNCObserverName(bundle, resolved);
    if (!name) {
        *reason = "SpringBoard (zDynamicNotch.dylib owns it)";
        return NULL;
    }
    strlcpy(sObserverName, name, sizeof(sObserverName));
    // Apple processes only (no third-party identity): the path a later allowlist entry needs, logged with
    // the first caller (0.3.5: observers log nothing until something asks).
    if (name == bundle) strlcpy(sObserverPath, resolved, sizeof(sObserverPath));
    sObserver = (DNCClient){ sObserverName, NULL, sObserverName };
    return &sObserver;
}

// Step 2: no DynamicPen* image loaded in this process.
static BOOL DNCLoadAllows(void) {
    DNTLoadedScan scan = { 0, 0, 0 };
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (path) DNTScanLoadedImage(&scan, path);
    }
    if (scan.sawPeninsula) {
        DNTLogError("load: refusing, a DynamicPen* image is loaded");
        return NO;
    }
    return YES;
}

static BOOL DNCFail(const char *what) {
    DNTLogError("resolve: refusing, %{public}s", what);
    return NO;
}

// dlsym, stripped, and the owning image's path must be exactly `imagePath`.
static uintptr_t DNCSymbol(const char *name, const char *imagePath, void **outSigned) {
    void *symbol = dlsym(RTLD_DEFAULT, name);
    uintptr_t address = DNTStrip(symbol);
    Dl_info info;
    if (!address || !dladdr((const void *)address, &info) || !info.dli_fname || strcmp(info.dli_fname, imagePath) != 0) {
        return 0;
    }
    *outSigned = symbol;
    return address;
}

// The tail call at `offset` is a B whose stub reaches `target`.
static BOOL DNCTailCallReaches(uintptr_t function, uint32_t offset, uintptr_t target) {
    uint32_t word = kDNCEnabledWords[offset / 4];
    if (!DNPIsDirectBranch(word)) return NO;
    return DNTResolveStub(DNPBranchImm26Target(word, function + offset)) == target;
}

// Step 3: framework ownership, whole-function fingerprints and both tail-call targets.
static BOOL DNCResolve(DNCTargets *targets) {
    memset(targets, 0, sizeof(*targets));
    void *enabled = NULL, *available = NULL, *jindo = NULL;
    uintptr_t enabledAddress = DNCSymbol("SBUIIsSystemApertureEnabled", kDNCUIServicesPath, &enabled);
    uintptr_t availableAddress = DNCSymbol("SBSIsSystemApertureAvailable", kDNCServicesPath, &available);
    uintptr_t jindoAddress = DNCSymbol("SBSEnableJindo", kDNCServicesPath, &jindo);
    if (!enabledAddress) return DNCFail("SBUIIsSystemApertureEnabled not in SpringBoardUIServices");
    if (!availableAddress || !jindoAddress) return DNCFail("SBSIsSystemApertureAvailable or SBSEnableJindo not in SpringBoardServices");
    if (!DNTCodeMatches(enabledAddress, kDNCEnabledWords, DNCEnabledWordCount)) {
        return DNCFail("SBUIIsSystemApertureEnabled fingerprint mismatch");
    }
    if (!DNTCodeMatches(availableAddress, kDNCAvailableWords, sizeof(kDNCAvailableWords) / sizeof(uint32_t))) return DNCFail("SBSIsSystemApertureAvailable fingerprint mismatch");
    if (!DNTCodeMatches(jindoAddress, kDNTEnableJindoWords, sizeof(kDNTEnableJindoWords) / sizeof(uint32_t))) return DNCFail("SBSEnableJindo fingerprint mismatch");
    if (!DNCTailCallReaches(enabledAddress, DNCEnableJindoBranch, jindoAddress) ||
        !DNCTailCallReaches(enabledAddress, DNCAvailableBranch, availableAddress)) {
        return DNCFail("SBUIIsSystemApertureEnabled tail-call targets differ");
    }
    targets->enabledSymbol = enabled;
    targets->enabledAddress = enabledAddress;
    targets->availableSymbol = available;
    targets->enableJindoSymbol = jindo;
    if (!DNCObserving()) DNTLog("resolve: ok (SBUIIsSystemApertureEnabled 46 words, SBSIsSystemApertureAvailable, SBSEnableJindo)");
    return YES;
}

#pragma mark - Replacement

// The loaded MH_EXECUTE image, for "<process>+0x…" in the caller lines; 0 if none.
static uintptr_t DNCMainImageBase(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const struct mach_header *header = _dyld_get_image_header(i);
        if (header && header->filetype == MH_EXECUTE) return (uintptr_t)header;
    }
    return 0;
}

// The call instruction (return address - 4) as "<process>+0x…", "<Apple image>+0x…" or neither.
static void DNCDescribeCall(uintptr_t returnAddress, char *buffer, size_t size) {
    uintptr_t call = returnAddress - 4;
    Dl_info info;
    if (!returnAddress || !dladdr((const void *)call, &info) || !info.dli_fbase || !info.dli_fname) {
        snprintf(buffer, size, "an unknown address");
        return;
    }
    uintptr_t base = (uintptr_t)info.dli_fbase;
    const char *name = base == sMainBase ? sClient->name
                       : DNTIsSystemImagePath(info.dli_fname) ? DNTLastComponent(info.dli_fname)
                                                               : NULL;
    if (!name) {
        snprintf(buffer, size, "a non-system image");
        return;
    }
    snprintf(buffer, size, "%s+0x%lx", name, (unsigned long)(call - base));
}

// Once per caller and answer. x30 is the caller of SBUIIsSystemApertureEnabled for a BL through a
// stub; for a caller's own tail call it is that caller's caller.
static void DNCLogCall(uintptr_t returnAddress, BOOL original, BOOL answer) {
    DNTTraceResult result = DNTTraceRecord(sSlots, DNCTraceSlotCount, DNTTraceKey(returnAddress, answer, 1));
    if (result == DNTTraceFull && !atomic_exchange(&sFullLogged, true)) {
        DNTLog("enabled: all %{public}d caller entries used; later new callers are not logged", DNCTraceSlotCount);
    }
    if (result != DNTTraceNew) return;
    char call[96];
    DNCDescribeCall(returnAddress, call, sizeof(call));
    if (DNCObserving()) {
        if (sObserverPath[0] && !atomic_exchange(&sObserverNamed, true)) {
            DNTLog("observe: %{public}s is %{public}s", sClient->name, sObserverPath);
        }
        DNTLog("observe: %{public}s asks SBUIIsSystemApertureEnabled at %{public}s, native answer %{public}s (%{public}s thread)",
               sClient->name, call, answer ? "YES" : "NO", pthread_main_np() ? "main" : "background");
        return;
    }
    DNTLog("enabled: SBUIIsSystemApertureEnabled original %{public}s, answer %{public}s, for call at %{public}s (%{public}s thread)",
           original ? "YES" : "NO", answer ? "YES" : "NO", call, pthread_main_np() ? "main" : "background");
}

// Never calls the original: outside SpringBoard it returns exactly SBSIsSystemApertureAvailable()
// (kDNCEnabledWords, +0xa0), which is called here instead, so no trampoline is needed.
static BOOL DNCEnabledReplacement(void) {
    uintptr_t ra = (uintptr_t)ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address);
    BOOL original = sAvailable();
    int ready = atomic_load_explicit(&sReady, memory_order_acquire);
    int jindo = ready && !original && !DNCObserving() ? sEnableJindo() : 0;
    BOOL answer = DNCObserving() ? original : DNCEnabledAnswer(ready, original, jindo) ? YES : NO;
    if (ready) DNCLogCall(ra, original, answer);
    return answer;
}

#pragma mark - %ctor

static void DNCStart(void) {
    const char *reason = "";
    sClient = DNCIdentify(&reason);
    if (!sClient || !DNTIsExactDevice(&reason)) {
        DNTLog("start: inert, %{public}s", reason);
        return;
    }
    int legacyKillErrno, killErrno, armErrno;
    DNTArming arming = DNTReadArmingErrors(&legacyKillErrno, &killErrno, &armErrno);  // shared with SpringBoard
    if (arming != DNTArmingArmed) {
        DNTLog("start: inert, %{public}s (legacy kill switch errno %{public}d, kill switch errno %{public}d, "
               "arm file errno %{public}d)",
               DNTArmingName(arming), legacyKillErrno, killErrno, armErrno);
        return;
    }
    DNCTargets targets;
    if (!DNCLoadAllows() || !DNCResolve(&targets)) return;
    sEnableJindo = (DNCBoolFunction)targets.enableJindoSymbol;
    if (!sEnableJindo()) {  // natively true; without it there is nothing to enable
        DNTLogError("start: refusing, SBSEnableJindo() is false");
        return;
    }
    sAvailable = (DNCBoolFunction)targets.availableSymbol;
    sMainBase = DNCMainImageBase();
    // The replacement never calls the original, so no trampoline is requested (NULL).
    MSHookFunction(targets.enabledSymbol, (void *)DNCEnabledReplacement, NULL);
    uint32_t entry[4];
    if (!DNTRead(targets.enabledAddress, entry, sizeof(entry)) || DNTWordsEqual(entry, kDNCEnabledWords, 4)) {
        DNTLogError("hooks: SBUIIsSystemApertureEnabled entry unchanged after MSHookFunction; staying stock");
        return;
    }
    atomic_store_explicit(&sReady, true, memory_order_release);
    if (DNCObserving()) return;  // quiet until a caller asks
    DNTLog("hooks: installed; ready (SBUIIsSystemApertureEnabled answers SBSEnableJindo() in %{public}s)", sClient->name);
    if (sClient == &kDNCClients[0]) DNCInstallControlsHook();  // ClockAngel: expanded timer buttons
}

__attribute__((constructor)) static void DNCConstructor(void) {
    @autoreleasepool {
        DNCStart();
    }
}
