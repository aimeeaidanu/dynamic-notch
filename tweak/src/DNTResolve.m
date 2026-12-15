#import "DNTResolve.h"
#import "DNTFingerprints.h"
#import "DNTLog.h"
#import <dlfcn.h>
#import <stdlib.h>

#pragma mark - Helpers

uint32_t DNTSiteOffset(int index) {
    return (index >= 0 && index < DNTStage1SiteCount) ? kDNTSites[index].offset : 0;
}

const char *DNTSiteImage(int index) {
    if (index < 0 || index >= DNTStage1SiteCount) return "?";
    return kDNTSites[index].image == DNTImageSpringBoard ? "SB" : "SBUI";
}

// Base of the image that contains `address`, if its file name is `name`; else 0.
static uintptr_t DNTImageBase(uintptr_t address, const char *name) {
    Dl_info info;
    if (!address || !dladdr((const void *)address, &info) || !info.dli_fname || !info.dli_fbase) return 0;
    return strcmp(DNTLastComponent(info.dli_fname), name) == 0 ? (uintptr_t)info.dli_fbase : 0;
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
    // Optional: both or neither. A mismatch leaves the compact limits native and changes nothing else.
    IMP maximumIMP, sidesIMP;
    Method maximum = DNTVerifiedMethod(metrics, "maximumCompactSize", "{CGSize=dd}16@0:8", bases[DNTImageUIServices],
                                       kDNTMaximumCompactSizeWords, 18, &maximumIMP);
    Method sides = DNTVerifiedMethod(metrics, "maximumLeadingTrailingViewSize", "{CGSize=dd}16@0:8",
                                     bases[DNTImageUIServices], kDNTMaximumLeadingTrailingViewSizeWords, 20, &sidesIMP);
    if (!maximum || !sides) {
        DNTLogError("resolve: compact limits do not match; the compact maximum stays native");
        maximum = sides = NULL;
        maximumIMP = sidesIMP = NULL;
    }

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
    targets->maximumCompactSize = maximum;
    targets->maximumLeadingTrailingViewSize = sides;
    targets->maximumCompactSizeIMP = maximumIMP;
    targets->maximumLeadingTrailingViewSizeIMP = sidesIMP;
    DNTLog("resolve: ok (S, SBSEnableJindo, %{public}d stage-1 sites, %{public}d methods)", DNTStage1SiteCount,
           maximum ? 5 : 3);
    return YES;
}
