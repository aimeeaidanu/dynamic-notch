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

// Room kept free beside the screen edges, so the time and the battery stay readable however wide the
// compact island gets (the island then covers the rest, as before 0.2.7).
static const double DNTIslandMinSide = 64.0;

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

// The notch status bar's cutout guide, as a width and a centre offset.
typedef struct {
    double width, offset;
} DNTCutout;

// The cutout that clears the island. native: Apple's width, centre offset and centre x (in a status bar
// that spans the screen from x = 0); notchWidth: the physical notch, so Apple's margin beside it
// (native width − notch width) is kept beside the island. hasCenter: the centre offset may move;
// without it the cutout widens symmetrically. It never shrinks below native, and it stops
// DNTIslandMinSide short of either edge. No span: native.
static inline DNTCutout DNTIslandCutout(const DNTCutout *native, double nativeMid, double notchWidth,
                                        double screenWidth, int hasCenter, const DNTIslandSpan *span) {
    DNTCutout result = *native;
    if (!span) return result;
    double margin = native->width > notchWidth ? (native->width - notchWidth) / 2 : 0;
    double left = nativeMid - native->width / 2, right = nativeMid + native->width / 2;
    if (span->minX - margin < left) left = span->minX - margin;
    if (span->maxX + margin > right) right = span->maxX + margin;
    if (left < DNTIslandMinSide) left = DNTIslandMinSide;
    if (right > screenWidth - DNTIslandMinSide) right = screenWidth - DNTIslandMinSide;
    if (!hasCenter) {
        double half = fmax(nativeMid - left, right - nativeMid);
        double limit = fmin(nativeMid - DNTIslandMinSide, screenWidth - DNTIslandMinSide - nativeMid);
        if (half > limit) half = limit;
        left = nativeMid - half;
        right = nativeMid + half;
    }
    if (right - left <= native->width) return result;  // never narrower than Apple's cutout
    result.width = right - left;
    result.offset = native->offset + ((left + right) / 2 - nativeMid);
    return result;
}
