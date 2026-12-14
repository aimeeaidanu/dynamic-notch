// DNTShape: the notch shape (M2). While the island touches the top screen edge, its background
// layers keep Apple's continuous corner radius on the bottom corners only, so the island reads as an
// extension of the notch instead of a floating pill. Element content is never touched.
#pragma once

#import <Foundation/Foundation.h>

/// Hooks -[SBSystemApertureContainerView layoutSubviews] if it exists in SpringBoard with the expected
/// encoding. Cosmetic: on any mismatch it logs once and installs nothing. Call after the latch hooks.
void DNTInstallShapeHook(uintptr_t springBoardBase);
