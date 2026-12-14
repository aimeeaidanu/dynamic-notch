// DNTIsland: publishes the compact island's horizontal span for the notch status bars (0.2.7,
// RESEARCH.md §8.28). SpringBoard side; zDynamicNotch-StatusBar.dylib reads it in every app.
#pragma once

#import <UIKit/UIKit.h>

/// Clears the published state (inactive). Called first in every SpringBoard launch on the target, so a
/// stock, killed or tripped launch never leaves the previous launch's state behind.
void DNTIslandClear(void);

/// Marks the state active (the shape hook is installed). Main thread.
void DNTIslandActivate(void);

/// After an island container's layout: recomputes the span of every visible island in the status-bar
/// band and publishes it if it changed. Main thread.
void DNTIslandNoteLayout(UIView *_Nonnull container);
