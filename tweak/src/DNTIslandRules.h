// DNTIslandRules.h: the compact island's span and where the status bar's regions go around it
// (0.2.9, RESEARCH.md §8.30). Pure C, no I/O: scripts/test-tweak-rules.sh checks it on the Mac.
#pragma once

#include <math.h>

// Islands taller than the notch status bar (47 pt, the Split provider's height) cover it whole: they
// are left out of the span, like an island below it.
static const double DNTIslandBand = 47.0;

// Minimum gap between the island and a region, when Apple's own gap beside the notch is smaller.
static const double DNTIslandGap = 4.0;

typedef struct {
    double minX, maxX, maxY;  // screen points
} DNTIslandSpan;

// The inner edge of a status-bar region beside the notch (side −1: the left region, whose inner edge is
// its right edge; +1: the right region). native: Apple's inner edge; notchLeft/notchRight: the physical
// notch; outer: the region's outer edge, which the inner edge never crosses. An edge moves only where the
// island reaches past the notch, and then keeps Apple's gap to the notch (at least DNTIslandGap) from
// the island instead. It never moves inward. No span: native.
static inline double DNTRegionInnerEdge(int side, double native, double outer, double notchLeft, double notchRight,
                                        const DNTIslandSpan *span) {
    if (!span) return native;
    double target = native;
    if (side < 0) {
        if (span->minX < notchLeft - 0.01) {
            double gap = fmax(notchLeft - native, DNTIslandGap);
            target = fmin(native, span->minX - gap);
            target = fmax(target, outer);
        }
    } else {
        if (span->maxX > notchRight + 0.01) {
            double gap = fmax(native - notchRight, DNTIslandGap);
            target = fmax(native, span->maxX + gap);
            target = fmin(target, outer);
        }
    }
    return target;
}
