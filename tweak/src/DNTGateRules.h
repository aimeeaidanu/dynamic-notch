// DNTGateRules.h: the M3 gate map's pure rules (RESEARCH.md §8.35). Which code refers to a gate
// function, so the log can name the Objective-C method behind each unattributed island check. Pure C,
// no I/O: scripts/test-tweak-rules.sh checks it on the Mac.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include "DNPDecodeRules.h"

typedef enum {
    DNTRefNone,
    DNTRefCall,     // BL target
    DNTRefBranch,   // B target (a tail call)
    DNTRefAddress,  // ADRP + ADD forming target (a block's invoke, a function pointer, a block literal)
} DNTRefKind;

// Does the instruction at words[i] (address pc) refer to target? An ADRP counts when one of the next
// three instructions is ADD Xd, Xn, #imm with Xn the ADRP's register and the sum equal to target.
static inline DNTRefKind DNTCodeRefersTo(const uint32_t *words, size_t count, size_t i, uintptr_t pc,
                                         uintptr_t target) {
    uint32_t insn = words[i];
    if (DNPIsDirectCall(insn)) return DNPBranchImm26Target(insn, pc) == target ? DNTRefCall : DNTRefNone;
    if (DNPIsDirectBranch(insn)) return DNPBranchImm26Target(insn, pc) == target ? DNTRefBranch : DNTRefNone;
    if (!DNPIsAdrp(insn)) return DNTRefNone;
    uintptr_t page = (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(insn);
    if ((target & ~(uintptr_t)0xFFF) != page) return DNTRefNone;
    uint32_t reg = DNPRt(insn);
    for (size_t j = i + 1; j < count && j <= i + 3; j++) {
        uint32_t next = words[j];
        if (!DNPIsAddX(next) || DNPRn(next) != reg) continue;
        uint32_t shift = (next >> 22) & 1;
        if (page + ((uintptr_t)DNPImm12(next) << (shift ? 12 : 0)) == target) return DNTRefAddress;
    }
    return DNTRefNone;
}

// The unattributed functions that hold an island check (run 2 probe report, RESEARCH.md §7.7, §8.3):
// image 0 = SpringBoard, 1 = SpringBoardUIServices; offset of the function start; what it checks.
typedef struct {
    int image;
    uint32_t start;
    const char *checks;
} DNTGateFunction;

static const DNTGateFunction kDNTGateFunctions[] = {
    { 0, 0x70701c, "SBUIIsSystemApertureEnabled x2, called before the latch decides" },
    { 0, 0x498390, "SBUIIsSystemApertureEnabled, called before the latch decides" },
    { 0, 0x60348, "SBUIIsSystemApertureEnabled (tail call)" },
    { 0, 0x2f80f4, "SBUIIsSystemApertureEnabled" },
    { 0, 0x6d3abc, "SBUIIsSystemApertureEnabled" },
    { 0, 0x65ce4, "Jindo flag + subtype (tier B)" },
    { 0, 0x14dfcc, "Jindo flag + subtype (tier B helper)" },
    { 0, 0x1afcb4, "Jindo flag + subtype (tier B helper)" },
    { 0, 0x258104, "subtype + Jindo flag (tier B)" },
    { 0, 0x3249fc, "Jindo flag + subtype (tier B)" },
    { 0, 0x3b4e24, "Jindo flag + subtype (tier B)" },
    { 0, 0x457be0, "Jindo flag + subtype (tier B)" },
    { 0, 0x47bea4, "Jindo flag + subtype (tier B)" },
    { 0, 0x4ab174, "Jindo flag + subtype (tier B)" },
    { 0, 0x5d08f8, "Jindo flag + subtype (tier B)" },
    { 0, 0x6c1090, "Jindo flag + subtype (tier B)" },
    { 0, 0x267928, "subtype only (excluded)" },
    { 0, 0x3c0ae4, "subtype only (excluded)" },
    { 0, 0x1bae40, "Jindo flag" },
    { 0, 0x34758c, "Jindo flag" },
    { 0, 0x3485a4, "Jindo flag" },
    { 0, 0x68fcc4, "Jindo flag" },
    { 0, 0x85928, "Jindo flag" },
    { 0, 0x94ab8, "Jindo flag" },
    { 1, 0x15d94, "Jindo flag + subtype (tier B helper)" },
    { 1, 0x63858, "SBUIIsSystemApertureEnabled (clients ask through it)" },
};
enum { DNTGateFunctionCount = sizeof(kDNTGateFunctions) / sizeof(kDNTGateFunctions[0]), DNTGateRefLimit = 4 };
