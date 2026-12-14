// DNTEnable: the enable layer (RESEARCH.md §8.4). One call-site-scoped replacement of
// SBFEffectiveArtworkSubtype, the four-state latch, the pill token and the add-image callback.
#pragma once

#import <Foundation/Foundation.h>
#import "DNTResolve.h"

/// YES once the latch decided "yes" (sequentially consistent load). The geometry hooks use it.
BOOL DNTLatchIsYes(void);

/// Step 8: refuses DynamicPen* images loaded from now on (latch → "no").
void DNTRegisterImageCallback(void);

/// Step 9: installs the pill hook, then the geometry hooks (DNTGeometry), then the hook on S, and
/// sets `ready` only if every hook reported the verified original and S's entry words changed.
/// Nothing that can be undone is attempted on failure: hooks stay installed but inert.
void DNTInstallHooks(const DNTTargets *_Nonnull targets);
