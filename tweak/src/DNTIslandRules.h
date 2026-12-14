// DNTIslandRules.h: the island span that SpringBoard publishes for the status bars (0.2.7, RESEARCH.md
// §8.28), and the cutout the notch status bar gets from it. Pure C, no I/O: scripts/test-tweak-rules.sh
// checks it on the Mac. Shared by zDynamicNotch.dylib (publisher) and zDynamicNotch-StatusBar.dylib.
#pragma once

#include <math.h>
#include <stdint.h>

// Darwin notify name; its 64-bit state carries the span. notifyd keeps the state until the next
// SpringBoard launch clears it, so a process that starts later reads the current value.
static const char DNTIslandNotifyName[] = "com.aimeeaidanu.dynamicnotch.island";

// Islands taller than the notch status bar (47 pt, the Split provider's height) cover it whole: they
// are left out of the span, like an island below it.
static const double DNTIslandBand = 47.0;

// Minimum gap between the island and the nearest status-bar item, when Apple's own margin beside the
// notch is smaller.
static const double DNTIslandGap = 4.0;

// State: bit 63 active (SpringBoard's hooks are ready), bit 62 a span is present, bits 32–47 min x,
// 16–31 max x, 0–15 max y, each in pixels (pt × 3). 0: inactive (stock, killed or not yet decided).
enum { DNTIslandScale = 3 };
static const uint64_t DNTIslandActiveBit = 1ULL << 63, DNTIslandSpanBit = 1ULL << 62;

typedef struct {
    double minX, maxX, maxY;  // screen points
} DNTIslandSpan;

static inline uint64_t DNTIslandPixels(double points) {
    double pixels = round(points * DNTIslandScale);
    if (!(pixels > 0)) return 0;  // also NaN
    return pixels > 0xffff ? 0xffff : (uint64_t)pixels;
}

static inline uint64_t DNTIslandEncode(int active, const DNTIslandSpan *span) {
    if (!active) return 0;
    if (!span) return DNTIslandActiveBit;
    return DNTIslandActiveBit | DNTIslandSpanBit | DNTIslandPixels(span->minX) << 32 |
           DNTIslandPixels(span->maxX) << 16 | DNTIslandPixels(span->maxY);
}

static inline int DNTIslandIsActive(uint64_t state) {
    return (state & DNTIslandActiveBit) != 0;
}

// 1 and *span when the state is active and carries a well-formed span, else 0.
static inline int DNTIslandDecode(uint64_t state, DNTIslandSpan *span) {
    if (!DNTIslandIsActive(state) || !(state & DNTIslandSpanBit)) return 0;
    if (state & 0x3fff000000000000ULL) return 0;  // unused bits must be clear
    double minX = (double)((state >> 32) & 0xffff) / DNTIslandScale;
    double maxX = (double)((state >> 16) & 0xffff) / DNTIslandScale;
    double maxY = (double)(state & 0xffff) / DNTIslandScale;
    if (!(maxX > minX)) return 0;
    span->minX = minX;
    span->maxX = maxX;
    span->maxY = maxY;
    return 1;
}

// The notch status bar's cutout guide, as its left and right edges in screen points.
typedef struct {
    double left, right;
} DNTEdges;

// The cutout that clears the island. native: Apple's cutout; notchWidth: the physical notch, so Apple's
// margin beside it is kept beside the island (at least DNTIslandGap). symmetric: only the width can
// change, so the cutout widens about its own centre. It never shrinks below native and stays on screen.
// 0.2.8: no room is reserved at the screen edges any more (0.2.7's 64 pt left the island over the
// battery, test 16); items that still do not fit sit under the island.
static inline DNTEdges DNTIslandCutout(DNTEdges native, double notchWidth, double screenWidth, int symmetric,
                                       const DNTIslandSpan *span) {
    if (!span) return native;
    double appleMargin = (native.right - native.left - notchWidth) / 2;
    double margin = appleMargin > DNTIslandGap ? appleMargin : DNTIslandGap;
    DNTEdges result = native;
    // An edge moves only where the island reaches past Apple's cutout (0.01 pt: pixel rounding).
    if (span->minX < native.left - 0.01) result.left = span->minX - margin;
    if (span->maxX > native.right + 0.01) result.right = span->maxX + margin;
    if (symmetric) {
        double mid = (native.left + native.right) / 2;
        double half = fmax(mid - result.left, result.right - mid);
        result.left = mid - half;
        result.right = mid + half;
    }
    if (result.left < 0) result.left = 0;
    if (result.right > screenWidth) result.right = screenWidth;
    if (result.left > native.left) result.left = native.left;
    if (result.right < native.right) result.right = native.right;
    return result;
}
