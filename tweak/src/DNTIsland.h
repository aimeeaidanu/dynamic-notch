// DNTIsland: the compact island's horizontal span, for SpringBoard's status bars (0.2.7–0.2.11,
// RESEARCH.md §8.28–§8.32).
#pragma once

#import <UIKit/UIKit.h>

/// After an island container's layout: recomputes the span of every visible island in the status-bar
/// band and passes it to the status bars (DNTStatusBar) if it changed. Main thread.
void DNTIslandNoteLayout(UIView *_Nonnull container);
