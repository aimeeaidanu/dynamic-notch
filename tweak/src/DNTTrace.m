#import "DNTTrace.h"
#import "DNTLog.h"
#import <dlfcn.h>
#import <stdatomic.h>

// Written once in DNTTraceConfigure, before the release store of `ready` in DNTInstallHooks.
static uintptr_t sSpringBoardBase, sUIServicesBase;
static BOOL sEnabledFrameVerified;

static _Atomic uintptr_t sSlots[DNTTraceSlotCount];
static atomic_bool sFullLogged;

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
}

void DNTTraceEnabledCall(uintptr_t callerReturnAddress, int island, const char *latch, int mainThread) {
    if (!DNTTraceFirst(DNTTraceKey(callerReturnAddress, island, 1))) return;
    char call[96];
    DNTDescribeCall(callerReturnAddress, call, sizeof(call));
    DNTLog("trace: SBUIIsSystemApertureEnabled %{public}s for call at %{public}s (latch %{public}s, %{public}s thread)",
           island ? "island (YES)" : "native (NO)", call, latch, mainThread ? "main" : "background");
}
