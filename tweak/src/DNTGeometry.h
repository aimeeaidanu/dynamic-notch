// DNTGeometry: the geometry layer (RESEARCH.md §8.5, §8.43). SBUISystemApertureLayoutMetrics getters return
// the measured notch (sensor size, top inset 0) and, if verified, compact limits widened by the notch's extra
// width, only after the latch decided "yes"; otherwise the original value.
#pragma once

#import <Foundation/Foundation.h>
#import "DNTResolve.h"

/// Hooks the getters (the compact limits only if resolved). YES if MSHookMessageEx reported the verified
/// implementation for each.
BOOL DNTInstallGeometryHooks(const DNTTargets *_Nonnull targets);

/// The notch check of the latch decision: UIScreen.mainScreen._exclusionArea is a
/// UISDisplaySingleRectShape whose rect is the measured notch. Main thread only. Never throws.
BOOL DNTNotchMatches(const char *_Nonnull *_Nonnull reason);
