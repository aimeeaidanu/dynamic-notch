// DNCTweak.m: the ClockAngel dylib (RESEARCH.md §8.13 proposal, §8.14). One hook:
// SBUIIsSystemApertureEnabled returns the native Jindo flag in com.apple.ClockAngel only, as it does
// on an island phone, so ClockAngel's aperture client presents the timer. %ctor order mirrors
// DNTTweak.m: every failed step logs one reason and returns with nothing installed. Steps 1–6 only
// read; step 7 is the first write (this dylib's own guard file), before the first native call (8).
#import "DNCRules.h"
#import "../DNTCrashGuard.h"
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
#import <substrate.h>

typedef BOOL (*DNCBoolFunction)(void);

// Under /var/jb/var/mobile, which Dopamine 2.x makes read-write for every process (RESEARCH.md §8.15).
static const char kDNCGuardPath[] = "/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches";
static const char kDNCRatePath[] = "/var/jb/var/mobile/Library/DynamicNotch/clockangel.rate";
static const char kDNCInstalledPath[] = "/var/jb/usr/lib/TweakInject/zDynamicNotch-ClockAngel.dylib";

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
static atomic_bool sReady;
static atomic_bool sPeninsulaSeen;
static _Atomic uintptr_t sSlots[DNCTraceSlotCount];
static atomic_bool sFullLogged;

#pragma mark - Identity, load rules, resolution (read-only)

// Step 1: this process is Apple's ClockAngel: bundle identifier, CFBundleExecutable, and a main
// executable that NSBundle and dyld agree on, on the system volume (DNCIsClockAngelExecutablePath).
static BOOL DNCIsClockAngel(const char **reason) {
    NSBundle *bundle = NSBundle.mainBundle;
    if (![bundle.bundleIdentifier isEqualToString:@"com.apple.ClockAngel"]) {
        *reason = "process is not com.apple.ClockAngel";
        return NO;
    }
    id executable = [bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if (![executable isKindOfClass:NSString.class] || ![executable isEqualToString:@"ClockAngel"]) {
        *reason = "CFBundleExecutable is not ClockAngel";
        return NO;
    }
    char dyldPath[PATH_MAX], bundlePath[PATH_MAX], resolved[PATH_MAX], bundleResolved[PATH_MAX];
    uint32_t size = sizeof(dyldPath);
    // getFileSystemRepresentation returns NO instead of raising (fileSystemRepresentation can raise).
    NSString *executablePath = bundle.executablePath;
    if (_NSGetExecutablePath(dyldPath, &size) != 0 || !realpath(dyldPath, resolved) || !executablePath ||
        ![executablePath getFileSystemRepresentation:bundlePath maxLength:sizeof(bundlePath)] ||
        !realpath(bundlePath, bundleResolved) || strcmp(resolved, bundleResolved) != 0) {
        *reason = "main executable path unresolved or not the bundle's";
        return NO;
    }
    if (!DNCIsClockAngelExecutablePath(resolved)) {
        DNTLogError("start: executable at %{public}s", resolved);  // an Apple path: safe to log
        *reason = "main executable is not ClockAngel.app/ClockAngel on the system volume";
        return NO;
    }
    DNTLog("start: process com.apple.ClockAngel, executable %{public}s", resolved);
    return YES;
}

// Step 5: no DynamicPen* image loaded, and our image is the installed file (realpath: /var/jb is a link).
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
    Dl_info info;
    char own[PATH_MAX], installed[PATH_MAX];
    if (!dladdr((const void *)&DNCLoadAllows, &info) || !info.dli_fname ||
        strcmp(DNTLastComponent(info.dli_fname), DNCOwnImageName) != 0 || !realpath(info.dli_fname, own) ||
        !realpath(kDNCInstalledPath, installed) || strcmp(own, installed) != 0) {
        DNTLogError("load: refusing, this image is not the installed %{public}s", DNCOwnImageName);
        return NO;
    }
    DNTLog("load: ok (no DynamicPen* image loaded)");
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

// Step 6: framework ownership, whole-function fingerprints and both tail-call targets.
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
    DNTLog("resolve: ok (SBUIIsSystemApertureEnabled 46 words, SBSIsSystemApertureAvailable, SBSEnableJindo)");
    return YES;
}

#pragma mark - Replacement

// The loaded MH_EXECUTE image (ClockAngel itself), for "ClockAngel+0x…" in the caller lines; 0 if
// none, and then its callers are logged as "a non-system image".
static uintptr_t DNCMainImageBase(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const struct mach_header *header = _dyld_get_image_header(i);
        if (header && header->filetype == MH_EXECUTE) return (uintptr_t)header;
    }
    return 0;
}

// The call instruction (return address - 4) as "ClockAngel+0x…", "<Apple image>+0x…" or neither.
static void DNCDescribeCall(uintptr_t returnAddress, char *buffer, size_t size) {
    uintptr_t call = returnAddress - 4;
    Dl_info info;
    if (!returnAddress || !dladdr((const void *)call, &info) || !info.dli_fbase || !info.dli_fname) {
        snprintf(buffer, size, "an unknown address");
        return;
    }
    uintptr_t base = (uintptr_t)info.dli_fbase;
    const char *name = base == sMainBase ? "ClockAngel"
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
    DNTLog("enabled: SBUIIsSystemApertureEnabled original %{public}s, answer %{public}s, for call at %{public}s (%{public}s thread)",
           original ? "YES" : "NO", answer ? "YES" : "NO", call, pthread_main_np() ? "main" : "background");
}

// Never calls the original: outside SpringBoard it returns exactly SBSIsSystemApertureAvailable()
// (kDNCEnabledWords, +0xa0), which is called here instead, so no trampoline is needed.
static BOOL DNCEnabledReplacement(void) {
    uintptr_t ra = (uintptr_t)ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address);
    BOOL original = sAvailable();
    int ready = atomic_load_explicit(&sReady, memory_order_acquire);
    int peninsula = atomic_load(&sPeninsulaSeen);
    int jindo = ready && !peninsula && !original ? sEnableJindo() : 0;
    BOOL answer = DNCEnabledAnswer(ready, peninsula, original, jindo) ? YES : NO;
    if (ready) DNCLogCall(ra, original, answer);
    return answer;
}

#pragma mark - Add-image callback

static void DNCImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname || !DNTIsPeninsulaName(DNTLastComponent(info.dli_fname))) return;
    if (!atomic_exchange(&sPeninsulaSeen, true)) {
        DNTLogError("load: a DynamicPen* image loaded; SBUIIsSystemApertureEnabled answers natively from now on");
    }
}

#pragma mark - %ctor

static void DNCStart(void) {
    const char *reason = "";
    if (!DNCIsClockAngel(&reason) || !DNTIsExactDevice(&reason)) {  // 1, 2
        DNTLog("start: inert, %{public}s", reason);
        return;
    }
    int legacyKillErrno, killErrno, armErrno;
    DNTArming arming = DNTReadArmingErrors(&legacyKillErrno, &killErrno, &armErrno);  // 3: shared with SpringBoard
    if (arming != DNTArmingArmed) {
        // ENOENT is the normal "absent"; anything else (EPERM: a sandbox denial) is logged, because it
        // means this process cannot see the files at all, and then it stays inert.
        DNTLog("start: inert, %{public}s (legacy kill switch errno %{public}d, kill switch errno %{public}d, "
               "arm file errno %{public}d)",
               DNTArmingName(arming), legacyKillErrno, killErrno, armErrno);
        return;
    }
    DNTGuardState history, rateHistory;
    if (!DNTCrashGuardCheck(kDNCGuardPath, &history)) return;  // 4: both tiers, read only
    if (!DNTCrashGuardCheckWithin(kDNCRatePath, DNCRateWindowSeconds, &rateHistory)) {
        DNTLogError("guard: (the refusal above is the launch-rate file clockangel.rate)");
        return;
    }
    if (!DNCLoadAllows()) return;                              // 5
    DNCTargets targets;
    if (!DNCResolve(&targets)) return;                         // 6
    if (!DNTCrashGuardRecordAttempt(kDNCGuardPath, &history)) return;  // 7: counted from here on
    if (!DNTCrashGuardRecordAttemptWithin(kDNCRatePath, DNCRateWindowSeconds, &rateHistory)) {
        DNTLogError("guard: (the refusal above is the launch-rate file clockangel.rate)");
        return;
    }
    sEnableJindo = (DNCBoolFunction)targets.enableJindoSymbol;
    if (!sEnableJindo()) {  // 8: natively true; without it there is nothing to enable
        DNTLogError("start: refusing, SBSEnableJindo() is false");
        return;
    }
    sAvailable = (DNCBoolFunction)targets.availableSymbol;
    sMainBase = DNCMainImageBase();
    _dyld_register_func_for_add_image(DNCImageAdded);  // 9: also runs for every image already loaded
    if (atomic_load(&sPeninsulaSeen)) {
        DNTLogError("hooks: not installed, a DynamicPen* image loaded during startup");
        return;
    }
    // 10: the replacement never calls the original, so no trampoline is requested (NULL).
    MSHookFunction(targets.enabledSymbol, (void *)DNCEnabledReplacement, NULL);
    uint32_t entry[4];
    if (!DNTRead(targets.enabledAddress, entry, sizeof(entry)) || DNTWordsEqual(entry, kDNCEnabledWords, 4)) {
        DNTLogError("hooks: SBUIIsSystemApertureEnabled entry unchanged after MSHookFunction; staying stock");
        return;
    }
    atomic_store_explicit(&sReady, true, memory_order_release);
    DNTLog("hooks: installed; ready (SBUIIsSystemApertureEnabled answers SBSEnableJindo() in ClockAngel)");
    // The main queue, so a hung main thread never confirms. Only the unconfirmed-launch record is
    // cleared; the launch-rate record ages out of its window.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)DNCStableSeconds * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
                       DNTCrashGuardConfirm(kDNCGuardPath);
                   });
}

__attribute__((constructor)) static void DNCConstructor(void) {
    @autoreleasepool {
        DNCStart();
    }
}
