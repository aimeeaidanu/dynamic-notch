// DNTRules.h: the tweak's pure decision rules. No Objective-C, no memory reads, no I/O and no
// logging, so scripts/test-tweak-rules.sh compiles and checks these exact functions on the Mac.
// Everything that touches SpringBoard (reads, hooks, files) lives in the .m files and calls these.
#pragma once

#include <errno.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <strings.h>

#include "DNPDecodeRules.h"  // probe/src: the stub shapes the probe used for the run-2 evidence

#pragma mark - Arming (disabled by default)

typedef enum {
    DNTArmingArmed = 0,
    DNTArmingNotArmed,  // no arm file (the installed default)
    DNTArmingKilled,    // kill switch present, or its state unknown
} DNTArming;

// From two lstat() results. The kill switch wins and fails closed: anything but ENOENT counts as
// present. The arm file must exist and be a regular file.
static inline DNTArming DNTArmingDecide(int killResult, int killErrno, int armResult, int armIsRegular) {
    if (killResult == 0 || killErrno != ENOENT) return DNTArmingKilled;
    if (armResult != 0 || !armIsRegular) return DNTArmingNotArmed;
    return DNTArmingArmed;
}

// 0.1.4 (RESEARCH.md §8.15): the arm file and kill switch live under the jailbreak root, which every
// Dopamine process (sandboxed ClockAngel too) may read. The pre-0.1.4 kill switch path still counts,
// with the same fail-closed rule, so either kill switch disables both components.
static inline DNTArming DNTArmingDecideShared(int legacyKillResult, int legacyKillErrno, int killResult,
                                              int killErrno, int armResult, int armIsRegular) {
    if (legacyKillResult == 0 || legacyKillErrno != ENOENT) return DNTArmingKilled;
    return DNTArmingDecide(killResult, killErrno, armResult, armIsRegular);
}

#pragma mark - Gate values

enum {
    DNTSubtypeNative = 2532,  // SBFEffectiveArtworkSubtype() on iPhone14,7 (RESEARCH.md §7.3)
    DNTSubtypeIsland = 2556,  // the island answer at allowlisted sites (§8.4)
};

#pragma mark - Crash guard (RESEARCH.md §8.2 steps 3 and 6)

// Guard file: "tripped\n", or one or two lines of decimal time(NULL) values, each ending in "\n",
// in the order they were written. Anything else (including an empty file) is malformed.
enum { DNTGuardMaxBytes = 64, DNTGuardWindowSeconds = 600, DNTGuardStableSeconds = 30 };

typedef enum {
    DNTGuardNone = 0,  // no file: no history
    DNTGuardTimes,     // count = 1 or 2
    DNTGuardTripped,
    DNTGuardMalformed,
} DNTGuardKind;

typedef struct {
    DNTGuardKind kind;
    int count;
    int64_t times[2];  // write order: times[count - 1] is the last one written
} DNTGuardState;

static inline DNTGuardState DNTGuardParse(const char *buffer, size_t length) {
    DNTGuardState state = { DNTGuardMalformed, 0, { 0, 0 } };
    static const char tripped[] = "tripped\n";
    if (length == sizeof(tripped) - 1 && memcmp(buffer, tripped, length) == 0) {
        state.kind = DNTGuardTripped;
        return state;
    }
    size_t i = 0;
    while (i < length) {
        if (state.count == 2) return (DNTGuardState){ DNTGuardMalformed, 0, { 0, 0 } };
        int64_t value = 0;
        size_t digits = 0;
        while (i < length && buffer[i] >= '0' && buffer[i] <= '9') {
            int digit = buffer[i] - '0';
            if (value > (INT64_MAX - digit) / 10) return (DNTGuardState){ DNTGuardMalformed, 0, { 0, 0 } };
            value = value * 10 + digit;
            digits++;
            i++;
        }
        if (digits == 0 || i >= length || buffer[i] != '\n') {
            return (DNTGuardState){ DNTGuardMalformed, 0, { 0, 0 } };
        }
        i++;
        state.times[state.count++] = value;
    }
    if (state.count == 0) return (DNTGuardState){ DNTGuardMalformed, 0, { 0, 0 } };
    state.kind = DNTGuardTimes;
    return state;
}

// Recent: the signed difference now - t is at most the window. A time in the future (clock set back)
// is therefore recent too, and so is an overflowing difference: both trip early, the safe direction.
static inline int DNTGuardIsRecentWithin(int64_t t, int64_t now, int64_t window) {
    int64_t difference;
    if (__builtin_sub_overflow(now, t, &difference)) return 1;
    return difference <= window;
}

static inline int DNTGuardIsRecent(int64_t t, int64_t now) {
    return DNTGuardIsRecentWithin(t, now, DNTGuardWindowSeconds);
}

typedef enum {
    DNTGuardRefuse = 0,  // tripped or malformed: stop without writing
    DNTGuardRecord,      // write `next` and continue
    DNTGuardTrip,        // write "tripped\n" and stop
} DNTGuardAction;

// Only DNTGuardNone and DNTGuardTimes can proceed (step 3 already refused the rest). The third
// launch within `window` seconds trips. SpringBoard uses DNTGuardDecide (10 minutes).
static inline DNTGuardAction DNTGuardDecideWithin(const DNTGuardState *state, int64_t now, int64_t window,
                                                  DNTGuardState *next) {
    *next = (DNTGuardState){ DNTGuardTimes, 0, { 0, 0 } };
    if (state->kind == DNTGuardNone) {
        next->times[next->count++] = now;
        return DNTGuardRecord;
    }
    if (state->kind != DNTGuardTimes || state->count < 1 || state->count > 2) return DNTGuardRefuse;
    if (state->count == 2 && DNTGuardIsRecentWithin(state->times[0], now, window) &&
        DNTGuardIsRecentWithin(state->times[1], now, window)) {
        next->kind = DNTGuardTripped;
        return DNTGuardTrip;
    }
    next->times[next->count++] = state->times[state->count - 1];  // the later-written time
    next->times[next->count++] = now;
    return DNTGuardRecord;
}

static inline DNTGuardAction DNTGuardDecide(const DNTGuardState *state, int64_t now, DNTGuardState *next) {
    return DNTGuardDecideWithin(state, now, DNTGuardWindowSeconds, next);
}

// Writes the file contents for `state` (Times or Tripped) into buffer. Returns the length, or 0.
static inline size_t DNTGuardSerialize(const DNTGuardState *state, char *buffer, size_t capacity) {
    if (state->kind == DNTGuardTripped) {
        static const char tripped[] = "tripped\n";
        if (capacity < sizeof(tripped) - 1) return 0;
        memcpy(buffer, tripped, sizeof(tripped) - 1);
        return sizeof(tripped) - 1;
    }
    if (state->kind != DNTGuardTimes || state->count < 1 || state->count > 2) return 0;
    size_t used = 0;
    for (int n = 0; n < state->count; n++) {
        int64_t value = state->times[n];
        if (value < 0) return 0;  // time(NULL) is never negative on the device; refuse to write one
        char digits[20];
        size_t count = 0;
        do {
            digits[count++] = (char)('0' + value % 10);
            value /= 10;
        } while (value);
        if (used + count + 1 > capacity) return 0;
        while (count) buffer[used++] = digits[--count];
        buffer[used++] = '\n';
    }
    return used;
}

#pragma mark - Latch (RESEARCH.md §8.4)

typedef enum {
    DNTLatchUndecided = 0,
    DNTLatchDeciding,
    DNTLatchYes,
    DNTLatchNo,
} DNTLatchState;

// Starts the decision. Returns 1 if this caller now owns "deciding"; otherwise *current holds the
// state that stands (deciding, yes or no).
static inline int DNTLatchBegin(_Atomic int *latch, int *current) {
    int expected = DNTLatchUndecided;
    if (atomic_compare_exchange_strong(latch, &expected, DNTLatchDeciding)) {
        *current = DNTLatchDeciding;
        return 1;
    }
    *current = expected;
    return 0;
}

// Ends the decision. Returns the final state: the requested one, or "no" if the add-image callback
// stored it during the decision (its swap won).
static inline int DNTLatchFinish(_Atomic int *latch, int passed) {
    int expected = DNTLatchDeciding;
    int desired = passed ? DNTLatchYes : DNTLatchNo;
    if (atomic_compare_exchange_strong(latch, &expected, desired)) return desired;
    return expected;
}

// Ends a tentative decision (site da298, RESEARCH.md §8.10): "yes" if every check passed, otherwise
// back to undecided, so that site 749360 decides exactly as before. Returns the state afterwards:
// yes, undecided, or "no" if the add-image callback stored it during the decision (its swap won).
static inline int DNTLatchFinishTentative(_Atomic int *latch, int passed) {
    int expected = DNTLatchDeciding;
    int desired = passed ? DNTLatchYes : DNTLatchUndecided;
    if (atomic_compare_exchange_strong(latch, &expected, desired)) return desired;
    return expected;
}

// Add-image callback: a DynamicPen* image moves undecided or deciding to "no". Returns the state
// afterwards, always yes or no ("yes" stays yes; the caller only logs then). A loop, because a
// tentative decision can move deciding back to undecided between two swaps; each failed swap means
// the state changed, and undecided/deciding change only through main-thread decisions.
static inline int DNTLatchRefuse(_Atomic int *latch) {
    int expected = atomic_load(latch);
    while (expected == DNTLatchUndecided || expected == DNTLatchDeciding) {
        if (atomic_compare_exchange_strong(latch, &expected, DNTLatchNo)) return DNTLatchNo;
    }
    return expected;
}

#pragma mark - Pill token (RESEARCH.md §8.4, revised in M1b)

// One global owner slot instead of thread-local storage: 0 = free, otherwise the arming thread's
// identity. Only the owner can consume or clear it, so another thread's S call never sees it.
static inline int DNTTokenArm(_Atomic uintptr_t *token, uintptr_t self) {
    uintptr_t expected = 0;
    return atomic_compare_exchange_strong(token, &expected, self);
}

// Consumes the token if the calling thread owns it. Returns 1 if it did.
static inline int DNTTokenConsume(_Atomic uintptr_t *token, uintptr_t self) {
    uintptr_t expected = self;
    return atomic_compare_exchange_strong(token, &expected, (uintptr_t)0);
}

#pragma mark - Call sites and answers

// DNTActivitySite is da298 in -[SpringBoard _enableActivities:], the one-shot creation of the activity
// observer (RESEARCH.md §8.10). DNTEnabledSite is SBUI 6f18c, the S call in SBUIIsSystemApertureEnabled.
enum { DNTStage1SiteCount = 10, DNTDecisionSite = 0, DNTActivitySite = 7, DNTEnabledSite = 9 };

// Index of the stage-1 site whose return address (site + 4) equals ra, or -1.
static inline int DNTSiteIndex(const uintptr_t returns[DNTStage1SiteCount], uintptr_t ra) {
    if (!ra) return -1;
    for (int i = 0; i < DNTStage1SiteCount; i++) {
        if (returns[i] == ra) return i;
    }
    return -1;
}

typedef enum {
    DNTAnswerNative = 0,  // return 2532
    DNTAnswerIsland,      // return 2556
    DNTAnswerDecide,      // decide the latch now (site 749360 on the main thread), then answer from it
    DNTAnswerTryDecide,   // site da298 before the decision, main thread: "yes" only if every check passes,
                          // otherwise leave it undecided for 749360; then answer from it
} DNTAnswer;

// The S replacement's decision for one call, after the token was consumed unconditionally.
static inline DNTAnswer DNTSubtypeAnswer(int ready, int site, int hadToken, int latch, int mainThread) {
    if (!ready) return DNTAnswerNative;
    if (site < 0 && !hadToken) return DNTAnswerNative;
    if (latch == DNTLatchYes) return DNTAnswerIsland;
    if (latch == DNTLatchUndecided && site == DNTDecisionSite && mainThread) return DNTAnswerDecide;
    if (latch == DNTLatchUndecided && site == DNTActivitySite && mainThread) return DNTAnswerTryDecide;
    return DNTAnswerNative;
}

#pragma mark - Caller trace (diagnostic only, RESEARCH.md §8.11)

// A set of trace keys in fixed slots (0 = empty). Slots are only ever filled, never cleared, so a
// key is always found before the first empty slot. Key: a return address (instructions are 4-byte
// aligned, so bits 0-1 are free) with the answer in bit 0 and the kind in bit 1.
enum { DNTTraceSlotCount = 64, DNTTraceIsland = 1, DNTTraceViaEnabled = 2 };

static inline uintptr_t DNTTraceKey(uintptr_t returnAddress, int island, int viaEnabled) {
    return (returnAddress & ~(uintptr_t)3) | (island ? DNTTraceIsland : 0) | (viaEnabled ? DNTTraceViaEnabled : 0);
}

// Frame-record walk for the trace (RESEARCH.md §8.11): a frame record (saved x29, saved x30) may be
// read at `record` only if it is 16-byte aligned and lies wholly inside the thread's stack
// [low, high), with no wrap-around. A caller's record must also lie strictly above `below`.
static inline int DNTFrameRecordInStack(uintptr_t record, uintptr_t low, uintptr_t high) {
    return (record & 0xf) == 0 && low < high && high - low >= 16 && record >= low && record <= high - 16;
}

static inline int DNTCallerRecordPlausible(uintptr_t record, uintptr_t below, uintptr_t low, uintptr_t high) {
    return record > below && DNTFrameRecordInStack(record, low, high);
}

typedef enum {
    DNTTraceSeen = 0,  // already recorded (or key 0): log nothing
    DNTTraceNew,       // recorded now, by this caller only: log it once
    DNTTraceFull,      // every slot holds another key
} DNTTraceResult;

static inline DNTTraceResult DNTTraceRecord(_Atomic uintptr_t *slots, int count, uintptr_t key) {
    if (!key) return DNTTraceSeen;
    for (int i = 0; i < count; i++) {
        uintptr_t current = atomic_load(&slots[i]);
        if (current == key) return DNTTraceSeen;
        if (current != 0) continue;
        if (atomic_compare_exchange_strong(&slots[i], &current, key)) return DNTTraceNew;
        if (current == key) return DNTTraceSeen;  // another thread recorded the same key here
    }
    return DNTTraceFull;
}

#pragma mark - Code fingerprints

static inline int DNTWordsEqual(const uint32_t *a, const uint32_t *b, size_t count) {
    return memcmp(a, b, count * sizeof(uint32_t)) == 0;
}

// Decodes a stub's first four words at pc (the probe's DNPDecodeStub shapes). Direct: value is the
// target. Slot: value is the address of the pointer to read. Hop: value is the B target, which the
// caller decodes once more. None: not a stub.
typedef struct {
    DNPStubKind kind;
    uintptr_t value;
} DNTStub;

static inline DNTStub DNTDecodeStub(const uint32_t words[4], uintptr_t pc) {
    DNTStub stub;
    stub.kind = DNPDecodeStub(words, pc, &stub.value);
    return stub;
}

#pragma mark - Notch geometry (RESEARCH.md §8.5)

static const double DNTNotchX = 343.0 / 3.0, DNTNotchY = 0.0;
static const double DNTNotchWidth = 484.0 / 3.0, DNTNotchHeight = 101.0 / 3.0;
// Widest compact island (0.2.2, RESEARCH.md §8.23): the widest normal compact seen in tests 9–10
// (Now Playing, 274 pt). Native maximum is 316.667, which leaves 36.7 pt per side over the status bar.
static const double DNTCompactMaxWidth = 274.0;
static const double DNTNotchTolerance = 0.01;

static inline int DNTNear(double a, double b) {
    double d = a - b;
    return d <= DNTNotchTolerance && d >= -DNTNotchTolerance;
}

static inline int DNTRectIsNotch(double x, double y, double width, double height) {
    return DNTNear(x, DNTNotchX) && DNTNear(y, DNTNotchY) && DNTNear(width, DNTNotchWidth) &&
           DNTNear(height, DNTNotchHeight);
}

#pragma mark - Load-order names (RESEARCH.md §8.2 step 4)

static const char DNTOwnImageName[] = "zDynamicNotch.dylib";

static inline const char *DNTLastComponent(const char *path) {
    const char *slash = path ? strrchr(path, '/') : NULL;
    return slash ? slash + 1 : (path ? path : "");
}

static inline int DNTIsPeninsulaName(const char *name) {
    return name && strncasecmp(name, "DynamicPen", 10) == 0;
}

static inline int DNTIsTweakInjectPath(const char *path) {
    return path && strstr(path, "/usr/lib/TweakInject/") != NULL;
}

// Apple's own images (the shared cache paths). Their names may appear in logs; any other image is
// logged without its name (DNTLog.h). TweakInject is excluded even under a /usr/lib/ path.
static inline int DNTIsSystemImagePath(const char *path) {
    if (!path || DNTIsTweakInjectPath(path)) return 0;
    return strncmp(path, "/System/Library/", 16) == 0 || strncmp(path, "/usr/lib/", 9) == 0;
}

static inline int DNTHasDylibSuffix(const char *name) {
    size_t length = strlen(name);
    return length > 6 && strcmp(name + length - 6, ".dylib") == 0;
}

typedef struct {
    int sawPeninsula;  // rule 1
    int before;        // TweakInject images sorting before ours (rule 3 needs at least one)
    int after;         // TweakInject images sorting after ours (rule 4 needs none)
} DNTLoadedScan;

// Folds one loaded image path into the scan. Our own image (equal name) is neither before nor after.
static inline void DNTScanLoadedImage(DNTLoadedScan *scan, const char *path) {
    const char *name = DNTLastComponent(path);
    if (DNTIsPeninsulaName(name)) scan->sawPeninsula = 1;
    if (!DNTIsTweakInjectPath(path)) return;
    int order = strcmp(name, DNTOwnImageName);
    if (order < 0) scan->before++;
    else if (order > 0) scan->after++;
}

// Rule 5: a .dylib in TweakInject that sorts after ours.
static inline int DNTDirectoryEntrySortsAfter(const char *name) {
    return DNTHasDylibSuffix(name) && strcmp(name, DNTOwnImageName) > 0;
}

typedef enum {
    DNTDirectoryScanComplete = 0,   // end of directory reached: counts are valid
    DNTDirectoryScanTooManyEntries, // bound hit: refuse
    DNTDirectoryScanReadError,      // a read failed: refuse (never treated as the end)
} DNTDirectoryScanStatus;

typedef struct {
    DNTDirectoryScanStatus status;
    int error;           // the failing read's errno, for DNTDirectoryScanReadError
    int after;           // .dylib entries sorting after ours
    int peninsulaFiles;  // DynamicPen* entries
} DNTDirectoryScan;

// Reads one entry: returns its name, or NULL with *error = 0 at the end of the directory and
// *error = errno on failure. readdir() returns NULL for both, so the caller's reader clears errno
// before each readdir() and reports it after a NULL. The name only has to stay valid until the
// next call.
typedef const char *(*DNTDirectoryReader)(void *context, int *error);

// Rule 5 scan. Fails closed: a read error or more than maxEntries entries refuses, whatever was
// counted before it.
static inline DNTDirectoryScan DNTScanDirectory(DNTDirectoryReader next, void *context, int maxEntries) {
    DNTDirectoryScan scan = { DNTDirectoryScanComplete, 0, 0, 0 };
    int entries = 0;
    for (;;) {
        int error = 0;
        const char *name = next(context, &error);
        if (!name) {
            if (error != 0) {
                scan.status = DNTDirectoryScanReadError;
                scan.error = error;
            }
            return scan;
        }
        if (++entries > maxEntries) {
            scan.status = DNTDirectoryScanTooManyEntries;
            return scan;
        }
        if (DNTDirectoryEntrySortsAfter(name)) scan.after++;
        if (DNTIsPeninsulaName(name)) scan.peninsulaFiles++;
    }
}
