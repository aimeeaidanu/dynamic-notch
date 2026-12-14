// DNTShape: the notch silhouette (M2, RESEARCH.md §8.22–§8.26). While the island is attached to the top
// edge over the notch, its background reads as the notch's: concave ears, straight sides, rounded bottom.
// Element content is never touched.
#pragma once

#import <Foundation/Foundation.h>

/// Hooks -[SBSystemApertureContainerView layoutSubviews] if it exists in SpringBoard with the expected
/// encoding. Cosmetic: on any mismatch it logs once and installs nothing. Call after the latch hooks.
void DNTInstallShapeHook(uintptr_t springBoardBase);
