// DNTIslandRules.h: the compact island's span and where the status bar's items go around it
// (0.2.11, RESEARCH.md §8.31–§8.32). Pure C, no I/O: scripts/test-tweak-rules.sh checks it on the Mac.
#pragma once

#include <math.h>

// Islands taller than the notch status bar (47 pt, the Split provider's height) cover it whole: they
// are left out of the span, like an island below it.
static const double DNTIslandBand = 47.0;

// Gap between the island and the nearest item (Apple keeps 6.667 pt between the cutout and the right
// region).
static const double DNTItemGap = 6.0;

// An item that may fade does so when, after the move, it is under the island or closer than this to it.
static const double DNTItemFadeGap = 3.0;

// Items stay this far inside the screen's side edges. The iPhone 14 display corner (radius 47.33 pt)
// leaves the top of an item at y 18 about 10.4 pt from the edge.
static const double DNTScreenInset = 12.0;

typedef struct {
    double minX, maxX, maxY;  // screen points
} DNTIslandSpan;

// What an island layout means for the status bar (0.2.11, test 19). Compact and minimal activities are
// exactly the notch's height (0.2.6 geometry). The idle island's tap pop (98.33–292, bottom 37.33) and
// the bounce after a collapse (111.67–278.33, bottom 34.33) are brief cosmetic animations.
typedef enum {
    DNTIslandNone,       // no island in the status bar's row (expanded, hidden): items native
    DNTIslandIdle,       // the notch-sized island, or a bounce within it: items native
    DNTIslandActive,     // a compact or minimal activity: items make room
    DNTIslandTransient,  // a pop or other cosmetic animation: the status bar keeps its last state
} DNTIslandState;

static const double DNTIdleSlack = 3.0;     // a bounce reaches 2.67 pt past the notch
static const double DNTHeightSlack = 0.5;   // compact height tolerance

static inline DNTIslandState DNTClassifySpan(const DNTIslandSpan *span, double notchLeft, double notchRight,
                                             double notchHeight) {
    if (!span) return DNTIslandNone;
    if (span->minX >= notchLeft - DNTIdleSlack && span->maxX <= notchRight + DNTIdleSlack &&
        span->maxY <= notchHeight + DNTIdleSlack) {
        return DNTIslandIdle;
    }
    if (fabs(span->maxY - notchHeight) < DNTHeightSlack) return DNTIslandActive;
    return DNTIslandTransient;
}

// How an item may fade. Connectivity and Focus icons fade once the screen edge stops their side short
// of the island. The time and the battery fade only while the island itself still covers them after the
// move (0.3.6: the 310 pt charging and Focus alerts, RESEARCH.md §8.42). The privacy indicator and pills
// never fade.
enum { DNTFadeNever = 0, DNTFadeWhenTight = 1, DNTFadeWhenCovered = 2 };

typedef struct {
    double minX, maxX;  // Apple's frame (without our translation), screen points
    int mayFade;        // in: DNTFadeNever, DNTFadeWhenTight or DNTFadeWhenCovered
    int faded;          // out
} DNTItem;

// Pixel rounding (3× screen).
static inline double DNTPixelFloor(double v) { return floor(v * 3.0 + 1e-6) / 3.0; }
static inline double DNTPixelCeil(double v) { return ceil(v * 3.0 - 1e-6) / 3.0; }

// The smallest whole-pixel move (side −1: left, ≤ 0; +1: right, ≥ 0) that keeps DNTItemGap between the
// items [minX, maxX] and the island, but never past DNTScreenInset and never toward the island.
static inline double DNTGroupShift(int side, double minX, double maxX, double screenWidth,
                                   const DNTIslandSpan *span) {
    if (!span) return 0;
    if (side < 0) {
        double want = span->minX - DNTItemGap - maxX;
        if (want >= 0) return 0;
        double limit = fmin(DNTScreenInset - minX, 0);
        return fmin(fmax(DNTPixelFloor(want), DNTPixelCeil(limit)), 0);
    }
    double want = span->maxX + DNTItemGap - minX;
    if (want <= 0) return 0;
    double limit = fmax(screenWidth - DNTScreenInset - maxX, 0);
    return fmax(fmin(DNTPixelCeil(want), DNTPixelFloor(limit)), 0);
}

static inline int DNTItemCovered(const DNTItem *item, double dx, const DNTIslandSpan *span) {
    return item->minX + dx < span->maxX + DNTItemFadeGap && item->maxX + dx > span->minX - DNTItemFadeGap;
}

// One side's items move together by the returned amount. Where the screen edge stops them short of the
// island, the DNTFadeWhenTight items that would still touch it fade, and the rest move only as far as they
// themselves need. A DNTFadeWhenCovered item the island still touches after that move fades too. No span:
// no move, nothing faded.
static inline double DNTPlaceItems(int side, DNTItem *items, int n, double screenWidth, const DNTIslandSpan *span) {
    for (int i = 0; i < n; i++) items[i].faded = 0;
    if (!span || n <= 0) return 0;
    double dx = 0;
    for (int round = 0; round <= n; round++) {
        double lo = INFINITY, hi = -INFINITY;
        for (int i = 0; i < n; i++) {
            if (items[i].faded) continue;
            lo = fmin(lo, items[i].minX);
            hi = fmax(hi, items[i].maxX);
        }
        if (hi < lo) return 0;  // every item faded
        dx = DNTGroupShift(side, lo, hi, screenWidth, span);
        int more = 0;
        for (int i = 0; i < n; i++) {
            if (!items[i].faded && items[i].mayFade == DNTFadeWhenTight && DNTItemCovered(&items[i], dx, span)) {
                items[i].faded = 1;
                more = 1;
            }
        }
        if (!more) break;
    }
    for (int i = 0; i < n; i++) {
        if (items[i].mayFade == DNTFadeWhenCovered && DNTItemCovered(&items[i], dx, span)) items[i].faded = 1;
    }
    return dx;
}
