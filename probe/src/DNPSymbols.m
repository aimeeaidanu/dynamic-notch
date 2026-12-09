#import "DNPSymbols.h"
#import "DNPEnvironment.h"
#import "DNPLog.h"
#import <dlfcn.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <ptrauth.h>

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
};

static const unsigned kDNPMaxInstructions = 160;
// Artwork subtypes worth flagging when they appear as immediates (stock 14, 14 Pro, 14 Pro Max,
// later island devices).
static const uint32_t kDNPInterestingImmediates[] = { 2532, 2556, 2622, 2796, 2868 };

#pragma mark - Memory helpers

static BOOL DNPRead(uintptr_t address, void *buffer, size_t length) {
    if (address == 0) return NO;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)address, length,
                                         (vm_address_t)buffer, &outSize);
    return kr == KERN_SUCCESS && outSize == length;
}

// Removes the pointer-authentication signature. The key argument only matters for which bits the
// instruction strips; for user-space pointers every key strips identically.
static uintptr_t DNPStrip(uintptr_t pointer) {
    return (uintptr_t)ptrauth_strip((void *)pointer, ptrauth_key_asia);
}

static NSString *DNPSymbolize(uintptr_t address) {
    Dl_info info;
    if (address == 0 || !dladdr((const void *)address, &info)) {
        return [NSString stringWithFormat:@"0x%lx (not in any image)", (unsigned long)address];
    }
    NSString *image = info.dli_fname ? @(info.dli_fname).lastPathComponent : @"?";
    if (info.dli_sname && info.dli_saddr) {
        uintptr_t delta = address - (uintptr_t)info.dli_saddr;
        return delta ? [NSString stringWithFormat:@"%@`%s+0x%lx", image, info.dli_sname, (unsigned long)delta]
                     : [NSString stringWithFormat:@"%@`%s", image, info.dli_sname];
    }
    return [NSString stringWithFormat:@"%@+0x%lx", image, (unsigned long)(address - (uintptr_t)info.dli_fbase)];
}

// YES if the address lies in an Apple image (see DNPIsAppleImage). Tweaks on this rootless target
// load from /var/jb (or its /private/preboot realpath); ElleKit trampolines live in anonymous
// memory. Neither matches.
static BOOL DNPIsSystemAddress(uintptr_t address) {
    Dl_info info;
    if (address == 0 || !dladdr((const void *)address, &info)) return NO;
    return DNPIsAppleImage(info.dli_fname, (const struct mach_header *)info.dli_fbase);
}

// Whitespace-free token "<image>_<offset>" that is stable across boots (the slide applies to the
// whole image) and safe for disasm-words.sh. Falls back to "anon_<address>".
static NSString *DNPImageOffsetToken(uintptr_t address) {
    Dl_info info;
    if (address && dladdr((const void *)address, &info) && info.dli_fname && info.dli_fbase) {
        NSString *image = [@(info.dli_fname).lastPathComponent stringByReplacingOccurrencesOfString:@" "
                                                                                          withString:@"_"];
        return [NSString stringWithFormat:@"%@_%lx", image, (unsigned long)(address - (uintptr_t)info.dli_fbase)];
    }
    return [NSString stringWithFormat:@"anon_%lx", (unsigned long)address];
}

static NSString *DNPReadPrintableCString(uintptr_t address, size_t maxLength) {
    char buffer[129] = {0};
    size_t length = MIN(maxLength, sizeof(buffer) - 1);
    if (!DNPRead(address, buffer, length)) return nil;
    size_t i = 0;
    for (; i < length && buffer[i]; i++) {
        if (buffer[i] < 0x20 || buffer[i] > 0x7e) return nil;
    }
    if (i < 3) return nil;
    buffer[i] = 0;
    return @(buffer);
}

// Constant CFString layout on arm64: isa, info, const char *ptr, long length.
static NSString *DNPReadConstantCFString(uintptr_t address) {
    uint64_t words[4];
    if (!DNPRead(address, words, sizeof(words))) return nil;
    uint32_t info = (uint32_t)words[1];
    if (info != 0x7c8) return nil;  // ASCII/8-bit constant strings only
    uint64_t length = words[3];
    if (length == 0 || length > 128) return nil;
    return DNPReadPrintableCString(DNPStrip((uintptr_t)words[2]), (size_t)length);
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

// Value loaded from a global slot. Values outside every image (heap singletons, counters,
// dispatch_once tokens) are not printed as addresses: small values as integers, others redacted.
static NSString *DNPDescribeLoadedValue(uint64_t raw) {
    uintptr_t value = DNPStrip((uintptr_t)raw);
    Dl_info info;
    if (value && dladdr((const void *)value, &info)) return DNPDescribeDataReference(value);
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

#pragma mark - Decoding helpers (AArch64)

static int64_t DNPAdrpPageOffset(uint32_t insn) {
    int64_t immlo = (insn >> 29) & 0x3, immhi = (insn >> 5) & 0x7FFFF;
    return (int64_t)((uint64_t)((immhi << 2) | immlo) << 43) >> 31;  // sext(imm21) << 12
}

static BOOL DNPIsAdrp(uint32_t insn) { return (insn & 0x9F000000) == 0x90000000; }
static BOOL DNPIsLdrX(uint32_t insn) { return (insn & 0xFFC00000) == 0xF9400000; }  // LDR Xt, [Xn, #imm]
static BOOL DNPIsAddX(uint32_t insn) { return (insn & 0xFF800000) == 0x91000000; }  // ADD Xd, Xn, #imm{, LSL #12}
static BOOL DNPIsRet(uint32_t insn) { return insn == 0xD65F03C0 || insn == 0xD65F0BFF || insn == 0xD65F0FFF; }
static BOOL DNPIsIndirectBranch(uint32_t insn) {
    return (insn & 0xFFFFFC1F) == 0xD61F0000 ||  // BR Xn
           (insn & 0xFEFFF800) == 0xD61F0800;    // BRAA/BRAB/BRAAZ/BRABZ
}

// Resolve a branch target that is an auth/plain stub (ADRP xN; LDR xM,[xN] | ADD xN; LDR xM,[xN];
// then BR/BRAA) to the symbol its pointer slot holds. Anything else returns nil.
static NSString *DNPResolveStub(uintptr_t target) {
    uint32_t insn[4];
    if (!DNPRead(target, insn, sizeof(insn)) || !DNPIsAdrp(insn[0])) return nil;
    uint32_t rd = insn[0] & 0x1F;
    uintptr_t base = (target & ~(uintptr_t)0xFFF) + DNPAdrpPageOffset(insn[0]);
    uintptr_t slot = 0;
    if (DNPIsLdrX(insn[1]) && ((insn[1] >> 5) & 0x1F) == rd && DNPIsIndirectBranch(insn[2])) {
        slot = base + ((insn[1] >> 10) & 0xFFF) * 8;
    } else if (DNPIsAddX(insn[1]) && !(insn[1] & 0x00400000) && ((insn[1] >> 5) & 0x1F) == rd &&
               DNPIsLdrX(insn[2]) && ((insn[2] >> 5) & 0x1F) == (insn[1] & 0x1F) &&
               DNPIsIndirectBranch(insn[3])) {
        slot = base + ((insn[1] >> 10) & 0xFFF) + ((insn[2] >> 10) & 0xFFF) * 8;
    } else {
        return nil;
    }
    uint64_t pointer = 0;
    if (!DNPRead(slot, &pointer, sizeof(pointer)) || pointer == 0) return nil;
    return DNPSymbolize(DNPStrip((uintptr_t)pointer));
}

// Target of a PC-relative conditional or unconditional branch, or 0.
static uintptr_t DNPLocalBranchTarget(uint32_t insn, uintptr_t pc) {
    if ((insn & 0xFF000010) == 0x54000000 || (insn & 0x7E000000) == 0x34000000) {  // B.cond, CBZ/CBNZ
        int64_t offset = (int64_t)((uint64_t)((insn >> 5) & 0x7FFFF) << 45) >> 43;
        return pc + offset;
    }
    if ((insn & 0x7E000000) == 0x36000000) {  // TBZ/TBNZ
        int64_t offset = (int64_t)((uint64_t)((insn >> 5) & 0x3FFF) << 50) >> 48;
        return pc + offset;
    }
    if ((insn & 0xFC000000) == 0x14000000) {  // B
        int64_t offset = (int64_t)((uint64_t)(insn & 0x03FFFFFF) << 38) >> 36;
        return pc + offset;
    }
    return 0;
}

static BOOL DNPIsInterestingImmediate(uint32_t value) {
    for (size_t i = 0; i < sizeof(kDNPInterestingImmediates) / sizeof(kDNPInterestingImmediates[0]); i++) {
        if (kDNPInterestingImmediates[i] == value) return YES;
    }
    return NO;
}

#pragma mark - Function inspection

// Reads instructions until the function plausibly ends: a RET / indirect branch / tail-call B that
// lies past every forward branch target seen so far. Capped at kDNPMaxInstructions.
static unsigned DNPReadFunction(uintptr_t start, uint32_t *code) {
    uintptr_t end = start + kDNPMaxInstructions * 4;
    uintptr_t furthest = start;
    unsigned count = 0;
    while (count < kDNPMaxInstructions) {
        uintptr_t pc = start + count * 4;
        if (!DNPRead(pc, &code[count], 4)) break;
        uint32_t insn = code[count++];
        uintptr_t target = DNPLocalBranchTarget(insn, pc);
        BOOL isB = (insn & 0xFC000000) == 0x14000000;
        BOOL localTarget = target > pc && target < end;
        if (localTarget && target > furthest) furthest = target;
        BOOL terminator = DNPIsRet(insn) || DNPIsIndirectBranch(insn) || (isB && !localTarget);
        if (terminator && pc + 4 > furthest) break;
    }
    return count;
}

static void DNPInspectFunction(NSString *label, uintptr_t start, unsigned depth);

// Flags code another tweak may have replaced, so contaminated evidence is visible in the report:
//   [FOREIGN] the function/IMP itself lies outside Apple images (e.g. a swizzled method);
//   [HOOKED?] one of the first four instructions branches to non-Apple code: B imm26, or BR/BRAA*
//             through a register loaded by LDR (literal), ADRP+ADD or ADRP+LDR (inline patch).
// The status line names only the Apple symbol (public); the foreign target is logged privately.
// Heuristic: it reads memory only and can miss other patch shapes.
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
        if ((insn & 0xFC000000) == 0x14000000) {  // B imm26
            target = DNPLocalBranchTarget(insn, pc);
        } else if ((insn & 0xFF000000) == 0x58000000) {  // LDR Xt, literal
            int64_t offset = (int64_t)((uint64_t)((insn >> 5) & 0x7FFFF) << 45) >> 43;
            uint64_t value = 0;
            regs[insn & 0x1F] = DNPRead(pc + offset, &value, sizeof(value)) ? DNPStrip((uintptr_t)value) : 0;
        } else if (DNPIsAdrp(insn)) {
            regs[insn & 0x1F] = (pc & ~(uintptr_t)0xFFF) + DNPAdrpPageOffset(insn);
        } else if (DNPIsAddX(insn) && !(insn & 0x00400000)) {
            uint32_t rn = (insn >> 5) & 0x1F, rd = insn & 0x1F;
            uintptr_t value = regs[rn] ? regs[rn] + ((insn >> 10) & 0xFFF) : 0;
            if (rd != 31) regs[rd] = value;
        } else if (DNPIsLdrX(insn)) {
            uint32_t rn = (insn >> 5) & 0x1F;
            uint64_t value = 0;
            BOOL ok = regs[rn] && DNPRead(regs[rn] + ((insn >> 10) & 0xFFF) * 8, &value, sizeof(value));
            regs[insn & 0x1F] = ok ? DNPStrip((uintptr_t)value) : 0;
        } else if (DNPIsIndirectBranch(insn)) {
            target = regs[(insn >> 5) & 0x1F];
        } else {
            if ((insn & 0x1F) != 31) regs[insn & 0x1F] = 0;
        }
        if (target && !DNPIsSystemAddress(target)) {
            DNPLogStatus(@"[HOOKED?] %@ branches to non-Apple code at +0x%x", label, i * 4);
            DNPLog(@"   hook target %@", DNPSymbolize(target));
            return;
        }
        if (target) return;  // control leaves the prologue into Apple code
    }
}

static void DNPDecode(const uint32_t *code, unsigned count, uintptr_t start, unsigned depth) {
    uintptr_t adrp[32] = {0};  // index 31 (SP/XZR) is never set by ADRP but kept for bounds
    NSMutableArray<NSNumber *> *blocks = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) {
        uint32_t insn = code[i];
        uintptr_t pc = start + i * 4;
        if ((insn & 0x7C000000) == 0x14000000) {  // B / BL imm26
            uintptr_t target = DNPLocalBranchTarget(insn & 0x7FFFFFFF, pc);  // clear BL bit to reuse B decode
            BOOL isCall = (insn & 0x80000000) != 0;
            BOOL local = target >= start && target < start + count * 4;
            if (isCall || !local) {
                NSString *stub = DNPResolveStub(target);
                DNPLog(@"   +0x%03x %@ %@%@", i * 4, isCall ? @"bl" : @"b ", DNPSymbolize(target),
                       stub ? [NSString stringWithFormat:@"  -> %@", stub] : @"");
            }
            if (isCall) memset(adrp, 0, sizeof(adrp));  // caller-saved registers are clobbered
        } else if (DNPIsAdrp(insn)) {
            adrp[insn & 0x1F] = (pc & ~(uintptr_t)0xFFF) + DNPAdrpPageOffset(insn);
        } else if (DNPIsAddX(insn)) {
            uint32_t rn = (insn >> 5) & 0x1F, rd = insn & 0x1F;
            if (adrp[rn]) {
                uintptr_t imm = (insn >> 10) & 0xFFF;
                if (insn & 0x00400000) imm <<= 12;
                uintptr_t address = adrp[rn] + imm;
                DNPLog(@"   +0x%03x ref %@", i * 4, DNPDescribeDataReference(address));
                uintptr_t invoke = DNPGlobalBlockInvoke(address);
                if (invoke) [blocks addObject:@(invoke)];
                // Keep tracking (ADRP/ADD/LDR [xd, #imm] is common), but never for SP (rd == 31).
                adrp[rd] = rd == 31 ? 0 : address;
            } else {
                adrp[rd] = 0;
            }
        } else if (DNPIsLdrX(insn)) {
            uint32_t rn = (insn >> 5) & 0x1F, rt = insn & 0x1F;
            if (adrp[rn]) {
                uintptr_t slot = adrp[rn] + ((insn >> 10) & 0xFFF) * 8;
                uint64_t value = 0;
                NSString *pointee = DNPRead(slot, &value, sizeof(value)) ? DNPDescribeLoadedValue(value)
                                                                         : @"(unreadable)";
                DNPLog(@"   +0x%03x load [%@] = %@", i * 4, DNPSymbolize(slot), pointee);
            }
            adrp[rt] = 0;
        } else if ((insn & 0x7F800000) == 0x71000000 && (insn & 0x1F) == 0x1F) {  // CMP Wn/Xn, #imm
            uint32_t imm = (insn >> 10) & 0xFFF;
            if (insn & 0x00400000) imm <<= 12;
            if (DNPIsInterestingImmediate(imm)) DNPLog(@"   +0x%03x cmp #%u  [artwork subtype]", i * 4, imm);
        } else if ((insn & 0x7F800000) == 0x52800000) {  // MOVZ Wd/Xd, #imm16{, LSL #hw}
            // Subtypes fit in 16 bits, so only the unshifted form (hw == 0) is relevant.
            uint32_t imm = (insn >> 5) & 0xFFFF;
            if (((insn >> 21) & 0x3) == 0 && DNPIsInterestingImmediate(imm)) {
                DNPLog(@"   +0x%03x mov #%u  [artwork subtype]", i * 4, imm);
            }
            adrp[insn & 0x1F] = 0;
        } else {
            // Most instructions write Rd in bits 0-4; forget any page tracked there. This can also
            // drop tracking on stores/conditional branches, which only loses annotations.
            adrp[insn & 0x1F] = 0;
            // Load/store pair (LDP/LDNP/LDPSW/STP, all index forms) also names Rt2 in bits 10-14.
            if ((insn & 0x3A000000) == 0x28000000) adrp[(insn >> 10) & 0x1F] = 0;
        }
    }
    // dispatch_once bodies are global blocks; follow them one level so the cached MobileGestalt read
    // (key, comparison constants) is visible.
    if (depth == 0) {
        for (NSNumber *invoke in blocks) {
            DNPInspectFunction(@"block invoke", (uintptr_t)invoke.unsignedLongValue, depth + 1);
        }
    }
}

static void DNPInspectFunction(NSString *label, uintptr_t start, unsigned depth) {
    uint32_t code[kDNPMaxInstructions];
    unsigned count = DNPReadFunction(start, code);
    if (depth > 0) DNPLog(@"[found] block_%@ (%@) at %@", DNPImageOffsetToken(start), label, DNPSymbolize(start));
    DNPLogDetail(@"   %u instructions read from %@", count, DNPSymbolize(start));
    // Raw words, 8 per line, for offline disassembly with scripts/disasm-words.sh.
    for (unsigned i = 0; i < count; i += 8) {
        NSMutableString *line = [NSMutableString stringWithFormat:@"   words +0x%03x:", i * 4];
        for (unsigned j = i; j < MIN(count, i + 8); j++) [line appendFormat:@" %08x", code[j]];
        DNPLogDetail(@"%@", line);
    }
    DNPCheckForeignCode(label, code, count, start);
    DNPDecode(code, count, start, depth);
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

void DNPLogGateSymbols(void) {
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
        DNPInspectFunction(@(name), address, 0);
    }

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
        DNPInspectFunction(label, address, 0);
    }
}
