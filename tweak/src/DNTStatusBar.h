// DNTStatusBar: SpringBoard's notch status bars move their items aside for the compact island (0.2.11,
// RESEARCH.md §8.31–§8.32). SpringBoard draws the status bar over apps as well (test 17: no app ever built a
// notch provider), so this runs in SpringBoard only.
#pragma once

#import <QuartzCore/QuartzCore.h>
#import "DNTIslandRules.h"

/// Hooks Split's own setCutoutLayoutGuide: and statusBarRegionsUpdated, and _UIStatusBarDisplayItem's own
/// _updateComputedTransform and _updateComputedAlpha (UIKitCore, encodings checked), to collect the
/// notch status bars and compose the items' shifts with Apple's values. Cosmetic: on mismatch it logs
/// and installs nothing.
void DNTInstallStatusBarHook(void);

/// The island's span (NULL: none, items native) after an island layout. `timing`: the island's own
/// running animation, if any; the items' moves follow it. Main thread.
void DNTStatusBarSetSpan(const DNTIslandSpan *_Nullable span, CAAnimation *_Nullable timing);
