#!/bin/sh
# Host check of the tweak's pure decision rules (tweak/src/DNTRules.h) and its stage-1 fingerprint
# table (tweak/src/DNTFingerprints.h): arming, crash guard, latch, pill token, call-site answers,
# notch tolerance, load-order names, the TweakInject directory scan, the run-2 stub evidence the
# call-site table depends on, the diagnostic caller trace (set, image names, frame words), and the
# Live Activity client dylib's fingerprint, allowlist, answer and file-name rules, and the 0.2.7
# island span encoding and status-bar cutout rule.
# The exact headers the tweak compiles are built with the CLT clang and run on the Mac. Nothing is
# installed and no device is touched. Usage: scripts/test-tweak-rules.sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-tweak.XXXXXX")
trap 'rm -rf "$work"' EXIT

cat > "$work/harness.c" <<'HARNESS'
#include <stdio.h>
#include <math.h>
#include "DNTFingerprints.h"
#include "DNTRules.h"
#include "client/DNCRules.h"
#include "DNTIslandRules.h"
#include "DNTPrefsRules.h"

static int ok, bad;
#define CHECK(cond, ...) do { if (cond) ok++; else { bad++; printf("bad: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static DNTGuardState parse(const char *s) { return DNTGuardParse(s, strlen(s)); }

static void test_arming(void) {
    CHECK(DNTArmingDecide(-1, ENOENT, 0, 1) == DNTArmingArmed, "arm file only -> armed");
    CHECK(DNTArmingDecide(-1, ENOENT, -1, 0) == DNTArmingNotArmed, "no files -> not armed (default)");
    CHECK(DNTArmingDecide(-1, ENOENT, 0, 0) == DNTArmingNotArmed, "arm path not a regular file -> not armed");
    CHECK(DNTArmingDecide(0, 0, 0, 1) == DNTArmingKilled, "kill switch wins over arm file");
    CHECK(DNTArmingDecide(0, 0, -1, 0) == DNTArmingKilled, "kill switch alone -> killed");
    CHECK(DNTArmingDecide(-1, EACCES, 0, 1) == DNTArmingKilled, "kill switch state unknown (EACCES) -> killed");
    CHECK(DNTArmingDecide(-1, ENOTDIR, 0, 1) == DNTArmingKilled, "kill switch state unknown (ENOTDIR) -> killed");
    // 0.1.4: the pre-0.1.4 kill switch still wins, fail-closed (EPERM: ClockAngel's sandbox, file present).
    CHECK(DNTArmingDecideShared(-1, ENOENT, -1, ENOENT, 0, 1) == DNTArmingArmed, "shared arm file only -> armed");
    CHECK(DNTArmingDecideShared(-1, ENOENT, -1, ENOENT, -1, 0) == DNTArmingNotArmed, "no files -> not armed");
    CHECK(DNTArmingDecideShared(0, 0, -1, ENOENT, 0, 1) == DNTArmingKilled, "legacy kill switch -> killed");
    CHECK(DNTArmingDecideShared(-1, EPERM, -1, ENOENT, 0, 1) == DNTArmingKilled, "legacy kill switch unreadable -> killed");
    CHECK(DNTArmingDecideShared(-1, ENOENT, 0, 0, 0, 1) == DNTArmingKilled, "shared kill switch -> killed");
    CHECK(DNTArmingDecideShared(-1, ENOENT, -1, EPERM, 0, 1) == DNTArmingKilled, "shared kill switch unreadable -> killed");
    CHECK(DNTArmingDecideShared(-1, ENOENT, -1, ENOENT, 0, 0) == DNTArmingNotArmed, "arm path not a regular file -> not armed");
    CHECK(DNTArmingDecideShared(-1, ENOENT, -1, ENOENT, -1, 0) == DNTArmingNotArmed, "device test 4: arm file EPERM -> not armed");
    CHECK(DNTArmingDecideShared(-1, EACCES, -1, ENOENT, 0, 1) == DNTArmingKilled &&
          DNTArmingDecideShared(-1, ENOTDIR, -1, ENOENT, 0, 1) == DNTArmingKilled, "legacy EACCES/ENOTDIR with arm file -> killed");
}

static void test_guard_parse(void) {
    DNTGuardState s;
    s = parse("1700000000\n");
    CHECK(s.kind == DNTGuardTimes && s.count == 1 && s.times[0] == 1700000000, "one time");
    s = parse("1700000000\n1700000100\n");
    CHECK(s.kind == DNTGuardTimes && s.count == 2 && s.times[0] == 1700000000 && s.times[1] == 1700000100, "two times");
    s = parse("5\n3\n");
    CHECK(s.kind == DNTGuardTimes && s.times[0] == 5 && s.times[1] == 3, "write order kept (not sorted)");
    CHECK(parse("tripped\n").kind == DNTGuardTripped, "tripped");
    CHECK(parse("tripped").kind == DNTGuardMalformed, "tripped without newline is malformed");
    CHECK(parse("tripped\n\n").kind == DNTGuardMalformed, "tripped with extra bytes is malformed");
    CHECK(parse("").kind == DNTGuardMalformed, "empty file is malformed");
    CHECK(parse("\n").kind == DNTGuardMalformed, "bare newline is malformed");
    CHECK(parse("1\n2\n3\n").kind == DNTGuardMalformed, "three lines are malformed");
    CHECK(parse("1700000000").kind == DNTGuardMalformed, "missing trailing newline is malformed");
    CHECK(parse("17x0\n").kind == DNTGuardMalformed, "non-digit is malformed");
    CHECK(parse("-5\n").kind == DNTGuardMalformed, "sign is malformed");
    CHECK(parse(" 5\n").kind == DNTGuardMalformed, "leading space is malformed");
    CHECK(parse("5\r\n").kind == DNTGuardMalformed, "CRLF is malformed");
    CHECK(parse("9223372036854775807\n").kind == DNTGuardTimes, "INT64_MAX parses");
    CHECK(parse("9223372036854775808\n").kind == DNTGuardMalformed, "INT64_MAX + 1 overflows -> malformed");
    CHECK(parse("99999999999999999999999\n").kind == DNTGuardMalformed, "long overflow -> malformed");
    CHECK(DNTGuardParse("5\n\0", 3).kind == DNTGuardMalformed, "embedded NUL is malformed");
}

static void test_guard_recency(void) {
    CHECK(DNTGuardIsRecent(1000, 1600), "600 s is recent (boundary)");
    CHECK(!DNTGuardIsRecent(1000, 1601), "601 s is not recent");
    CHECK(DNTGuardIsRecent(2000, 1000), "future time (clock set back) counts as recent");
    CHECK(DNTGuardIsRecent(INT64_MIN, INT64_MAX), "overflowing difference counts as recent");
    CHECK(DNTGuardIsRecent(INT64_MAX, INT64_MIN), "negative overflow counts as recent");
}

static void test_guard_decide(void) {
    DNTGuardState none = { DNTGuardNone, 0, { 0, 0 } }, next;
    char buffer[DNTGuardMaxBytes];
    CHECK(DNTGuardDecide(&none, 1000, &next) == DNTGuardRecord && next.count == 1 && next.times[0] == 1000, "none -> [now]");
    CHECK(DNTGuardSerialize(&next, buffer, sizeof(buffer)) == 5 && memcmp(buffer, "1000\n", 5) == 0, "serialize one");

    DNTGuardState one = parse("1000\n");
    CHECK(DNTGuardDecide(&one, 1100, &next) == DNTGuardRecord && next.count == 2 && next.times[0] == 1000 && next.times[1] == 1100, "[t] -> [t, now]");

    DNTGuardState two = parse("1000\n1100\n");
    CHECK(DNTGuardDecide(&two, 1600, &next) == DNTGuardTrip && next.kind == DNTGuardTripped, "third launch within 600 s trips");
    CHECK(DNTGuardSerialize(&next, buffer, sizeof(buffer)) == 8 && memcmp(buffer, "tripped\n", 8) == 0, "serialize tripped");
    CHECK(DNTGuardDecide(&two, 1601, &next) == DNTGuardRecord && next.times[0] == 1100 && next.times[1] == 1601, "oldest outside window -> [later, now]");

    DNTGuardState reversed = parse("1100\n100\n");  // clock set back between the two writes
    CHECK(DNTGuardDecide(&reversed, 2000, &next) == DNTGuardRecord && next.times[0] == 100 && next.times[1] == 2000,
          "keeps the later-written time, not the larger value");
    DNTGuardState future = parse("5000\n5100\n");
    CHECK(DNTGuardDecide(&future, 1000, &next) == DNTGuardTrip, "future times trip (safe direction)");

    DNTGuardState tripped = parse("tripped\n"), malformed = parse("x\n");
    CHECK(DNTGuardDecide(&tripped, 1000, &next) == DNTGuardRefuse, "tripped -> refuse, no write");
    CHECK(DNTGuardDecide(&malformed, 1000, &next) == DNTGuardRefuse, "malformed -> refuse, no write");

    // Three launches: record, record, trip; a fourth sees "tripped" and refuses.
    DNTGuardState state = none;
    int64_t now = 1700000000;
    DNTGuardAction actions[3];
    for (int i = 0; i < 3; i++) {
        actions[i] = DNTGuardDecide(&state, now + 60 * i, &next);
        size_t length = DNTGuardSerialize(&next, buffer, sizeof(buffer));
        state = DNTGuardParse(buffer, length);
    }
    CHECK(actions[0] == DNTGuardRecord && actions[1] == DNTGuardRecord && actions[2] == DNTGuardTrip && state.kind == DNTGuardTripped,
          "round trip: record, record, trip");

    DNTGuardState big = { DNTGuardTimes, 2, { INT64_MAX, INT64_MAX } };
    CHECK(DNTGuardSerialize(&big, buffer, sizeof(buffer)) == 40, "two INT64_MAX lines fit in 64 bytes");
    CHECK(DNTGuardSerialize(&big, buffer, 39) == 0, "serialize refuses a short buffer");
    DNTGuardState negative = { DNTGuardTimes, 1, { -1, 0 } };
    CHECK(DNTGuardSerialize(&negative, buffer, sizeof(buffer)) == 0, "serialize refuses a negative time");
    DNTGuardState empty = { DNTGuardTimes, 0, { 0, 0 } };
    CHECK(DNTGuardSerialize(&empty, buffer, sizeof(buffer)) == 0, "serialize refuses zero times");
}

// 0.1.5 (RESEARCH.md §8.18): the windowed rule, and SpringBoard's 10-minute rule unchanged by it.
static void test_guard_window(void) {
    DNTGuardState two = parse("1000\n1100\n"), next, a, b;
    CHECK(DNTGuardDecideWithin(&two, 1120, 120, &next) == DNTGuardTrip, "rate: third launch within 120 s trips");
    CHECK(DNTGuardDecideWithin(&two, 1121, 120, &next) == DNTGuardRecord && next.times[0] == 1100 &&
          next.times[1] == 1121, "rate: oldest at 121 s -> record");
    CHECK(DNTGuardIsRecentWithin(1000, 1120, 120) && !DNTGuardIsRecentWithin(1000, 1121, 120), "rate: 120 s boundary");
    CHECK(DNTGuardIsRecentWithin(INT64_MIN, INT64_MAX, 120), "rate: overflow counts as recent");
    const char *files[] = { "1000\n", "1000\n1100\n", "1000\n1601\n", "1100\n100\n", "5000\n5100\n", "tripped\n", "x\n" };
    int64_t times[] = { 1000, 1600, 1601, 1700, 2000, 5000 };
    int same = 1;
    for (size_t f = 0; f < sizeof(files) / sizeof(files[0]); f++) {
        DNTGuardState state = parse(files[f]);
        for (size_t t = 0; t < sizeof(times) / sizeof(times[0]); t++) {
            DNTGuardAction x = DNTGuardDecide(&state, times[t], &a);
            DNTGuardAction y = DNTGuardDecideWithin(&state, times[t], DNTGuardWindowSeconds, &b);
            same &= x == y && memcmp(&a, &b, sizeof(a)) == 0;
        }
    }
    DNTGuardState none = { DNTGuardNone, 0, { 0, 0 } };
    same &= DNTGuardDecide(&none, 7, &a) == DNTGuardDecideWithin(&none, 7, DNTGuardWindowSeconds, &b) &&
            memcmp(&a, &b, sizeof(a)) == 0;
    CHECK(same, "DNTGuardDecide == DNTGuardDecideWithin(600) on every case (SpringBoard unchanged)");
}

static void test_latch(void) {
    _Atomic int latch = DNTLatchUndecided;
    int current = -1;
    CHECK(DNTLatchBegin(&latch, &current) && current == DNTLatchDeciding, "begin owns deciding");
    CHECK(!DNTLatchBegin(&latch, &current) && current == DNTLatchDeciding, "reentrant begin sees deciding");
    CHECK(DNTLatchFinish(&latch, 1) == DNTLatchYes && atomic_load(&latch) == DNTLatchYes, "finish yes");
    CHECK(!DNTLatchBegin(&latch, &current) && current == DNTLatchYes, "begin after yes sees yes");
    CHECK(DNTLatchRefuse(&latch) == DNTLatchYes && atomic_load(&latch) == DNTLatchYes, "refuse after yes stays yes");

    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    CHECK(DNTLatchFinish(&latch, 0) == DNTLatchNo, "finish no");

    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    CHECK(DNTLatchRefuse(&latch) == DNTLatchNo, "refuse during deciding wins");
    CHECK(DNTLatchFinish(&latch, 1) == DNTLatchNo && atomic_load(&latch) == DNTLatchNo, "finish after refuse stays no");

    atomic_store(&latch, DNTLatchUndecided);
    CHECK(DNTLatchRefuse(&latch) == DNTLatchNo, "refuse before decision -> no");
    CHECK(!DNTLatchBegin(&latch, &current) && current == DNTLatchNo, "begin after refuse sees no");
    CHECK(DNTLatchRefuse(&latch) == DNTLatchNo, "refuse is idempotent");

    // Tentative decision (site da298): yes or back to undecided, never "no" by itself.
    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    CHECK(DNTLatchFinishTentative(&latch, 1) == DNTLatchYes && atomic_load(&latch) == DNTLatchYes, "tentative pass -> yes");
    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    CHECK(DNTLatchFinishTentative(&latch, 0) == DNTLatchUndecided && atomic_load(&latch) == DNTLatchUndecided,
          "tentative fail -> undecided");
    CHECK(DNTLatchBegin(&latch, &current) && current == DNTLatchDeciding, "749360 can still decide after a deferral");
    CHECK(DNTLatchFinish(&latch, 0) == DNTLatchNo, "749360 then stores no");
    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    CHECK(DNTLatchRefuse(&latch) == DNTLatchNo, "refuse during a tentative decision wins");
    CHECK(DNTLatchFinishTentative(&latch, 1) == DNTLatchNo && atomic_load(&latch) == DNTLatchNo, "tentative pass after refuse stays no");
    CHECK(DNTLatchFinishTentative(&latch, 0) == DNTLatchNo && atomic_load(&latch) == DNTLatchNo, "tentative fail after refuse stays no");
    // Refuse after a tentative deferral (the swap the callback lost to deciding -> undecided) still lands no.
    atomic_store(&latch, DNTLatchUndecided);
    DNTLatchBegin(&latch, &current);
    DNTLatchFinishTentative(&latch, 0);
    CHECK(DNTLatchRefuse(&latch) == DNTLatchNo && atomic_load(&latch) == DNTLatchNo, "refuse after a deferral -> no");
    atomic_store(&latch, DNTLatchYes);
    CHECK(DNTLatchFinishTentative(&latch, 0) == DNTLatchYes && atomic_load(&latch) == DNTLatchYes, "tentative finish never undoes yes");
}

static void test_token(void) {
    _Atomic uintptr_t token = 0;
    CHECK(DNTTokenArm(&token, 0x111), "arm free token");
    CHECK(!DNTTokenArm(&token, 0x222), "second thread cannot arm a held token");
    CHECK(!DNTTokenArm(&token, 0x111), "owner cannot arm twice");
    CHECK(!DNTTokenConsume(&token, 0x222), "another thread cannot consume it");
    CHECK(DNTTokenConsume(&token, 0x111), "owner consumes it");
    CHECK(!DNTTokenConsume(&token, 0x111), "consumed once only");
    CHECK(atomic_load(&token) == 0, "token free after consume");
}

static void test_answers(void) {
    // Return addresses at the run-2 load addresses (derived below in test_stubs; any base works here).
    uintptr_t returns[DNTStage1SiteCount];
    const uintptr_t sb = 0x1fb204000, sbui = 0x1d6ffb000;
    for (int i = 0; i < DNTStage1SiteCount; i++) {
        returns[i] = (kDNTSites[i].image == DNTImageSpringBoard ? sb : sbui) + kDNTSites[i].offset + 4;
    }
    for (int i = 0; i < DNTStage1SiteCount; i++) CHECK(DNTSiteIndex(returns, returns[i]) == i, "site %d matches its return address", i);
    CHECK(DNTSiteIndex(returns, sb + 0x749360) == -1, "the bl address itself is not a return address");
    CHECK(DNTSiteIndex(returns, 0) == -1, "null ra");
    static const uint32_t tierB[] = { 0x65dac, 0x3b4e80, 0x4ab1d8, 0x5d0954, 0x25815c, 0x47bfbc };
    for (size_t i = 0; i < sizeof(tierB) / sizeof(tierB[0]); i++) {
        CHECK(DNTSiteIndex(returns, sb + tierB[i] + 4) == -1, "tier-B SB+0x%x excluded", tierB[i]);
    }
    // M3 promotions (0.3.1): lock element, proud lock (SBUI), ringer, charging.
    CHECK(DNTSiteIndex(returns, sb + 0x14dff0 + 4) == 10 && DNTSiteIndex(returns, sbui + 0x15db8 + 4) == 11 &&
          DNTSiteIndex(returns, sb + 0x324bc0 + 4) == 12 && DNTSiteIndex(returns, sb + 0x6c10d4 + 4) == 13, "M3 sites 10-13");
    CHECK(DNTSiteIndex(returns, sb + 0x1afcc8 + 4) == 14 && DNTSiteIndex(returns, sb + 0x457c0c + 4) == 15,
          "switcher zoom sites 14-15");
    CHECK(DNTSiteIndex(returns, sb + 0x15db8 + 4) == -1, "SBUI 15db8 in the SB image does not match");
    CHECK(DNTSiteIndex(returns, sb + 0x26793c + 4) == -1 && DNTSiteIndex(returns, sb + 0x3c0b14 + 4) == -1, "untraced 26793c/3c0b14 excluded");
    CHECK(DNTSiteIndex(returns, sb + 0x6f18c + 4) == -1, "SBUI offset in the SB image does not match");

    // DNTSubtypeAnswer(ready, site, hadToken, latch, mainThread). Not ready is native for every input;
    // the remaining cases are named, not recomputed with the rule's own expression.
    for (int latch = DNTLatchUndecided; latch <= DNTLatchNo; latch++) {
        for (int site = -1; site < DNTStage1SiteCount; site++) {
            for (int token = 0; token < 2; token++) {
                for (int main = 0; main < 2; main++) {
                    CHECK(DNTSubtypeAnswer(0, site, token, latch, main) == DNTAnswerNative,
                          "not ready -> native (site %d token %d latch %d main %d)", site, token, latch, main);
                }
            }
        }
    }
    CHECK(DNTSubtypeAnswer(1, DNTDecisionSite, 0, DNTLatchUndecided, 1) == DNTAnswerDecide, "decision site, main, undecided -> decide");
    CHECK(DNTSubtypeAnswer(1, DNTDecisionSite, 1, DNTLatchUndecided, 1) == DNTAnswerDecide, "decision site with a token -> decide");
    CHECK(DNTSubtypeAnswer(1, DNTPillSiteIndex, 1, DNTLatchYes, 0) == DNTAnswerIsland, "pill site with token after yes -> island");
    CHECK(DNTSubtypeAnswer(1, 1, 0, DNTLatchYes, 0) == DNTAnswerIsland, "listed site after yes, background -> island");
    CHECK(DNTSubtypeAnswer(1, 1, 0, DNTLatchNo, 1) == DNTAnswerNative, "listed site after no -> native");
    CHECK(DNTSubtypeAnswer(1, -1, 1, DNTLatchUndecided, 1) == DNTAnswerNative, "pill token before the decision -> native");
    CHECK(DNTSubtypeAnswer(1, -1, 1, DNTLatchNo, 1) == DNTAnswerNative, "pill token after no -> native");
    CHECK(DNTSubtypeAnswer(1, -1, 0, DNTLatchUndecided, 1) == DNTAnswerNative, "unlisted caller before the decision -> native");
    CHECK(DNTSubtypeAnswer(1, -1, 0, DNTLatchYes, 1) == DNTAnswerNative, "unlisted caller after yes -> native");
    CHECK(DNTSubtypeAnswer(1, -1, 1, DNTLatchYes, 1) == DNTAnswerIsland, "pill token after yes -> island");
    CHECK(DNTSubtypeAnswer(1, DNTDecisionSite, 0, DNTLatchUndecided, 0) == DNTAnswerNative, "decision site off main -> native");
    CHECK(DNTSubtypeAnswer(1, 1, 0, DNTLatchUndecided, 1) == DNTAnswerNative, "other site before the decision -> native");
    CHECK(DNTSubtypeAnswer(1, DNTDecisionSite, 0, DNTLatchDeciding, 1) == DNTAnswerNative, "reentrant decision -> native");
    CHECK(DNTSubtypeAnswer(1, DNTDecisionSite, 0, DNTLatchNo, 1) == DNTAnswerNative, "latch no -> native, never re-decided");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 0, DNTLatchUndecided, 1) == DNTAnswerTryDecide, "da298, main, undecided -> tentative decision");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 1, DNTLatchUndecided, 1) == DNTAnswerTryDecide, "da298 with a token -> tentative decision");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 0, DNTLatchUndecided, 0) == DNTAnswerNative, "da298 off main -> native");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 0, DNTLatchDeciding, 1) == DNTAnswerNative, "da298 during a decision -> native");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 0, DNTLatchYes, 0) == DNTAnswerIsland, "da298 after yes -> island");
    CHECK(DNTSubtypeAnswer(1, DNTActivitySite, 0, DNTLatchNo, 1) == DNTAnswerNative, "da298 after no -> native");
    // Only 749360 and da298 can start a decision.
    for (int site = -1; site < DNTStage1SiteCount; site++) {
        if (site == DNTDecisionSite || site == DNTActivitySite) continue;
        for (int token = 0; token < 2; token++) {
            CHECK(DNTSubtypeAnswer(1, site, token, DNTLatchUndecided, 1) == DNTAnswerNative,
                  "site %d token %d undecided, main -> native (no decision)", site, token);
        }
    }
}

static void test_notch(void) {
    CHECK(DNTRectIsNotch(114.333333, 0, 161.333333, 33.666667), "measured notch");
    CHECK(DNTRectIsNotch(114.343, 0.009, 161.325, 33.675), "within 0.01");
    CHECK(!DNTRectIsNotch(114.345, 0, 161.333333, 33.666667), "x off by 0.012");
    CHECK(!DNTRectIsNotch(114.333333, 0, 161.333333, 37.0), "height 37 (island pill) rejected");
    CHECK(!DNTRectIsNotch(114.333333, 11, 161.333333, 33.666667), "y 11 rejected");
    CHECK(!DNTRectIsNotch(0, 0, 0, 0), "zero rect rejected");
}

static void test_load_order(void) {
    CHECK(strcmp(DNTLastComponent("/a/b/c.dylib"), "c.dylib") == 0 && strcmp(DNTLastComponent("c"), "c") == 0 &&
          strcmp(DNTLastComponent(NULL), "") == 0, "last component");
    CHECK(DNTIsPeninsulaName("DynamicPeninsula.dylib") && DNTIsPeninsulaName("DynamicPenUIKit.dylib") &&
          DNTIsPeninsulaName("dynamicpeninsula.dylib") && !DNTIsPeninsulaName("DynamicNotch.dylib") &&
          !DNTIsPeninsulaName("zDynamicNotch.dylib") && !DNTIsPeninsulaName(NULL), "DynamicPen* names");

    DNTLoadedScan scan = { 0, 0, 0 };
    DNTScanLoadedImage(&scan, "/usr/lib/libobjc.A.dylib");
    DNTScanLoadedImage(&scan, "/private/preboot/X/jb-Y/procursus/usr/lib/libellekit.dylib");
    DNTScanLoadedImage(&scan, "/private/preboot/X/jb-Y/procursus/usr/lib/TweakInject/Choicy.dylib");
    DNTScanLoadedImage(&scan, "/private/preboot/X/jb-Y/procursus/usr/lib/TweakInject/aTweak.dylib");
    DNTScanLoadedImage(&scan, "/private/preboot/X/jb-Y/procursus/usr/lib/TweakInject/zDynamicNotch.dylib");
    CHECK(!scan.sawPeninsula && scan.before == 2 && scan.after == 0, "normal scan: two before, none after, own image neutral");
    DNTScanLoadedImage(&scan, "/private/preboot/X/jb-Y/procursus/usr/lib/TweakInject/zz.dylib");
    CHECK(scan.after == 1, "zz.dylib sorts after ours");
    DNTScanLoadedImage(&scan, "/elsewhere/DynamicPeninsula.dylib");
    CHECK(scan.sawPeninsula && scan.before == 2, "DynamicPen* anywhere is seen; outside TweakInject not counted");

    CHECK(DNTDirectoryEntrySortsAfter("zz.dylib") && DNTDirectoryEntrySortsAfter("zebra.dylib") &&
          DNTDirectoryEntrySortsAfter("~x.dylib"), "after: zz, zebra, ~x");
    CHECK(!DNTDirectoryEntrySortsAfter("zDynamicNotch.dylib") && !DNTDirectoryEntrySortsAfter("zDynamicNotch.plist") &&
          !DNTDirectoryEntrySortsAfter("zz.plist") && !DNTDirectoryEntrySortsAfter("Choicy.dylib") &&
          !DNTDirectoryEntrySortsAfter("aTweak.dylib") && !DNTDirectoryEntrySortsAfter("DynamicPeninsula.dylib") &&
          !DNTDirectoryEntrySortsAfter(".dylib") && !DNTDirectoryEntrySortsAfter(".") && !DNTDirectoryEntrySortsAfter(".."),
          "not after: own, plists, earlier names, dot entries");
}

// Scripted directory reader: yields names[0..count), then fails with failErrno at index failAt
// (or reports the end when failAt < 0). Also counts calls so a scan that keeps reading is caught.
typedef struct { const char *const *names; int count, failAt, failErrno, calls; } FakeDirectory;

static const char *fake_read(void *context, int *error) {
    FakeDirectory *d = context;
    int i = d->calls++;
    if (i == d->failAt) { *error = d->failErrno; return NULL; }
    if (i < d->count) return d->names[i];
    *error = 0;
    return NULL;
}

static DNTDirectoryScan fake_scan(const char *const *names, int count, int failAt, int failErrno, int max, int *calls) {
    FakeDirectory d = { names, count, failAt, failErrno, 0 };
    DNTDirectoryScan scan = DNTScanDirectory(fake_read, &d, max);
    if (calls) *calls = d.calls;
    return scan;
}

static void test_directory_scan(void) {
    static const char *const normal[] = { ".", "..", "Choicy.dylib", "Choicy.plist", "DynamicPeninsula.dylib",
                                          "DynamicPeninsula.plist", "zDynamicNotch.dylib", "zDynamicNotch.plist" };
    static const char *const late[] = { ".", "..", "zDynamicNotch.dylib", "zz.dylib" };
    DNTDirectoryScan s;
    int calls = 0;

    s = fake_scan(normal, 8, -1, 0, 512, &calls);
    CHECK(s.status == DNTDirectoryScanComplete && s.after == 0 && s.peninsulaFiles == 2 && calls == 9,
          "normal directory: complete, nothing after, 2 DynamicPen* files, stops at the end");
    s = fake_scan(normal, 0, -1, 0, 512, NULL);
    CHECK(s.status == DNTDirectoryScanComplete && s.after == 0 && s.peninsulaFiles == 0, "empty read: complete");
    s = fake_scan(late, 4, -1, 0, 512, NULL);
    CHECK(s.status == DNTDirectoryScanComplete && s.after == 1, "zz.dylib on disk counted after");

    s = fake_scan(normal, 8, 0, EIO, 512, &calls);
    CHECK(s.status == DNTDirectoryScanReadError && s.error == EIO && calls == 1, "error on first read: refuse, not end");
    s = fake_scan(normal, 8, 3, EIO, 512, &calls);
    CHECK(s.status == DNTDirectoryScanReadError && s.error == EIO && calls == 4, "error mid-directory: refuse, stop reading");
    s = fake_scan(late, 4, 3, EBADF, 512, NULL);
    CHECK(s.status == DNTDirectoryScanReadError && s.error == EBADF,
          "error before a late entry would be seen: refuse (the truncated listing is never trusted)");
    s = fake_scan(normal, 8, 8, ENOENT, 512, NULL);
    CHECK(s.status == DNTDirectoryScanReadError && s.error == ENOENT, "error in place of the end: refuse");

    s = fake_scan(normal, 8, -1, 0, 8, NULL);
    CHECK(s.status == DNTDirectoryScanComplete, "exactly the bound: complete");
    s = fake_scan(normal, 8, -1, 0, 7, &calls);
    CHECK(s.status == DNTDirectoryScanTooManyEntries && calls == 8, "one over the bound: refuse, stop reading");
}

typedef struct { uintptr_t pc; uint32_t words[4]; } Stub;

static uintptr_t direct(const Stub *s) {
    DNTStub d = DNTDecodeStub(s->words, s->pc);
    return d.kind == DNPStubDirect ? d.value : 0;
}

static void test_stubs(void) {
    // Run-2 import stubs (diagnostics/run2, words verbatim). All three S stubs must branch to the same
    // function; so must both SBSEnableJindo stubs.
    static const Stub sStubs[] = {
        { 0x201f76300, { 0xf0df7110, 0x91246210, 0xd61f0200, 0xd4200020 } },  // SpringBoard
        { 0x1d8eaa4d0, { 0xf0f3f770, 0x91246210, 0xd61f0200, 0xd4200020 } },  // SpringBoardUIServices
        { 0x1fb1a18e0, { 0x90e2dfd0, 0x91246210, 0xd61f0200, 0xd4200020 } },
    };
    static const Stub jStubs[] = {
        { 0x201f76b10, { 0x90e10130, 0x910b5210, 0xd61f0200, 0xd4200020 } },
        { 0x1d8eaa660, { 0x90f58790, 0x910b5210, 0xd61f0200, 0xd4200020 } },
    };
    uintptr_t s = direct(&sStubs[0]);
    CHECK(s != 0, "S stub decodes as direct");
    for (int i = 1; i < 3; i++) CHECK(direct(&sStubs[i]) == s, "S stub %d reaches the same S", i);
    uintptr_t j = direct(&jStubs[0]);
    CHECK(j != 0 && direct(&jStubs[1]) == j && j != s, "both SBSEnableJindo stubs reach one function, not S");

    // Every stage-1 site's bl, at the run-2 image base derived from site 0, reaches its image's S stub.
    uintptr_t sb = sStubs[0].pc - (DNPBranchImm26Target(kDNTSites[0].words[4], kDNTSites[0].offset) - kDNTSites[0].offset) - kDNTSites[0].offset;
    uintptr_t sbui = 0;
    for (int i = 0; i < DNTStage1SiteCount; i++) {
        if (kDNTSites[i].image != DNTImageUIServices) continue;
        sbui = sStubs[1].pc - (DNPBranchImm26Target(kDNTSites[i].words[4], kDNTSites[i].offset) - kDNTSites[i].offset) - kDNTSites[i].offset;
    }
    CHECK(sb == 0x1fb204000 && sbui == 0x1d6ffb000, "derived bases are the run-2 bases");
    int sbSites = 0, sbuiSites = 0;
    for (int i = 0; i < DNTStage1SiteCount; i++) {
        const DNTSite *site = &kDNTSites[i];
        uintptr_t base = site->image == DNTImageSpringBoard ? sb : sbui;
        uintptr_t stub = site->image == DNTImageSpringBoard ? sStubs[0].pc : sStubs[1].pc;
        CHECK(DNPIsDirectCall(site->words[4]), "site 0x%x: words[4] is a bl", site->offset);
        CHECK(DNPBranchImm26Target(site->words[4], base + site->offset) == stub, "site 0x%x: bl reaches its S stub", site->offset);
        uint32_t imm = 0;
        CHECK(DNPIsCmpImmediate(site->words[5], &imm) && (imm == 2556 || imm == 2796), "site 0x%x: cmp x0 with 2556 or 2796 follows (Jindo subtypes)", site->offset);
        if (site->image == DNTImageSpringBoard) sbSites++;
        else sbuiSites++;
    }
    CHECK(sbSites == 14 && sbuiSites == 2, "tier A + M3: 14 SpringBoard sites and 2 SpringBoardUIServices sites");
    CHECK(kDNTSites[DNTDecisionSite].offset == 0x749360 && kDNTSites[DNTPillSiteIndex].offset == 0x4fe9ec, "decision and pill indices");
    CHECK(kDNTSites[DNTActivitySite].offset == 0x0da298 && kDNTSites[DNTActivitySite].image == DNTImageSpringBoard,
          "activity index is SpringBoard da298");
    CHECK(kDNTPillInitOffset + 0x28 == kDNTSites[DNTPillSiteIndex].offset, "pill init + 0x28 is its S call");
    CHECK(DNTWordsEqual(&kDNTPillInitWords[6], kDNTSites[DNTPillSiteIndex].words, 9), "pill init words contain the 4fe9ec window");
    // SBUI 15db8 reaches the same SBUI S stub as 6f18c: cross-checks the derived SBUI base.
    CHECK(DNPBranchImm26Target(0x947a65c6, sbui + 0x15db8) == sStubs[1].pc, "SBUI 15db8 cross-check");
    for (int i = 0; i < DNTStage1SiteCount; i++) {
        for (int k = i + 1; k < DNTStage1SiteCount; k++) {
            CHECK(kDNTSites[i].image != kDNTSites[k].image || kDNTSites[i].offset != kDNTSites[k].offset, "sites %d/%d distinct", i, k);
        }
    }
    CHECK(kDNTSubtypeWords[0] == 0xd503237f && kDNTSubtypeWords[10] == 0xd65f0fff, "S starts with pacibsp, returns with retab");
}

static void test_trace(void) {
    _Atomic uintptr_t slots[3] = { 0, 0, 0 };
    uintptr_t a = 0x1800001000, b = 0x1800002000;
    CHECK(DNTTraceKey(a, 0, 0) == a, "native direct key is the return address");
    CHECK(DNTTraceKey(a, 1, 0) == (a | 1) && DNTTraceKey(a, 0, 1) == (a | 2) && DNTTraceKey(a, 1, 1) == (a | 3),
          "answer in bit 0, kind in bit 1");
    CHECK(DNTTraceKey(a | 3, 0, 0) == a, "low bits of the address are cleared");
    CHECK(DNTTraceRecord(slots, 3, 0) == DNTTraceSeen && slots[0] == 0, "key 0 is never recorded");
    CHECK(DNTTraceRecord(slots, 3, a) == DNTTraceNew, "first key is new");
    CHECK(DNTTraceRecord(slots, 3, a) == DNTTraceSeen, "same key again is seen");
    CHECK(DNTTraceRecord(slots, 3, a | 1) == DNTTraceNew, "same caller, other answer is new");
    CHECK(DNTTraceRecord(slots, 3, b) == DNTTraceNew, "third key fills the table");
    CHECK(DNTTraceRecord(slots, 3, b | 2) == DNTTraceFull, "fourth key: full");
    CHECK(DNTTraceRecord(slots, 3, a | 1) == DNTTraceSeen && DNTTraceRecord(slots, 3, b) == DNTTraceSeen,
          "recorded keys are still seen when full");
    CHECK(slots[0] == a && slots[1] == (a | 1) && slots[2] == b, "slots filled in order");

    CHECK(DNTIsSystemImagePath("/System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard"), "system framework");
    CHECK(DNTIsSystemImagePath("/usr/lib/libobjc.A.dylib"), "system library");
    CHECK(!DNTIsSystemImagePath("/usr/lib/TweakInject/x.dylib"), "TweakInject under /usr/lib is not system");
    CHECK(!DNTIsSystemImagePath("/var/jb/usr/lib/TweakInject/x.dylib"), "rootless TweakInject is not system");
    CHECK(!DNTIsSystemImagePath("/private/preboot/x/jb/usr/lib/x.dylib"), "jailbreak root is not system");
    CHECK(!DNTIsSystemImagePath("/var/containers/Bundle/Application/x/x.app/x"), "app is not system");
    CHECK(!DNTIsSystemImagePath("/System/Libraryx/y"), "prefix must end at a slash");
    CHECK(!DNTIsSystemImagePath(NULL) && !DNTIsSystemImagePath(""), "NULL and empty are not system");

    uintptr_t low = 0x16f000000, high = 0x16f100000;
    CHECK(DNTFrameRecordInStack(0x16f0fff00, low, high), "aligned record inside the stack");
    CHECK(DNTFrameRecordInStack(high - 16, low, high) && !DNTFrameRecordInStack(high - 8, low, high),
          "the record must end at or below the stack top");
    CHECK(!DNTFrameRecordInStack(high, low, high) && !DNTFrameRecordInStack(low - 16, low, high), "outside the stack");
    CHECK(!DNTFrameRecordInStack(0x16f0fff08, low, high), "misaligned record (8) refused");
    CHECK(!DNTFrameRecordInStack(0x16f0fff04, low, high), "misaligned record (4) refused");
    CHECK(!DNTFrameRecordInStack(0, low, high), "null refused");
    CHECK(!DNTFrameRecordInStack(UINTPTR_MAX & ~(uintptr_t)0xf, low, UINTPTR_MAX), "no wrap at the top of the address space");
    CHECK(!DNTFrameRecordInStack(low, low, low + 8) && !DNTFrameRecordInStack(low, high, low), "empty or inverted stack refused");
    CHECK(DNTCallerRecordPlausible(0x16f0fff40, 0x16f0fff00, low, high), "caller record above ours");
    CHECK(!DNTCallerRecordPlausible(0x16f0fff00, 0x16f0fff00, low, high), "caller record equal to ours refused");
    CHECK(!DNTCallerRecordPlausible(0x16f0ffec0, 0x16f0fff00, low, high), "caller record below ours refused");
    CHECK(!DNTCallerRecordPlausible(0x200000000, 0x16f0fff00, low, high), "caller record outside the stack refused");

    // The trace's frame check covers SBUIIsSystemApertureEnabled from its entry to the 6f18c window.
    CHECK(kDNTSites[DNTEnabledSite].image == DNTImageUIServices && kDNTSites[DNTEnabledSite].offset == 0x6f18c,
          "enabled index is SBUI 6f18c");
    CHECK(kDNTEnabledOffset + 16 * 4 == kDNTSites[DNTEnabledSite].offset - 0x10, "words end where the site window starts");
    CHECK(kDNTEnabledWords[0] == 0xd503237f, "starts with pacibsp");
    CHECK(kDNTEnabledWords[3] == 0xa9027bfd && kDNTEnabledWords[4] == 0x910083fd, "stp x29, x30, [sp, #0x20]; add x29, sp, #0x20");
}

// ClockAngel dylib (RESEARCH.md §8.14): its whole-function fingerprint agrees with the SpringBoard
// tables and the run-2 report, the control flow outside SpringBoard ends in the +0xa0 tail call, and
// the identity, answer and file-name rules.
static void test_client(void) {
    CHECK(memcmp(kDNCEnabledWords, kDNTEnabledWords, sizeof(kDNTEnabledWords)) == 0, "first 16 words are kDNTEnabledWords");
    CHECK(memcmp(kDNCEnabledWords + 16, kDNTSites[DNTEnabledSite].words, 9 * sizeof(uint32_t)) == 0,
          "+0x40...+0x60 are the 6f18c site window");
    // Run 2: the bl at +0x50 reaches the S stub 0x1d8eaa4d0, which fixes the function's address; the
    // two tail calls must then reach the report's SBSEnableJindo and SBSIsSystemApertureAvailable stubs.
    uintptr_t f = 0x1d8eaa4d0 - (DNPBranchImm26Target(kDNCEnabledWords[0x50 / 4], 0x50) - 0x50) - 0x50;
    CHECK(DNPIsDirectCall(kDNCEnabledWords[0x50 / 4]), "+0x50 is the bl to S (it fixes f)");
    CHECK(DNPIsDirectBranch(kDNCEnabledWords[DNCEnableJindoBranch / 4]) &&
          DNPBranchImm26Target(kDNCEnabledWords[DNCEnableJindoBranch / 4], f + DNCEnableJindoBranch) == 0x1d8eaa660,
          "+0x80 b reaches the SBSEnableJindo stub");
    CHECK(DNPIsDirectBranch(kDNCEnabledWords[DNCAvailableBranch / 4]) &&
          DNPBranchImm26Target(kDNCEnabledWords[DNCAvailableBranch / 4], f + DNCAvailableBranch) == 0x1d8eaa680,
          "+0xa0 b reaches the SBSIsSystemApertureAvailable stub");
    CHECK(kDNCEnabledWords[0x40 / 4] == 0xaa0003f5, "+0x40 mov x21, x0 (isEqualToString: result)");
    CHECK(DNPLocalBranchTarget(kDNCEnabledWords[0x4c / 4], 0x4c) == 0x84, "+0x4c cbz w21 -> +0x84 (not SpringBoard)");
    CHECK(DNPLocalBranchTarget(kDNCEnabledWords[0x60 / 4], 0x60) == 0xa4, "+0x60 b.ne -> +0xa4 (return 0)");
    CHECK(kDNCEnabledWords[0xa4 / 4] == 0x52800000 && kDNCEnabledWords[DNCEnabledWordCount - 1] == 0xd65f0fff,
          "+0xa4 mov w0, #0; ends with retab");
    int branches = 0;
    for (int i = 0x84 / 4; i < 0xa0 / 4; i++) branches += DNPLocalBranchTarget(kDNCEnabledWords[i], (uintptr_t)i * 4) != 0;
    CHECK(branches == 1 && kDNCEnabledWords[0x98 / 4] == 0xb6f00050, "+0x84...+0x9c: epilogue, only the PAC check branch");
    CHECK(kDNCAvailableWords[0] == 0xd503237f && kDNCAvailableWords[16] == 0x17fffff7 &&
          DNPIsDirectCall(kDNCAvailableWords[15]), "SBSIsSystemApertureAvailable: pacibsp ... bl dispatch_once; b back");

    CHECK(DNCClientCount == 5, "allowlist has exactly five clients (ClockAngel, MediaRemoteUI, Maps, BluetoothUIService, InCallService)");
    const DNCClient *call = DNCClientFor("com.apple.InCallService", "/Applications/InCallService.app/InCallService");
    CHECK(call && strcmp(call->name, "InCallService") == 0, "InCallService allowed (0.3.6)");
    CHECK(!DNCClientFor("com.apple.InCallService", "/System/Library/CoreServices/InCallService.app/InCallService") &&
          !DNCClientFor("com.apple.mobilephone", "/Applications/InCallService.app/InCallService"),
          "InCallService only by its bundle and path");
    const DNCClient *c = DNCClientFor("com.apple.ClockAngel", "/Applications/ClockAngel.app/ClockAngel");
    CHECK(c && strcmp(c->name, "ClockAngel") == 0, "ClockAngel allowed");
    c = DNCClientFor("com.apple.MediaRemoteUI", "/Applications/MediaRemoteUI.app/MediaRemoteUI");
    CHECK(c && strcmp(c->name, "MediaRemoteUI") == 0, "MediaRemoteUI allowed");
    c = DNCClientFor("com.apple.Maps", "/private/var/containers/Bundle/Application/6E705DF5-C697-4995-8BCE-FF415CDC2D42/Maps.app/Maps");
    CHECK(c && strcmp(c->name, "Maps") == 0, "Maps allowed from any container UUID");
    c = DNCClientFor("com.apple.BluetoothUIService", "/System/Library/CoreServices/BluetoothUIService.app/BluetoothUIService");
    CHECK(!DNCClientFor("com.apple.BluetoothUIService", "/Applications/BluetoothUIService.app/BluetoothUIService"), "BluetoothUIService only at its logged path");
    CHECK(c && strcmp(c->name, "BluetoothUIService") == 0, "BluetoothUIService allowed");
    CHECK(!DNCClientFor("com.apple.Maps", "/private/var/containers/Bundle/Application//Maps.app/Maps") &&
          !DNCClientFor("com.apple.Maps", "/private/var/containers/Bundle/Application/A/B/Maps.app/Maps") &&
          !DNCClientFor("com.apple.Maps", "/private/var/containers/Bundle/Application/A/Maps.app/Maps2") &&
          !DNCClientFor("com.apple.Maps", "/Applications/Maps.app/Maps") &&
          !DNCClientFor("com.example.Maps", "/private/var/containers/Bundle/Application/A/Maps.app/Maps"),
          "Maps: one non-empty UUID component, exact bundle and name");
    CHECK(DNCPathMatches("/a/*", "/a/b") && !DNCPathMatches("/a/*", "/a/") && !DNCPathMatches("/a/*", "/a/b/c") &&
          !DNCPathMatches("/a*", "/ab") && DNCPathMatches("/a*", "/a*"), "a '*' component only, literal elsewhere");
    CHECK(!DNCClientFor("com.apple.ClockAngel", "/Applications/MediaRemoteUI.app/MediaRemoteUI") &&
          !DNCClientFor("com.apple.MediaRemoteUI", "/var/jb/Applications/MediaRemoteUI.app/MediaRemoteUI") &&
          !DNCClientFor("com.apple.springboard", "/System/Library/CoreServices/SpringBoard.app/SpringBoard") &&
          !DNCClientFor(NULL, "/Applications/ClockAngel.app/ClockAngel") && !DNCClientFor("com.apple.ClockAngel", NULL),
          "bundle and path must match the same entry; others refused");

    CHECK(DNCEnabledAnswer(1, 1, 0, 1) == 1, "ready, original NO, Jindo YES -> YES");
    CHECK(DNCEnabledAnswer(1, 1, 0, 0) == 0, "Jindo NO -> NO (nothing to enable)");
    CHECK(DNCEnabledAnswer(1, 1, 1, 0) == 1, "original YES stays YES");
    CHECK(DNCEnabledAnswer(0, 1, 0, 1) == 0 && DNCEnabledAnswer(0, 1, 1, 0) == 1, "before ready: original");
    CHECK(DNCEnabledAnswer(1, 0, 0, 1) == 0 && DNCEnabledAnswer(1, 0, 1, 0) == 1, "option off: original");

    CHECK(strcmp(DNCOwnImageName, DNTOwnImageName) < 0 && !DNTDirectoryEntrySortsAfter(DNCOwnImageName),
          "client dylib never counts as sorting after the SpringBoard dylib");
    CHECK(!DNTIsPeninsulaName(DNCOwnImageName) && DNTHasDylibSuffix(DNCOwnImageName), "client dylib name");
}

// 0.2.9: region inner edges beside the island (RESEARCH.md §8.30).
static int near(double a, double b) { return fabs(a - b) < 0.001; }
static void test_island(void) {
    // Test 18 frames: time 47.5–84.5 (centre 66); cellular 285.33–304.67, network type 312–329,
    // battery 336.33–363.67. Screen 390 pt.
    DNTIslandSpan idle = { 343 / 3.0, 827 / 3.0, 101 / 3.0 }, bounce = { 111.67, 278.33, 34.33 };
    DNTIslandSpan music = { 75, 312, 101 / 3.0 }, timer = { 66, 340, 101 / 3.0 };
    DNTItem time[1] = { { 47.5, 84.5, DNTFadeWhenCovered, 0 } };
    DNTItem right[3] = { { 856 / 3.0, 914 / 3.0, DNTFadeWhenTight, 0 }, { 312, 329, DNTFadeWhenTight, 0 },
                         { 1009 / 3.0, 1091 / 3.0, DNTFadeWhenCovered, 0 } };
    CHECK(DNTPlaceItems(-1, time, 1, 390, NULL) == 0 && DNTPlaceItems(1, right, 3, 390, NULL) == 0 &&
          !right[0].faded, "no span: native");
    CHECK(DNTPlaceItems(-1, time, 1, 390, &idle) == 0 && DNTPlaceItems(1, right, 3, 390, &idle) == 0 &&
          !right[0].faded && !right[1].faded, "idle island: native");
    CHECK(DNTPlaceItems(-1, time, 1, 390, &bounce) == 0 && DNTPlaceItems(1, right, 3, 390, &bounce) == 0,
          "idle bounce: native");
    double dx = DNTPlaceItems(-1, time, 1, 390, &music);
    CHECK(near(dx, -47 / 3.0) && 84.5 + dx <= 75 - DNTItemGap, "music: time moves the minimum left");
    dx = DNTPlaceItems(1, right, 3, 390, &music);
    CHECK(near(dx, 6) && right[0].faded && !right[1].faded && !right[2].faded,
          "music: cellular fades, network type and battery move the minimum right");
    dx = DNTPlaceItems(-1, time, 1, 390, &timer);
    CHECK(near(dx, -74 / 3.0) && 47.5 + dx >= DNTScreenInset, "timer: time clears the island on screen");
    dx = DNTPlaceItems(1, right, 3, 390, &timer);
    CHECK(!time[0].faded, "timer: the time stays");
    CHECK(near(dx, 29 / 3.0) && right[0].faded && right[1].faded && !right[2].faded &&
          1009 / 3.0 + dx >= 340 + DNTItemGap - 0.01 && 1091 / 3.0 + dx <= 390 - DNTScreenInset,
          "timer: only the battery stays, fully visible");
    DNTIslandSpan wide = { 30, 385, 33.667 };
    dx = DNTPlaceItems(-1, time, 1, 390, &wide);
    CHECK(near(dx, -106 / 3.0) && 47.5 + dx >= DNTScreenInset && time[0].faded,
          "wide: time stops at the screen inset and fades under the island (0.3.6)");
    dx = DNTPlaceItems(1, right, 3, 390, &wide);
    CHECK(near(dx, 43 / 3.0) && 1091 / 3.0 + dx <= 390 - DNTScreenInset && right[0].faded && right[1].faded &&
          right[2].faded, "wide: battery stops at the screen inset and fades under the island (0.3.6)");
    // 0.3.6: the charging alert (test 28, x 40–350) covers the time and battery; the ringer alert
    // (54–336, tests 25 and 27) leaves the time on screen.
    DNTIslandSpan charging = { 40, 350, 101 / 3.0 }, ringer = { 54, 336, 101 / 3.0 };
    DNTItem clock[1] = { { 31, 69, DNTFadeWhenCovered, 0 } };
    DNTItem bar[3] = { { 856 / 3.0, 914 / 3.0, DNTFadeWhenTight, 0 }, { 312, 329, DNTFadeWhenTight, 0 },
                       { 1009 / 3.0, 1091 / 3.0, DNTFadeWhenCovered, 0 } };
    DNTPlaceItems(-1, clock, 1, 390, &charging);
    DNTPlaceItems(1, bar, 3, 390, &charging);
    CHECK(clock[0].faded && bar[0].faded && bar[1].faded && bar[2].faded, "charging alert: time and battery fade");
    DNTPlaceItems(-1, clock, 1, 390, &ringer);
    DNTPlaceItems(1, bar, 3, 390, &ringer);
    CHECK(!clock[0].faded && !bar[2].faded && bar[0].faded && bar[1].faded,
          "ringer alert: time and battery stay, connectivity fades");
    DNTItem privacy[2] = { { 300, 306, DNTFadeNever, 0 }, { 1009 / 3.0, 1091 / 3.0, DNTFadeWhenCovered, 0 } };
    DNTPlaceItems(1, privacy, 2, 390, &charging);
    CHECK(!privacy[0].faded && privacy[1].faded, "the privacy indicator never fades");
    DNTItem edge[1] = { { 8, 40, 0, 0 } };
    CHECK(DNTPlaceItems(-1, edge, 1, 390, &timer) == 0, "an item past the inset is not pushed back");
    DNTIslandSpan inside = { 120, 270, 30 };
    CHECK(DNTPlaceItems(-1, time, 1, 390, &inside) == 0 && DNTPlaceItems(1, right, 3, 390, &inside) == 0,
          "never toward the island");
    DNTIslandSpan oneSided = { 343 / 3.0, 290, 33.667 };
    CHECK(DNTPlaceItems(-1, time, 1, 390, &oneSided) == 0 && DNTPlaceItems(1, right, 3, 390, &oneSided) > 0,
          "a one-sided span moves one side");
    CHECK(!right[0].faded, "the minimum move clears the island without fading");
    // Left with Focus beside the time (test 21): time 27.67–64.67, Focus 69–82, long timer 83–317.33.
    DNTItem left[2] = { { 83 / 3.0, 194 / 3.0, DNTFadeWhenCovered, 0 }, { 69, 82, DNTFadeWhenTight, 0 } };
    DNTIslandSpan longTimer = { 83, 952 / 3.0, 101 / 3.0 };
    DNTIslandSpan farLeft = { 30, 952 / 3.0, 101 / 3.0 };
    dx = DNTPlaceItems(-1, left, 2, 390, &farLeft);
    CHECK(left[1].faded && left[0].faded && 83 / 3.0 + dx >= DNTScreenInset - 0.01,
          "left: Focus fades when the edge stops the group; the time fades under an island at x 30");
    DNTIslandSpan nearLeft = { 66, 952 / 3.0, 101 / 3.0 };
    dx = DNTPlaceItems(-1, left, 2, 390, &nearLeft);
    CHECK(left[1].faded && !left[0].faded, "left: the time stays beside a timer at x 66");
    dx = DNTPlaceItems(-1, left, 2, 390, &longTimer);
    CHECK(!left[1].faded && 82 + dx <= 83 - DNTItemGap, "left: Focus stays when the group fits");
    DNTItem pixel[1] = { { 300, 310, 0, 0 } };
    DNTIslandSpan odd = { 100, 300.1, 30 };
    dx = DNTPlaceItems(1, pixel, 1, 390, &odd);
    CHECK(near(dx * 3, round(dx * 3)) && 300 + dx >= 306.1, "moves are whole pixels, rounded away");
    double nl = 343 / 3.0, nr = 827 / 3.0, nh = 101 / 3.0;
    DNTIslandSpan pop = { 98.33, 292, 37.33 }, pop2 = { 95, 295, 37.67 }, long_ = { 83, 317.33, nh };
    CHECK(DNTClassifySpan(NULL, nl, nr, nh) == DNTIslandNone, "no span: none");
    CHECK(DNTClassifySpan(&idle, nl, nr, nh) == DNTIslandIdle && DNTClassifySpan(&bounce, nl, nr, nh) == DNTIslandIdle,
          "notch-sized island and its bounce: idle");
    CHECK(DNTClassifySpan(&pop, nl, nr, nh) == DNTIslandTransient && DNTClassifySpan(&pop2, nl, nr, nh) == DNTIslandTransient,
          "idle tap pop: transient");
    CHECK(DNTClassifySpan(&music, nl, nr, nh) == DNTIslandActive && DNTClassifySpan(&timer, nl, nr, nh) == DNTIslandActive &&
          DNTClassifySpan(&long_, nl, nr, nh) == DNTIslandActive, "compact activities: active");
}

static void test_others_inert(void) {
    // 0.3.7: no observer mode; every other process is inert.
    CHECK(!DNCClientFor("com.apple.springboard", "/System/Library/CoreServices/SpringBoard.app/SpringBoard"),
          "SpringBoard is not a client");
    CHECK(!DNCClientFor("com.apple.PassbookUIService", "/Applications/PassbookUIService.app/PassbookUIService"),
          "other Apple processes are not clients");
}

static void test_prefs(void) {
    // 0.4.0: every option on by default (0.3.8), one distinct bit per key.
    CHECK(DNTPrefDefaults == DNTPrefAll && DNTPrefKeyCount == 10, "10 options, all on by default");
    unsigned seen = 0;
    for (int i = 0; i < DNTPrefKeyCount; i++) {
        CHECK(!(seen & kDNTPrefKeys[i].bit) && kDNTPrefKeys[i].bit, "key %s has its own bit", kDNTPrefKeys[i].key);
        seen |= kDNTPrefKeys[i].bit;
        for (int j = 0; j < i; j++) CHECK(strcmp(kDNTPrefKeys[i].key, kDNTPrefKeys[j].key) != 0, "unique key");
    }
    CHECK(seen == DNTPrefAll, "the keys cover every bit");
    CHECK(DNTPrefApply(DNTPrefAll, DNTPrefTimer, 0) == (DNTPrefAll & ~DNTPrefTimer), "false turns one off");
    CHECK(DNTPrefApply(0, DNTPrefTimer, 1) == DNTPrefTimer, "true turns one on");
    CHECK(DNTPrefApply(DNTPrefAll, DNTPrefTimer, -1) == DNTPrefAll, "missing or not a boolean: default stays");
    // Sites: the M3 feature promotions (DNTFingerprints.h order) and nothing else.
    for (int s = -1; s < DNTStage1SiteCount; s++) {
        unsigned want = s == 10 || s == 11 ? DNTPrefFaceID : s == 12 ? DNTPrefSilentMode : s == 13 ? DNTPrefCharging : 0;
        CHECK(DNTPrefSiteBit(s) == want, "site %d option", s);
        CHECK(DNTPrefSiteAllows(s, 0, 0) == !want, "site %d with every option off", s);
        CHECK(DNTPrefSiteAllows(s, DNTPrefAll, DNTPrefAll), "site %d with every option on", s);
    }
    CHECK(kDNTSites[10].offset == 0x14dff0 && kDNTSites[11].offset == 0x015db8 && kDNTSites[12].offset == 0x324bc0 &&
          kDNTSites[13].offset == 0x6c10d4, "sites 10-13 are Face ID, passcode, ringer, charging");
    CHECK(DNTPrefSiteAllows(10, 0, DNTPrefFaceID) && !DNTPrefSiteAllows(11, DNTPrefAll, 0), "Face ID: the launch value");
    CHECK(!DNTPrefSiteAllows(13, DNTPrefAll & ~DNTPrefCharging, DNTPrefAll), "charging: the live value");
    // Clients: each feature client follows its own option and the master switch; calls only the master.
    const char *bundles[] = { "com.apple.ClockAngel", "com.apple.MediaRemoteUI", "com.apple.Maps",
                              "com.apple.BluetoothUIService", "com.apple.InCallService" };
    unsigned bits[] = { DNTPrefTimer, DNTPrefNowPlaying, DNTPrefMaps, DNTPrefAirPods, 0 };
    for (int i = 0; i < 5; i++) {
        CHECK(strcmp(kDNCClients[i].bundle, bundles[i]) == 0 && kDNCClients[i].pref == bits[i], "client %d option", i);
        CHECK(DNCClientAllowed(&kDNCClients[i], DNTPrefAll), "client %d on by default", i);
        CHECK(!DNCClientAllowed(&kDNCClients[i], DNTPrefAll & ~DNTPrefEnabled), "client %d: master off", i);
        CHECK(DNCClientAllowed(&kDNCClients[i], DNTPrefAll & ~bits[i]) == !bits[i], "client %d: own option off", i);
    }
}

int main(void) {
    test_arming();
    test_guard_parse();
    test_guard_recency();
    test_guard_decide();
    test_guard_window();
    test_latch();
    test_token();
    test_answers();
    test_notch();
    test_load_order();
    test_directory_scan();
    test_stubs();
    test_trace();
    test_client();
    test_island();
    test_others_inert();
    test_prefs();
    printf("%d ok, %d bad\n", ok, bad);
    return bad != 0;
}
HARNESS

clang -std=c11 -Wall -Wextra -Werror -I"$root/tweak/src" -I"$root/probe/src" "$work/harness.c" -o "$work/harness"
"$work/harness"
