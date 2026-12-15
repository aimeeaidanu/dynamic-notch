// DNTFingerprints.h: the code fingerprints and stage-1 call sites (RESEARCH.md §7.7, §8.3). Run-2
// words; those run 1 also dumped (S, SBSEnableJindo, pill init, sensorRegionSize) are identical there.
// Pure C data, so scripts/test-tweak-rules.sh checks this exact table on
// the Mac (every site's bl reaches the run-2 SBFEffectiveArtworkSubtype stub).
#pragma once

#include <stdint.h>

#include "DNTRules.h"

static const uint32_t kDNTSubtypeWords[17] = {
    0xd503237f, 0xa9bf7bfd, 0x910003fd, 0xb025c608, 0xf940cd08, 0xb100051f, 0x540000a1, 0xb025c608, 0xf940c900,
    0xa8c17bfd, 0xd65f0fff, 0xb025c600, 0x91066000, 0xd028b461, 0x913a2021, 0x940233ef, 0x17fffff7,
};

static const uint32_t kDNTEnableJindoWords[5] = { 0xb00000e0, 0x911b5000, 0xb0000101, 0x9118e821, 0x145abe07 };

typedef enum { DNTImageSpringBoard = 0, DNTImageUIServices } DNTImage;

typedef struct {
    DNTImage image;
    uint32_t offset;     // of the `bl`; the return address is offset + 4
    uint32_t words[9];   // offset - 0x10 ... offset + 0x10; words[4] is the bl
} DNTSite;

// Stage 1 = tier A (§7.7) plus the M3 promotions. Index 0 is the decision site; DNTPillSiteIndex is 4fe9ec.
enum { DNTPillSiteIndex = 5 };

static const DNTSite kDNTSites[DNTStage1SiteCount] = {
    { DNTImageSpringBoard, 0x749360, { 0xaa1503e0, 0x9598abb7, 0x910163e0, 0x9598abb5, 0x9598a3e8, 0xf12bb01f, 0x52813f88, 0xfa481004, 0x9a9f0288 } },
    { DNTImageSpringBoard, 0x7494cc, { 0x910083fd, 0xaa0003f3, 0x9598ac07, 0xf90007e0, 0x9598a38d, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000261 } },
    { DNTImageSpringBoard, 0x74956c, { 0x910083fd, 0xaa0003f3, 0x9598abdf, 0xf90007e0, 0x9598a365, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000261 } },
    { DNTImageSpringBoard, 0x749984, { 0xaa0103f5, 0xaa0003f3, 0x9598aad9, 0xf90007e0, 0x9598a25f, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54001221 } },
    { DNTImageSpringBoard, 0x749d90, { 0xaa0103f4, 0xaa0003f3, 0x9598a9d6, 0xf90007e0, 0x9598a15c, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000701 } },
    { DNTImageSpringBoard, 0x4fe9ec, { 0xaa0103f4, 0xaa0003f3, 0x940929d4, 0x340000c0, 0x95a1ce45, 0xf127f01f, 0x54000220, 0xf12bb01f, 0x540001e0 } },
    { DNTImageSpringBoard, 0x0c5834, { 0xaa1503e2, 0x942a39ce, 0x941a0e42, 0x340002e0, 0x95b2b2b3, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000241 } },
    { DNTImageSpringBoard, 0x0da298, { 0xf8746a60, 0x942a050d, 0x9419bba9, 0x34000560, 0x95b2601a, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x540004c1 } },
    { DNTImageSpringBoard, 0x428fc0, { 0x910003e0, 0x95a52ccb, 0x940c805f, 0x34000ba0, 0x95a524d0, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000b01 } },
    { DNTImageUIServices,  0x06f18c, { 0xaa0003f5, 0x947902ec, 0x947902e3, 0x340001d5, 0x947900d1, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000221 } },
    // M3 (0.3.1, RESEARCH.md §8.36): former tier-B sites the gate map attributed to feature elements.
    // +[SBLockElementViewProvider deviceSupportsElement] (the Face ID lock element)
    { DNTImageSpringBoard, 0x14dff0, { 0x90003781, 0x9104b021, 0x95b096c2, 0x340000c0, 0x95b090c4, 0xf127f01f, 0x52815d88, 0xfa481004, 0x1a9f17e0 } },
    // -[SBUIPasscodeLockViewBase _accountingForExternallyShownProudLock] (the same lock, passcode side)
    { DNTImageUIServices,  0x015db8, { 0x900003a1, 0x913bd021, 0x947a66f4, 0x340000c0, 0x947a65c6, 0xf127f01f, 0x52815d88, 0xfa481004, 0x1a9f17e0 } },
    // -[SBRingerControl activateRingerHUD:withInitialVolume:fromSource:] (silent mode)
    { DNTImageSpringBoard, 0x324bc0, { 0x95a93e0c, 0x95a93e07, 0x9410915f, 0x34000220, 0x95a935d0, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000181 } },
    // -[SBStatusBarStateAggregator setBatteryChargingState:] (charging)
    { DNTImageSpringBoard, 0x6c10d4, { 0xf100091f, 0x540009a2, 0x9402201a, 0x34000a00, 0x959ac48b, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000961 } },
    // 0.3.5 (§8.40): the app zooms out of / back into the island (native transition).
    // -[SBFluidSwitcherViewController isJindoEnabled]
    { DNTImageSpringBoard, 0x1afcc8, { 0xa9bf7bfd, 0x910003fd, 0x9416651d, 0x340000c0, 0x95af098e, 0xf127f01f, 0x52815d88, 0xfa481004, 0x1a9f17e0 } },
    // -[SBMainSwitcherControllerCoordinator _shouldZoomFromSystemApertureForTransitionContext:]
    { DNTImageSpringBoard, 0x457c0c, { 0x9404a343, 0x37000260, 0x940bc54c, 0x34000220, 0x95a469bd, 0xf12bb01f, 0x54000060, 0xf127f01f, 0x54000181 } },
};

// SBUIIsSystemApertureEnabled +0x00...+0x3c (run 2). With the 6f18c site window (+0x40...+0x60) this
// covers everything up to its S call: the frame record is built at +0x0c/+0x10 and x29 is not
// written again before +0x50, so at 6f18c the caller's return address is one frame up. Used only by
// the diagnostic caller trace (RESEARCH.md §8.11); a mismatch disables the trace, nothing else.
static const uint32_t kDNTEnabledOffset = 0x6f13c;
static const uint32_t kDNTEnabledWords[16] = {
    0xd503237f, 0xa9bd57f6, 0xa9014ff4, 0xa9027bfd, 0x910083fd, 0x901acde8, 0xf940a500, 0x940150ea,
    0x947902a1, 0xaa0003f3, 0x94013fc7, 0x9479029e, 0xaa0003f4, 0xb01e0e82, 0x912f8042, 0x94014e72,
};

// -[SBSystemApertureStatusBarPillElementProvider init] starts 0x28 before its S call at 4fe9ec.
static const uint32_t kDNTPillInitOffset = 0x4fe9c4;

static const uint32_t kDNTPillInitWords[16] = {
    0xd503237f, 0xd10103ff, 0xa90157f6, 0xa9024ff4, 0xa9037bfd, 0x9100c3fd, 0xaa0103f4, 0xaa0003f3,
    0x940929d4, 0x340000c0, 0x95a1ce45, 0xf127f01f, 0x54000220, 0xf12bb01f, 0x540001e0, 0xf008f728,
};

static const uint32_t kDNTSensorRegionSizeWords[15] = {
    0xd503237f, 0xa9bf7bfd, 0x910003fd, 0x94794fb4, 0x9401798f, 0x7100001f, 0xb0000168, 0xfd43b100,
    0xb0000168, 0xfd43b501, 0x1e601c20, 0xb0000168, 0xfd43b901, 0xa8c17bfd, 0xd65f0fff,
};

static const uint32_t kDNTMinimumScreenEdgeInsetsWords[9] = {
    0xd503237f, 0xa9bf7bfd, 0x910003fd, 0x94017de9, 0x1e604001, 0x1e604002, 0x1e604003, 0xa8c17bfd, 0xd65f0fff,
};

// Test 29 (0.3.6 log, RESEARCH.md §8.43). -[SBUISystemApertureLayoutMetrics maximumCompactSize], the whole
// function (18 words, ends in retab): width = [self <getter>] + a constant (316.667 here), height from the
// sensor-size stub. maximumLeadingTrailingViewSize, its first 20 words (it starts right after, 72 bytes
// on): width = max(0, ([self <getter>] - <sensor width>) / 2), 77.667 here, height from the same stub.
static const uint32_t kDNTMaximumCompactSizeWords[18] = {
    0xd503237f, 0x6dbd23e9, 0xa9014ff4, 0xa9027bfd, 0x910083fd, 0xaa0003f3, 0x94794f71, 0x94017db4, 0xb0000168,
    0xfd43c501, 0x1e612808, 0xaa1303e0, 0x94017b97, 0x1e604100, 0xa9427bfd, 0xa9414ff4, 0x6cc323e9, 0xd65f0fff,
};

static const uint32_t kDNTMaximumLeadingTrailingViewSizeWords[20] = {
    0xd503237f, 0x6dbd23e9, 0xa9014ff4, 0xa9027bfd, 0x910083fd, 0xaa0003f3, 0x94019de3, 0x1e604008, 0xaa1303e0,
    0x94017b88, 0x1e603900, 0x1e6c1001, 0x1e610800, 0x2f00e401, 0x94794e03, 0x1e604008, 0xaa1303e0, 0x94017b80,
    0x1e604100, 0xa9427bfd,
};
