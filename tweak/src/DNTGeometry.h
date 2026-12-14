// DNTGeometry: the geometry layer (RESEARCH.md §8.5). Two SBUISystemApertureLayoutMetrics getters
// return the measured notch only after the latch decided "yes"; otherwise the original value.
#pragma once

#import <Foundation/Foundation.h>
#import "DNTResolve.h"

/// Hooks both getters. YES if MSHookMessageEx reported the verified implementation for both.
BOOL DNTInstallGeometryHooks(const DNTTargets *_Nonnull targets);

/// Optional, cosmetic: caps -[SBUISystemApertureLayoutMetrics maximumCompactSize] width at
/// DNTCompactMaxWidth once the latch says yes (status-bar overlap). Checks the method's encoding and
/// owning image; on mismatch logs once and installs nothing.
void DNTInstallCompactCapHook(const DNTTargets *_Nonnull targets);

/// The notch check of the latch decision: UIScreen.mainScreen._exclusionArea is a
/// UISDisplaySingleRectShape whose rect is the measured notch. Main thread only. Never throws.
BOOL DNTNotchMatches(const char *_Nonnull *_Nonnull reason);
