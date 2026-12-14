// DNTStatusBar: SpringBoard's notch status bars move their regions aside for the compact island (0.2.9,
// RESEARCH.md §8.30). SpringBoard draws the status bar over apps as well (test 17: no app ever built a
// notch provider), so this runs in SpringBoard only.
#pragma once

#import "DNTIslandRules.h"

/// Hooks -[_UIStatusBarVisualProvider_Split setCutoutLayoutGuide:] (own method, UIKitCore, v24@0:8@16)
/// to collect the notch status bars. Cosmetic: on mismatch it logs once and installs nothing.
void DNTInstallStatusBarHook(void);

/// The island's span (NULL: none, regions native). Animates every collected status bar. Main thread.
void DNTStatusBarSetSpan(const DNTIslandSpan *_Nullable span);
