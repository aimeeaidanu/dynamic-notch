// DNTResolve: resolves and fingerprints every hook target and call site (RESEARCH.md §8.3).
// Read-only: code is read with vm_read_overwrite, nothing is called.
#pragma once

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "DNTMemory.h"
#import "DNTRules.h"

typedef struct {
    void *_Nullable subtypeSymbol;      // SBFEffectiveArtworkSubtype as dlsym returned it (signed)
    uintptr_t subtypeAddress;           // the same, stripped (reads and comparisons only)
    void *_Nullable enableJindoSymbol;  // SBSEnableJindo, signed
    uintptr_t siteReturns[DNTStage1SiteCount];  // site + 4, in DNTSiteOffset order
    Class _Nullable pillClass;
    Method _Nullable pillInit;          // -[SBSystemApertureStatusBarPillElementProvider init]
    Class _Nullable metricsClass;
    Method _Nullable sensorRegionSize;  // -[SBUISystemApertureLayoutMetrics sensorRegionSize]
    Method _Nullable minimumScreenEdgeInsets;
    // Optional (0.3.7): the compact limits. NULL if either does not match; the charging room stays native.
    Method _Nullable maximumCompactSize;
    Method _Nullable maximumLeadingTrailingViewSize;
    // The implementations exactly as fingerprinted (signed, from method_getImplementation). Step 9
    // calls these and compares the hook's reported original against them, never a fresh read.
    IMP _Nullable pillInitIMP;
    IMP _Nullable sensorRegionSizeIMP;
    IMP _Nullable minimumScreenEdgeInsetsIMP;
    IMP _Nullable maximumCompactSizeIMP;
    IMP _Nullable maximumLeadingTrailingViewSizeIMP;
    // Diagnostic caller trace only (RESEARCH.md §8.11): image bases for log offsets, and whether
    // SBUIIsSystemApertureEnabled matched kDNTEnabledWords (else its callers are not traced).
    uintptr_t springBoardBase;
    uintptr_t uiServicesBase;
    BOOL enabledFrameVerified;
} DNTTargets;

/// Fills *targets. NO (logged once with the failing item) on any mismatch.
BOOL DNTResolveTargets(DNTTargets *_Nonnull targets);

/// Image-relative offset and image tag ("SB" or "SBUI") of stage-1 site `index`, for logs.
uint32_t DNTSiteOffset(int index);
const char *_Nonnull DNTSiteImage(int index);
