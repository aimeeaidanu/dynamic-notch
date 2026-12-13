#import "DNTResolve.h"
#import "DNTFingerprints.h"
#import "DNTLog.h"
#import <dlfcn.h>
#import <mach/mach.h>
#import <ptrauth.h>
#import <stdlib.h>

#pragma mark - Helpers

BOOL DNTRead(uintptr_t address, void *buffer, size_t length) {
    if (address == 0 || length == 0) return NO;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)address, length, (vm_address_t)buffer, &outSize);
    return kr == KERN_SUCCESS && outSize == length;
}

uintptr_t DNTStrip(const void *pointer) {
    return (uintptr_t)ptrauth_strip(pointer, ptrauth_key_asia);
}

uint32_t DNTSiteOffset(int index) {
    return (index >= 0 && index < DNTStage1SiteCount) ? kDNTSites[index].offset : 0;
}

const char *DNTSiteImage(int index) {
    if (index < 0 || index >= DNTStage1SiteCount) return "?";
    return kDNTSites[index].image == DNTImageSpringBoard ? "SB" : "SBUI";
}

static BOOL DNTCodeMatches(uintptr_t address, const uint32_t *expected, size_t count) {
    uint32_t words[17];
    if (count > sizeof(words) / sizeof(words[0]) || !DNTRead(address, words, count * sizeof(uint32_t))) return NO;
    return DNTWordsEqual(words, expected, count);
}

// Base of the image that contains `address`, if its file name is `name`; else 0.
static uintptr_t DNTImageBase(uintptr_t address, const char *name) {
    Dl_info info;
    if (!address || !dladdr((const void *)address, &info) || !info.dli_fname || !info.dli_fbase) return 0;
    return strcmp(DNTLastComponent(info.dli_fname), name) == 0 ? (uintptr_t)info.dli_fbase : 0;
}

static BOOL DNTDecodeAt(uintptr_t pc, DNTStub *stub) {
    uint32_t words[4];
    stub->kind = DNPStubNone;
    stub->value = 0;
    if (!DNTRead(pc, words, sizeof(words))) return NO;
    *stub = DNTDecodeStub(words, pc);
    return stub->kind != DNPStubNone;
}

// Where a stub branches: direct, through a pointer slot, or one B hop to either. 0 if not a stub.
static uintptr_t DNTResolveStub(uintptr_t stubAddress) {
    DNTStub stub;
    if (!DNTDecodeAt(stubAddress, &stub)) return 0;
    if (stub.kind == DNPStubHop && !DNTDecodeAt(stub.value, &stub)) return 0;
    if (stub.kind == DNPStubDirect) return stub.value;
    if (stub.kind == DNPStubSlot) {
        uint64_t pointer = 0;
        if (!DNTRead(stub.value, &pointer, sizeof(pointer))) return 0;
        return DNTStrip((const void *)(uintptr_t)pointer);
    }
    return 0;  // a second hop is not followed
}

// The method defined on `cls` itself (not inherited) for `name`, without triggering a resolver.
static Method DNTOwnMethod(Class cls, const char *name) {
    SEL selector = sel_registerName(name);
    unsigned count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method found = NULL;
    for (unsigned i = 0; methods && i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            found = methods[i];
            break;
        }
    }
    free(methods);
    return found;
}

// *outIMP receives the implementation that was fingerprinted (signed), read exactly once.
static Method DNTVerifiedMethod(Class cls, const char *name, const char *encoding, uintptr_t imageBase,
                                const uint32_t *words, size_t count, IMP *outIMP) {
    *outIMP = NULL;
    Method method = cls ? DNTOwnMethod(cls, name) : NULL;
    if (!method) return NULL;
    const char *types = method_getTypeEncoding(method);
    if (!types || strcmp(types, encoding) != 0) return NULL;
    IMP signedIMP = method_getImplementation(method);
    uintptr_t imp = DNTStrip((const void *)signedIMP);
    Dl_info info;
    if (!imp || !dladdr((const void *)imp, &info) || (uintptr_t)info.dli_fbase != imageBase) return NULL;
    if (!DNTCodeMatches(imp, words, count)) return NULL;
    *outIMP = signedIMP;
    return method;
}

#pragma mark - Resolution

static BOOL DNTFail(const char *what) {
    DNTLogError("resolve: refusing, %{public}s", what);
    return NO;
}

BOOL DNTResolveTargets(DNTTargets *targets) {
    memset(targets, 0, sizeof(*targets));

    void *subtype = dlsym(RTLD_DEFAULT, "SBFEffectiveArtworkSubtype");
    uintptr_t subtypeAddress = DNTStrip(subtype);
    if (!DNTImageBase(subtypeAddress, "SpringBoardFoundation")) return DNTFail("SBFEffectiveArtworkSubtype not in SpringBoardFoundation");
    if (!DNTCodeMatches(subtypeAddress, kDNTSubtypeWords, 17)) return DNTFail("SBFEffectiveArtworkSubtype fingerprint mismatch");

    void *enableJindo = dlsym(RTLD_DEFAULT, "SBSEnableJindo");
    uintptr_t enableJindoAddress = DNTStrip(enableJindo);
    if (!DNTImageBase(enableJindoAddress, "SpringBoardServices")) return DNTFail("SBSEnableJindo not in SpringBoardServices");
    if (!DNTCodeMatches(enableJindoAddress, kDNTEnableJindoWords, 5)) return DNTFail("SBSEnableJindo fingerprint mismatch");

    uintptr_t bases[2];
    bases[DNTImageSpringBoard] = DNTImageBase(DNTStrip(dlsym(RTLD_DEFAULT, "SBEnableJindo")), "SpringBoard");
    bases[DNTImageUIServices] = DNTImageBase(DNTStrip(dlsym(RTLD_DEFAULT, "SBUIIsSystemApertureEnabled")), "SpringBoardUIServices");
    if (!bases[DNTImageSpringBoard] || !bases[DNTImageUIServices]) return DNTFail("image base not found");

    for (int i = 0; i < DNTStage1SiteCount; i++) {
        const DNTSite *site = &kDNTSites[i];
        uintptr_t address = bases[site->image] + site->offset;
        if (!DNTCodeMatches(address - 0x10, site->words, 9) || !DNPIsDirectCall(site->words[4]) ||
            DNTResolveStub(DNPBranchImm26Target(site->words[4], address)) != subtypeAddress) {
            DNTLogError("resolve: refusing, site %{public}s+0x%{public}x fingerprint or call target mismatch",
                        DNTSiteImage(i), site->offset);
            return NO;
        }
        targets->siteReturns[i] = address + 4;
    }

    Class pill = objc_getClass("SBSystemApertureStatusBarPillElementProvider");
    IMP pillInitIMP, sensorIMP, insetsIMP;
    Method pillInit = DNTVerifiedMethod(pill, "init", "@16@0:8", bases[DNTImageSpringBoard], kDNTPillInitWords, 16,
                                        &pillInitIMP);
    if (!pillInit || DNTStrip((const void *)pillInitIMP) != bases[DNTImageSpringBoard] + kDNTPillInitOffset) {
        return DNTFail("-[SBSystemApertureStatusBarPillElementProvider init] mismatch");
    }

    Class metrics = objc_getClass("SBUISystemApertureLayoutMetrics");
    Method sensor = DNTVerifiedMethod(metrics, "sensorRegionSize", "{CGSize=dd}16@0:8", bases[DNTImageUIServices],
                                      kDNTSensorRegionSizeWords, 15, &sensorIMP);
    Method insets = DNTVerifiedMethod(metrics, "minimumScreenEdgeInsets", "{NSDirectionalEdgeInsets=dddd}16@0:8",
                                      bases[DNTImageUIServices], kDNTMinimumScreenEdgeInsetsWords, 9, &insetsIMP);
    if (!sensor || !insets) return DNTFail("SBUISystemApertureLayoutMetrics method mismatch");

    // Diagnostic only: a mismatch turns the caller trace off and changes nothing else.
    uintptr_t enabled = bases[DNTImageUIServices] + kDNTEnabledOffset;
    targets->enabledFrameVerified = DNTStrip(dlsym(RTLD_DEFAULT, "SBUIIsSystemApertureEnabled")) == enabled &&
                                    DNTCodeMatches(enabled, kDNTEnabledWords, 16);
    if (!targets->enabledFrameVerified) DNTLogError("resolve: SBUIIsSystemApertureEnabled frame mismatch; its callers are not traced");
    targets->springBoardBase = bases[DNTImageSpringBoard];
    targets->uiServicesBase = bases[DNTImageUIServices];
    targets->subtypeSymbol = subtype;
    targets->subtypeAddress = subtypeAddress;
    targets->enableJindoSymbol = enableJindo;
    targets->pillClass = pill;
    targets->pillInit = pillInit;
    targets->metricsClass = metrics;
    targets->sensorRegionSize = sensor;
    targets->minimumScreenEdgeInsets = insets;
    targets->pillInitIMP = pillInitIMP;
    targets->sensorRegionSizeIMP = sensorIMP;
    targets->minimumScreenEdgeInsetsIMP = insetsIMP;
    DNTLog("resolve: ok (S, SBSEnableJindo, %{public}d stage-1 sites, 3 methods)", DNTStage1SiteCount);
    return YES;
}
