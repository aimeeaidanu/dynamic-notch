// DNTStatusBar: SpringBoard's notch status bars move their items aside for the compact island (0.2.10–
// 0.2.12, RESEARCH.md §8.31–§8.33). SpringBoard draws the status bar over apps as well (test 17: no app
// ever built a notch provider), so this runs in SpringBoard only.
#pragma once

#import "DNTIslandRules.h"

/// Hooks Split's own setCutoutLayoutGuide: (to collect the notch status bars) and statusBarRegionsUpdated
/// (to place changed items), after checking both in UIKitCore. Cosmetic: on mismatch it logs and
/// installs nothing.
void DNTInstallStatusBarHook(void);

/// The Settings options changed (main thread): places every status bar again.
void DNTStatusBarPrefsChanged(void);

/// The island's span while an activity shows (NULL: idle or none, items native). Main thread.
void DNTStatusBarSetSpan(const DNTIslandSpan *_Nullable span);
