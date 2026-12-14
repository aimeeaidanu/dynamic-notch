// DNCControls (ClockAngel only, 0.2.3): the expanded timer's two round buttons need 122.27 pt beside the
// notch's obstructed-area guide, which leaves 103 pt (RESEARCH.md §8.17, §8.24). UIKit then breaks
// width == height and the guide constraint, so the buttons cross into the physical notch. This frees
// their height: Apple's 17 pt top and bottom pins become a preferred height, and the buttons stay
// centred and square, so Auto Layout shrinks them until they fit left of the notch. Their round
// backgrounds are clamped to half the new side, so they stay circles (0.2.4, RESEARCH.md §8.25).
#pragma once

/// Hooks -[SBUISystemApertureButton layoutSubviews]. Cosmetic: on mismatch it logs and installs nothing.
void DNCInstallControlsHook(void);
