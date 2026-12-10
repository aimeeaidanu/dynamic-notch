#import "DNPSymbols.h"
#import "DNPCode.h"
#import "DNPDecodeRules.h"
#import "DNPLog.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// Candidate gate / helper C functions. Names come from the SDK TBD export lists (theos
// "iPhoneOS16.5.sdk", contents iOS 16.4 20E238). Signatures are unknown until verified from these
// dumps. None of them is called here (DNPEnvironment separately calls MGCopyAnswer read-only).
// If another tweak hooked one of them, the dump shows its trampoline; DNPSymbolize reveals that.
static const char *const kDNPGateSymbols[] = {
    "SBEnableJindo",                    // SpringBoard.framework
    "SBSEnableJindo",                   // SpringBoardServices
    "SBSIsSystemApertureAvailable",     // SpringBoardServices
    "SBUIIsSystemApertureEnabled",      // SpringBoardUIServices
    "SBFEffectiveArtworkSubtype",       // SpringBoardFoundation
    "SBFEffectiveHomeButtonType",       // SpringBoardFoundation
    "SBFEffectiveDeviceClass",          // SpringBoardFoundation
    "SBFEffectiveDisplayCornerRadius",  // SpringBoardFoundation
    "SBHScreenTypeForCurrentDevice",    // SpringBoardHome: screen-type lookup behind the exclusion shape
    "SBCreateSystemApertureMagiciansView",
    "SBSAIsCustomLayout",
    "MGGetSInt32Answer",
    "MGGetBoolAnswer",
};

// Objective-C methods whose bodies show which gate they consult. The IMP is obtained from the
// method list (no messaging); only its instructions are read.
typedef struct {
    const char *className;
    const char *selector;
    BOOL isClassMethod;
} DNPMethodRef;

static const DNPMethodRef kDNPGateMethods[] = {
    { "SBSystemApertureController", "initWithWindowScene:", NO },
    { "SBSystemApertureController", "createHighLevelSystemApertureWindowWithWindowScene:", NO },
    { "SBSystemApertureController", "createHighLevelWindowSceneWithDisplayConfiguration:", NO },
    { "SBSystemApertureController", "defaultIslandFrameInCoordinateSpace:", NO },
    { "SBSystemApertureViewController", "minimumSensorRegionFrame", NO },
    { "SBUISystemApertureLayoutMetrics", "sensorRegionSize", NO },
    { "SBUISystemApertureLayoutMetrics", "_minimumScreenEdgeInset", NO },
    { "SBUISystemApertureLayoutMetrics", "interSensorRegionInWindowSpace", NO },
    { "UISDisplaySingleRectShape", "sb_thisDeviceDisplayShape", YES },
    { "UISDisplayContext", "sb_embeddedDisplayDefaultContext", YES },
    { "SBSystemApertureStatusBarPillElementProvider", "init", NO },
    // 0.0.3 (RESEARCH.md §6.7 item 5): who creates the controller and the pill provider.
    { "SpringBoard", "systemApertureControllerForMainDisplay", NO },
    { "SBEmbeddedDisplayWindowSceneDelegate", "_configureForConnectingWindowScene:windowSceneContext:", NO },
    { "SBSystemApertureController", "_configureBacklightEnvironmentSceneProviderIfNecessary", NO },
    { "SBSystemApertureController", "_configureLegacyStatusBarPillElementProviderIfNecessary", NO },
    { "SBSystemApertureController", "_configureNoticeManagerIfNecessary", NO },
    { "SBSystemApertureController", "createSuperHighLevelCurtainWindowSceneWithDisplayConfiguration:", NO },
    { "SBSystemApertureController", "createSuperHighLevelCurtainWithWindowScene:", NO },
    { "SBSystemApertureController",
      "_createHighLevelSystemApertureSceneWithIdentifier:sceneSpecificiation:displayConfiguration:atLevel:", NO },
    // 0.0.3 (§6.7 item 6): layout constants and the artwork-subtype source.
    { "SBUISystemApertureLayoutMetrics", "minimumScreenEdgeInsets", NO },
    { "SBUISystemApertureLayoutMetrics", "_inertSize", NO },
    { "SBUISystemApertureLayoutMetrics", "sharedInstanceForEmbeddedDisplay", YES },
    { "UIScreen", "_artworkSubtype", NO },
};

static const unsigned kDNPMaxInstructions = 512;  // 2 KiB stack buffer per dump
static const unsigned kDNPReadChunkWords = 64;
static const unsigned kDNPMaxBlocksPerFunction = 8;
// Artwork subtypes worth flagging when they appear as immediates (stock 14, 14 Pro, 14 Pro Max,
// later island devices).
static const uint32_t kDNPInterestingImmediates[] = { 2532, 2556, 2622, 2796, 2868 };

static unsigned sTruncatedDumps;
static NSMutableSet<NSNumber *> *sLoggedStubs;  // out-of-image branch targets already logged this run
static NSMutableDictionary<NSNumber *, NSString *> *sBranchSuffixes;  // DNPDescribeBranchTarget, per target

#pragma mark - Data description

static NSString *DNPReadPrintableCString(uintptr_t address, size_t maxLength) {
    NSString *string = DNPReadCString(address, maxLength);
    return string.length >= 3 ? string : nil;
}

// Constant CFString layout on arm64: isa, info, const char *ptr, long length.
static NSString *DNPReadConstantCFString(uintptr_t address) {
    uint64_t words[4];
    if (!DNPRead(address, words, sizeof(words))) return nil;
    uint32_t info = (uint32_t)words[1];
    if (info != 0x7c8) return nil;  // ASCII/8-bit constant strings only
    uint64_t length = words[3];
    if (length == 0 || length > 128) return nil;
    return DNPReadPrintableCString(DNPStrip((uintptr_t)words[2]), (size_t)length + 1);  // + terminator
}

// Global block literal layout: isa (&_NSConcreteGlobalBlock), int flags, int reserved, invoke, ...
// Returns the stripped invoke pointer, or 0 if `address` is not a global block.
static uintptr_t DNPGlobalBlockInvoke(uintptr_t address) {
    static uintptr_t globalBlockClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        globalBlockClass = DNPStrip((uintptr_t)dlsym(RTLD_DEFAULT, "_NSConcreteGlobalBlock"));
    });
    uint64_t words[3];
    if (!globalBlockClass || !DNPRead(address, words, sizeof(words))) return 0;
    if (DNPStrip((uintptr_t)words[0]) != globalBlockClass) return 0;
    if (!((uint32_t)words[1] & (1u << 28))) return 0;  // BLOCK_IS_GLOBAL
    return DNPStrip((uintptr_t)words[2]);
}

static NSString *DNPDescribeDataReference(uintptr_t address);

// Value loaded from a global slot. -1 is a completed dispatch_once predicate. Values outside every
// image (heap singletons, counters) are not printed as addresses: small values as integers, others
// redacted.
static NSString *DNPDescribeLoadedValue(uint64_t raw) {
    if (raw == UINT64_MAX) return @"#-1 (once: done)";
    uintptr_t value = DNPStrip((uintptr_t)raw);
    Dl_info info;
    if (value && DNPDladdr(value, &info)) return DNPDescribeDataReference(value);
    if (raw <= 0xFFFFFFFFull) return [NSString stringWithFormat:@"#%llu", (unsigned long long)raw];
    return @"<non-image value>";
}

static NSString *DNPDescribeDataReference(uintptr_t address) {
    NSString *cfString = DNPReadConstantCFString(address);
    if (cfString) return [NSString stringWithFormat:@"CFSTR(\"%@\")", cfString];
    if (DNPGlobalBlockInvoke(address)) return [NSString stringWithFormat:@"global block %@", DNPSymbolize(address)];
    NSString *cString = DNPReadPrintableCString(address, 128);
    if (cString) return [NSString stringWithFormat:@"\"%@\"", cString];
    return DNPSymbolize(address);
}

#pragma mark - Branch targets

// Logs the first four words of an out-of-image branch target once per run, so the stub shape can
// be decoded on the Mac even when DNPDecodeStub does not know it. The absolute address is allowed:
// it lies outside every image (DEVICE_TESTING.md §4.1).
static void DNPLogStubOnce(uintptr_t target, DNPStubKind kind, uintptr_t resolved) {
    NSNumber *key = @(target);
    if ([sLoggedStubs containsObject:key]) return;
    [sLoggedStubs addObject:key];
    uint32_t w[4] = {0};
    NSString *words = DNPRead(target, w, sizeof(w))
                          ? [NSString stringWithFormat:@"%08x %08x %08x %08x", w[0], w[1], w[2], w[3]]
                          : @"(unreadable)";
    int known = DNPKnownIndexOf(resolved);
    DNPLog(@"   [stub] 0x%lx inSharedCache=%d shape=%s words: %@%@%@", (unsigned long)target,
           DNPInSharedCache(target), DNPStubKindName(kind), words,
           resolved ? [NSString stringWithFormat:@" -> %@", DNPSymbolize(resolved)] : @" -> (unresolved)",
           known >= 0 ? [NSString stringWithFormat:@" [= %s]", DNPKnownName((DNPKnown)known)] : @"");
}

// Logs up to eight words of an __objc_stubs entry that DNPDecodeObjcStub did not decode (RESEARCH.md
// §6.7 item 1: "otherwise log the words once"), clamped to the section end, so the decoder can be
// extended offline. The entry is named by image and offset only.
static void DNPLogUndecodedObjcStub(uintptr_t target) {
    uintptr_t start = 0, end = 0;
    uint32_t w[8] = {0};
    size_t count = 0;
    if (DNPObjcStubsRangeForAddress(target, &start, &end) && target >= start && target < end) {
        count = MIN((size_t)8, (size_t)(end - target) / 4);
        if (count && !DNPRead(target, w, count * 4)) count = 0;
    }
    NSMutableString *words = [NSMutableString string];
    for (size_t i = 0; i < count; i++) [words appendFormat:@" %08x", w[i]];
    DNPLog(@"   [objc-stub] %@ undecoded, words:%@", DNPSymbolize(target), count ? words : @" (unreadable)");
}

// Suffix for a B/BL line: the objc_msgSend$<sel> of an __objc_stubs target, or the symbol behind an
// import/branch stub. Ordinary functions (inside their image's __text) get no suffix. Memoized per
// target for the gate-symbols section, so a target that many dumps branch to is resolved once.
static NSString *DNPDescribeBranchTargetUncached(uintptr_t target) {
    BOOL isObjcStub = NO;
    NSString *selector = DNPObjcStubSelector(target, &isObjcStub);
    if (isObjcStub) {
        if (selector) return [NSString stringWithFormat:@"  -> objc_msgSend$%@", selector];
        DNPLogUndecodedObjcStub(target);
        return @"  -> (undecoded objc stub)";
    }
    if (DNPInImageText(target)) return @"";
    DNPStubKind kind = DNPStubNone;
    uintptr_t resolved = DNPResolveStubTarget(target, &kind);
    Dl_info info;
    if (!DNPDladdr(target, &info)) DNPLogStubOnce(target, kind, resolved);
    if (!resolved) return @"";
    int known = DNPKnownIndexOf(resolved);
    return [NSString stringWithFormat:@"  -> %@%@", DNPSymbolize(resolved),
            known >= 0 ? [NSString stringWithFormat:@" [= %s]", DNPKnownName((DNPKnown)known)] : @""];
}

static NSString *DNPDescribeBranchTarget(uintptr_t target) {
    NSNumber *key = @(target);
    NSString *suffix = sBranchSuffixes[key];
    if (!suffix) {
        suffix = DNPDescribeBranchTargetUncached(target);
        sBranchSuffixes[key] = suffix;
    }
    return suffix;
}

static BOOL DNPIsInterestingImmediate(uint32_t value) {
    for (size_t i = 0; i < sizeof(kDNPInterestingImmediates) / sizeof(kDNPInterestingImmediates[0]); i++) {
        if (kDNPInterestingImmediates[i] == value) return YES;
    }
    return NO;
}

#pragma mark - Function inspection

// Reads instructions until the function plausibly ends: a RET / indirect branch / tail-call B that
// lies past every forward branch target seen so far. Reads in 64-word chunks, falling back to single
// words where a chunk read fails. Stops at kDNPMaxInstructions and then sets *truncated.
static unsigned DNPReadFunction(uintptr_t start, uint32_t *code, BOOL *truncated) {
    uintptr_t end = start + kDNPMaxInstructions * 4;
    uintptr_t furthest = start;
    unsigned count = 0, available = 0;
    *truncated = NO;
    while (count < kDNPMaxInstructions) {
        uintptr_t pc = start + count * 4;
        if (count == available) {
            unsigned want = MIN(kDNPReadChunkWords, kDNPMaxInstructions - count);
            if (DNPRead(pc, &code[count], want * 4)) {
                available = count + want;
            } else if (DNPRead(pc, &code[count], 4)) {
                available = count + 1;
            } else {
                return count;  // unreadable: not a truncation by the cap
            }
        }
        uint32_t insn = code[count++];
        uintptr_t target = DNPLocalBranchTarget(insn, pc);
        BOOL localTarget = target > pc && target < end;
        if (localTarget && target > furthest) furthest = target;
        BOOL terminator = DNPIsRet(insn) || DNPIsIndirectBranch(insn) || (DNPIsDirectBranch(insn) && !localTarget);
        if (terminator && pc + 4 > furthest) return count;
    }
    *truncated = YES;
    return count;
}

static void DNPInspectFunction(NSString *label, uintptr_t start, unsigned depth, NSString *_Nullable predicate);

// Flags code another tweak may have replaced, so contaminated evidence is visible in the report:
//   [FOREIGN] the function/IMP itself lies outside Apple images (e.g. a swizzled method);
//   [HOOKED?] one of the first four instructions branches to non-Apple code: B imm26, or BR/BRAA*
//             through a register loaded by LDR (literal), ADRP+ADD or ADRP+LDR (inline patch).
// A branch target outside __text is first resolved as a stub (DNPResolveStubTarget). The branch
// counts as Apple code only if the target is in an Apple image and so is what it resolves to, or if
// the target is a shared-cache stub (inside _dyld_get_shared_cache_range) that resolves into an
// Apple image. The status line names only the Apple symbol (public); targets are logged privately.
// Heuristic: it reads memory only and can miss other patch shapes (RESEARCH.md §6.5).
static void DNPCheckForeignCode(NSString *label, const uint32_t *code, unsigned count, uintptr_t start) {
    if (!DNPIsSystemAddress(start)) {
        DNPLogStatus(@"[FOREIGN] %@ is not in an Apple image", label);
        DNPLog(@"   foreign implementation at %@", DNPSymbolize(start));
        return;
    }
    uintptr_t regs[32] = {0};
    for (unsigned i = 0; i < MIN(count, 4u); i++) {
        uint32_t insn = code[i];
        uintptr_t pc = start + i * 4;
        uintptr_t target = 0;
        if (DNPIsDirectBranch(insn)) {
            target = DNPBranchImm26Target(insn, pc);
        } else if ((insn & 0xFF000000) == 0x58000000) {  // LDR Xt, literal
            uint64_t value = 0;
            regs[DNPRt(insn)] = DNPRead(pc + (uintptr_t)DNPImm19Offset(insn), &value, sizeof(value))
                                    ? DNPStrip((uintptr_t)value)
                                    : 0;
        } else if (DNPIsAdrp(insn)) {
            regs[DNPRt(insn)] = (pc & ~(uintptr_t)0xFFF) + DNPAdrpPageOffset(insn);
        } else if (DNPIsAddX(insn) && !(insn & 0x00400000)) {
            uint32_t rn = DNPRn(insn), rd = DNPRt(insn);
            uintptr_t value = regs[rn] ? regs[rn] + DNPImm12(insn) : 0;
            if (rd != 31) regs[rd] = value;
        } else if (DNPIsLdrX(insn)) {
            uint32_t rn = DNPRn(insn);
            uint64_t value = 0;
            BOOL ok = regs[rn] && DNPRead(regs[rn] + DNPImm12(insn) * 8, &value, sizeof(value));
            regs[DNPRt(insn)] = ok ? DNPStrip((uintptr_t)value) : 0;
        } else if (DNPIsIndirectBranch(insn)) {
            target = regs[DNPRn(insn)];
        } else {
            DNPForgetWrittenRegisters(insn, regs);
        }
        if (!target) continue;
        uintptr_t resolved = DNPInImageText(target) ? 0 : DNPResolveStubTarget(target, NULL);
        uintptr_t final = resolved ? resolved : target;
        BOOL targetApple = DNPIsSystemAddress(target), finalApple = DNPIsSystemAddress(final);
        if (targetApple && finalApple) return;  // control leaves the prologue into Apple code
        if (!targetApple && finalApple && resolved && DNPInSharedCache(target)) {
            DNPLog(@"   prologue branch at +0x%x through shared-cache stub to %@", i * 4, DNPSymbolize(final));
            return;
        }
        DNPLogStatus(@"[HOOKED?] %@ branches to non-Apple code at +0x%x", label, i * 4);
        DNPLog(@"   hook target %@%@", DNPSymbolize(target),
               resolved ? [NSString stringWithFormat:@" -> %@", DNPSymbolize(resolved)] : @"");
        return;
    }
}

static void DNPLogAccess(unsigned offset, DNPNote note, uintptr_t address) {
    NSString *where = DNPSymbolize(address);
    switch (note) {
        case DNPNoteLoad:
        case DNPNoteStore: {
            uint64_t value = 0;
            NSString *current = DNPRead(address, &value, sizeof(value)) ? DNPDescribeLoadedValue(value) : @"(unreadable)";
            if (note == DNPNoteLoad) DNPLog(@"   +0x%03x load [%@] = %@", offset, where, current);
            else DNPLog(@"   +0x%03x str [%@] (current %@)", offset, where, current);
            break;
        }
        case DNPNoteLoadByte:
        case DNPNoteStoreByte: {
            uint8_t value = 0;
            NSString *current = DNPRead(address, &value, 1) ? [NSString stringWithFormat:@"#%u", value] : @"(unreadable)";
            if (note == DNPNoteLoadByte) DNPLog(@"   +0x%03x ldrb [%@] = %@", offset, where, current);
            else DNPLog(@"   +0x%03x strb [%@] (current %@)", offset, where, current);
            break;
        }
        case DNPNoteLoadSingle: {
            float value = 0;
            if (DNPRead(address, &value, sizeof(value))) DNPLog(@"   +0x%03x ldr s [%@] = %.9g", offset, where, value);
            else DNPLog(@"   +0x%03x ldr s [%@] = (unreadable)", offset, where);
            break;
        }
        case DNPNoteLoadDouble: {
            double value = 0;
            if (DNPRead(address, &value, sizeof(value))) DNPLog(@"   +0x%03x ldr d [%@] = %.17g", offset, where, value);
            else DNPLog(@"   +0x%03x ldr d [%@] = (unreadable)", offset, where);
            break;
        }
        default:
            break;
    }
}

static void DNPDecode(const uint32_t *code, unsigned count, uintptr_t start, unsigned depth) {
    uintptr_t regs[32] = {0};  // ADRP-derived addresses per register; index 31 (SP/XZR) stays 0
    uintptr_t blocks[kDNPMaxBlocksPerFunction];
    NSString *blockPredicates[kDNPMaxBlocksPerFunction];
    unsigned blockCount = 0;
    NSString *lastPredicate = nil;
    for (unsigned i = 0; i < count; i++) {
        uint32_t insn = code[i];
        uintptr_t pc = start + i * 4;
        if (DNPIsDirectBranch(insn) || DNPIsDirectCall(insn)) {
            uintptr_t target = DNPBranchImm26Target(insn, pc);
            BOOL isCall = DNPIsDirectCall(insn);
            BOOL local = target >= start && target < start + count * 4;
            if (isCall || !local) {
                DNPLog(@"   +0x%03x %@ %@%@", i * 4, isCall ? @"bl" : @"b ", DNPSymbolize(target),
                       DNPDescribeBranchTarget(target));
            }
            if (isCall) DNPForgetCallerSaved(regs);  // x19-x28 survive the call (AAPCS64)
            continue;
        }
        uint32_t imm = 0;
        if (DNPIsCmpImmediate(insn, &imm) && DNPIsInterestingImmediate(imm)) {
            DNPLog(@"   +0x%03x cmp #%u  [artwork subtype]", i * 4, imm);
        } else if (DNPIsMovzUnshifted(insn, &imm) && DNPIsInterestingImmediate(imm)) {
            DNPLog(@"   +0x%03x mov #%u  [artwork subtype]", i * 4, imm);
        }
        uintptr_t address = 0;
        DNPNote note = DNPTrackInstruction(insn, pc, regs, &address);
        if (note == DNPNoteRef) {
            DNPLog(@"   +0x%03x ref %@", i * 4, DNPDescribeDataReference(address));
            uintptr_t invoke = DNPGlobalBlockInvoke(address);
            if (invoke && blockCount < kDNPMaxBlocksPerFunction) {
                blocks[blockCount] = invoke;
                blockPredicates[blockCount++] = lastPredicate;
            }
        } else if (note != DNPNoteNone) {
            DNPLogAccess(i * 4, note, address);
            // A 64-bit load compared with -1 (CMN Xt, #1) is a dispatch_once predicate; it is shown in
            // the header of the block that the following dispatch_once runs.
            if (note == DNPNoteLoad && i + 1 < count && DNPIsCmnOne(code[i + 1], DNPRt(insn))) {
                uint64_t value = 0;
                lastPredicate = DNPRead(address, &value, sizeof(value)) ? DNPDescribeLoadedValue(value) : @"(unreadable)";
            }
        }
    }
    // dispatch_once bodies are global blocks; follow them one level so the cached MobileGestalt read
    // (key, comparison constants) is visible.
    if (depth == 0) {
        for (unsigned b = 0; b < blockCount; b++) DNPInspectFunction(@"block invoke", blocks[b], depth + 1, blockPredicates[b]);
    }
}

static void DNPInspectFunction(NSString *label, uintptr_t start, unsigned depth, NSString *predicate) {
    uint32_t code[kDNPMaxInstructions];
    BOOL truncated = NO;
    unsigned count = DNPReadFunction(start, code, &truncated);
    if (depth > 0) {
        // Keep "[found] <token>" first: disasm-words.sh keys on the second field.
        DNPLog(@"[found] block_%@ (%@%@) at %@", DNPImageOffsetToken(start), label,
               predicate ? [NSString stringWithFormat:@", predicate=%@", predicate] : @"", DNPSymbolize(start));
    }
    DNPLogDetail(@"   %u instructions read from %@", count, DNPSymbolize(start));
    if (truncated) {
        sTruncatedDumps++;
        DNPLog(@"   truncated at %u instructions (the function continues past the dump)", kDNPMaxInstructions);
    }
    // Raw words, 8 per line, for offline disassembly with scripts/disasm-words.sh.
    for (unsigned i = 0; i < count; i += 8) {
        NSMutableString *line = [NSMutableString stringWithFormat:@"   words +0x%03x:", i * 4];
        for (unsigned j = i; j < MIN(count, i + 8); j++) [line appendFormat:@" %08x", code[j]];
        DNPLogDetail(@"%@", line);
    }
    DNPCheckForeignCode(label, code, count, start);
    DNPDecode(code, count, start, depth);
}

#pragma mark - Explicit gate state

static BOOL DNPIsAdrpTo(uint32_t insn, uint32_t rd) { return (insn & 0x9F00001F) == (0x90000000u | rd); }

static uintptr_t DNPAdrpPage(uint32_t insn, uintptr_t pc) {
    return (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(insn);
}

// Fallback for RESEARCH.md §6.7 item 3: reads SBSIsSystemApertureAvailable's predicate, cached
// result byte and the once-block's `sub` static at addresses computed from the instruction words,
// but only if those words match the run-1 fingerprint exactly (offsets in the comments). Memory is
// read, nothing is called.
static void DNPLogSBSGateState(void) {
    uintptr_t fn = DNPKnownAddress(DNPKnownSBSIsSystemApertureAvailable);
    uint32_t w[16];
    if (!fn || !DNPRead(fn, w, sizeof(w))) {
        DNPLog(@"[gate-state] SBSIsSystemApertureAvailable not readable; values not read");
        return;
    }
    // +0x0c adrp x8; +0x10 ldr x8, [x8, #0x50]; +0x14 cmn x8, #1; +0x1c adrp x8; +0x20 ldrb w0, [x8, #0xfd8]
    BOOL outerOK = DNPIsAdrpTo(w[3], 8) && w[4] == 0xF9402908 && w[5] == 0xB100051F && DNPIsAdrpTo(w[7], 8) &&
                   w[8] == 0x397F6100;
    uintptr_t regs[32] = {0}, invoke = 0;
    for (unsigned i = 0; i < 16 && !invoke; i++) {
        uintptr_t address = 0;
        if (DNPTrackInstruction(w[i], fn + i * 4, regs, &address) == DNPNoteRef) invoke = DNPGlobalBlockInvoke(address);
    }
    // Block: +0x3c adrp x21; +0x6c str x8, [x21, #0x58]; +0x7c ldr x8, [x21, #0x58]; +0x90 adrp x9;
    // +0x94 strb w8, [x9, #0xfd8]
    uint32_t b[38];
    BOOL blockOK = invoke && DNPRead(invoke, b, sizeof(b)) && DNPIsAdrpTo(b[15], 21) && b[27] == 0xF9002EA8 &&
                   b[31] == 0xF9402EA8 && DNPIsAdrpTo(b[36], 9) && b[37] == 0x393F6128;
    if (!outerOK || !blockOK) {
        DNPLog(@"[gate-state] SBSIsSystemApertureAvailable fingerprint mismatch (outer=%d block=%d); values not read",
               outerOK, blockOK);
        return;
    }
    uintptr_t predicateAddress = DNPAdrpPage(w[3], fn + 0x0c) + DNPImm12(w[4]) * 8;
    uintptr_t byteAddress = DNPAdrpPage(w[7], fn + 0x1c) + DNPImm12(w[8]);
    uintptr_t byteAddressInBlock = DNPAdrpPage(b[36], invoke + 0x90) + DNPImm12(b[37]);
    uintptr_t subAddress = DNPAdrpPage(b[15], invoke + 0x3c) + DNPImm12(b[27]) * 8;
    if (byteAddress != byteAddressInBlock) {
        DNPLog(@"[gate-state] SBSIsSystemApertureAvailable result byte differs between function and block; values not read");
        return;
    }
    uint64_t predicate = 0, sub = 0;
    uint8_t cached = 0;
    if (!DNPRead(predicateAddress, &predicate, sizeof(predicate)) || !DNPRead(byteAddress, &cached, 1) ||
        !DNPRead(subAddress, &sub, sizeof(sub))) {
        DNPLog(@"[gate-state] SBSIsSystemApertureAvailable statics unreadable");
        return;
    }
    // `sub` is written only after the "SpringBoard"/"Jindo" flag call returned nonzero and the
    // MobileGestalt lookup produced a value (block +0x28 cbz w0, +0x40 cbz x0, +0x5c cbz x0).
    NSString *inference;
    if (predicate != UINT64_MAX) inference = @"undetermined (once-block has not run)";
    else if (sub != 0) inference = @"true";
    else inference = @"false (or the MobileGestalt lookup returned nothing)";
    DNPLog(@"[gate-state] SBSIsSystemApertureAvailable predicate=%@ cachedResult=#%u sub=#%lld flagInference=%@",
           DNPDescribeLoadedValue(predicate), cached, (long long)sub, inference);
    DNPLog(@"   statics: predicate %@, result %@, sub %@", DNPSymbolize(predicateAddress), DNPSymbolize(byteAddress),
           DNPSymbolize(subAddress));
}

// RESEARCH.md §6.2: a B imm26 reaches +/-128 MiB. If SBEnableJindo's whole window lies inside the
// shared cache range, its first-instruction branch cannot reach a tweak image or trampoline.
static void DNPLogReachCheck(void) {
    uintptr_t fn = DNPKnownAddress(DNPKnownSBEnableJindo);
    if (!fn) return;
    uint64_t toStart = 0, toEnd = 0;
    BOOL inCache = DNPSharedCacheDistances(fn, &toStart, &toEnd);
    const uint64_t reach = 128ull << 20;
    DNPLog(@"[reach] SBEnableJindo inSharedCache=%d bWindowInsideCache=%d (%.1f MiB after cache start, %.1f MiB "
           @"before cache end)", inCache, inCache && toStart >= reach && toEnd > reach,
           (double)toStart / (1 << 20), (double)toEnd / (1 << 20));
}

#pragma mark - Entry points

static IMP DNPFindImplementation(Class cls, SEL sel, BOOL isClassMethod) {
    Class target = isClassMethod ? object_getClass((id)cls) : cls;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);  // own methods only, no inheritance
    IMP imp = NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) {
            imp = method_getImplementation(methods[i]);
            break;
        }
    }
    free(methods);
    return imp;
}

unsigned DNPLogGateSymbols(void) {
    sTruncatedDumps = 0;
    sLoggedStubs = [NSMutableSet set];
    sBranchSuffixes = [NSMutableDictionary dictionary];
    DNPLogSection(@"Candidate gate functions (static inspection, never called)");
    for (size_t i = 0; i < sizeof(kDNPGateSymbols) / sizeof(kDNPGateSymbols[0]); i++) {
        const char *name = kDNPGateSymbols[i];
        void *symbol = dlsym(RTLD_DEFAULT, name);
        if (!symbol) {
            DNPLog(@"[MISSING] %s", name);
            continue;
        }
        uintptr_t address = DNPStrip((uintptr_t)symbol);
        DNPLog(@"[found] %s at %@", name, DNPSymbolize(address));
        DNPInspectFunction(@(name), address, 0, nil);
    }

    DNPLogSection(@"Gate state (static reads, never called)");
    for (unsigned i = 0; i < DNPKnownCount; i++) {
        uintptr_t known = DNPKnownAddress((DNPKnown)i);
        DNPLog(@"known %s: %@", DNPKnownName((DNPKnown)i), known ? DNPSymbolize(known) : @"(dlsym: not found)");
    }
    DNPLogSBSGateState();
    DNPLogReachCheck();

    DNPLogSection(@"Gate-consuming methods (static inspection, never called)");
    for (size_t i = 0; i < sizeof(kDNPGateMethods) / sizeof(kDNPGateMethods[0]); i++) {
        DNPMethodRef ref = kDNPGateMethods[i];
        NSString *label = [NSString stringWithFormat:@"%c[%s %s]", ref.isClassMethod ? '+' : '-',
                           ref.className, ref.selector];
        Class cls = objc_getClass(ref.className);
        IMP imp = cls ? DNPFindImplementation(cls, sel_registerName(ref.selector), ref.isClassMethod) : NULL;
        if (!imp) {
            DNPLog(@"[MISSING] %@", label);
            continue;
        }
        uintptr_t address = DNPStrip((uintptr_t)imp);
        // disasm-words.sh keys on "[found] <token>"; use a whitespace-free token for methods.
        DNPLog(@"[found] %c%s.%s at %@", ref.isClassMethod ? '+' : '-', ref.className, ref.selector,
               DNPSymbolize(address));
        DNPInspectFunction(label, address, 0, nil);
    }
    DNPLog(@"%u dump(s) truncated at %u instructions; %lu unique out-of-image branch targets logged",
           sTruncatedDumps, kDNPMaxInstructions, (unsigned long)sLoggedStubs.count);
    sLoggedStubs = nil;
    sBranchSuffixes = nil;
    return sTruncatedDumps;
}
