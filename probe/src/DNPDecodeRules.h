// DNPDecodeRules.h: pure AArch64 decoding rules for the probe's static inspection (DNPSymbols.m).
// No Objective-C, no memory access and no logging, so scripts/test-decode-rules.sh can compile and
// check these exact rules on the Mac. Everything here only feeds report annotations, which are a
// heuristic: control flow is not followed, and the raw instruction words remain the ground truth.
#pragma once

#include <stdint.h>
#include <string.h>

static inline int64_t DNPAdrpPageOffset(uint32_t insn) {
    int64_t immlo = (insn >> 29) & 0x3, immhi = (insn >> 5) & 0x7FFFF;
    return (int64_t)((uint64_t)((immhi << 2) | immlo) << 43) >> 31;  // sext(imm21) << 12
}

static inline int DNPIsAdrp(uint32_t insn) { return (insn & 0x9F000000) == 0x90000000; }
static inline int DNPIsLdrX(uint32_t insn) { return (insn & 0xFFC00000) == 0xF9400000; }  // LDR Xt, [Xn, #imm]
static inline int DNPIsAddX(uint32_t insn) { return (insn & 0xFF800000) == 0x91000000; }  // ADD Xd, Xn, #imm{, LSL #12}
static inline int DNPIsDirectCall(uint32_t insn) { return (insn & 0xFC000000) == 0x94000000; }  // BL imm26
// BLR Xn and BLRAA/BLRAB/BLRAAZ/BLRABZ. Bits 0-4 hold Rm (or 31), not a destination register.
static inline int DNPIsIndirectCall(uint32_t insn) { return (insn & 0xFEFFF000) == 0xD63F0000; }

// Forgets every tracked register that an instruction other than ADRP / ADD (imm) / LDR Xt,[Xn,#imm]
// may write. It over-approximates (stores and compares also clear their Rt/Rd slot, and SIMD forms
// clear the X slot with the same number), which only loses annotations.
static inline void DNPForgetWrittenRegisters(uint32_t insn, uintptr_t regs[32]) {
    if (DNPIsDirectCall(insn) || DNPIsIndirectCall(insn)) {  // caller-saved registers are clobbered
        memset(regs, 0, 32 * sizeof(regs[0]));
        return;
    }
    if ((insn & 0xFFFFF01F) == 0xD503201F) {  // HINT space: only the PAC/AUT forms write a register
        uint32_t crm = (insn >> 8) & 0xF;
        if (crm == 1) regs[17] = 0;                                   // PACIA1716/PACIB1716/AUTIA1716/AUTIB1716
        else if (crm == 3 || insn == 0xD50320FF) regs[30] = 0;        // PACI*SP/PACI*Z/AUTI*SP/AUTI*Z, XPACLRI
        return;                                                       // NOP, BTI, etc. write nothing
    }
    uint32_t rt = insn & 0x1F, rn = (insn >> 5) & 0x1F, rt2 = (insn >> 10) & 0x1F, rs = (insn >> 16) & 0x1F;
    regs[rt] = 0;  // Rd/Rt of most instructions
    if ((insn & 0x3A000000) == 0x28000000) {  // load/store pair (LDP/LDNP/LDPSW/STP), every form
        regs[rt2] = 0;
        if (insn & 0x00800000) regs[rn] = 0;  // pre/post-index writes the base back
    } else if ((insn & 0x3B200400) == 0x38000400) {  // LDR/STR (immediate) pre/post-index
        regs[rn] = 0;
    } else if ((insn & 0xFF200400) == 0xF8200400) {  // LDRAA/LDRAB
        if (insn & 0x00000800) regs[rn] = 0;  // pre-indexed (writeback) form
    } else if ((insn & 0xBF800000) == 0x0C800000 || (insn & 0xBF800000) == 0x0D800000) {
        regs[rn] = 0;  // SIMD LD/ST structure, post-index
    } else if ((insn & 0x3F000000) == 0x08000000) {  // load/store exclusive, LDAR/STLR, CAS/CASP
        regs[rt2] = 0;  // LDXP/LDAXP second register
        regs[rs] = 0;   // STXR status, CAS/CASP old value
        if ((insn & 0xBFA07C00) == 0x08207C00) regs[(rs + 1) & 0x1F] = 0;  // CASP also writes Rs+1
    }
}

typedef enum { DNPNoteNone = 0, DNPNoteRef, DNPNoteLoad } DNPNote;

// Advances the ADRP page tracker over one non-B/BL-imm instruction at pc. Returns DNPNoteRef with the
// ADRP+ADD address, DNPNoteLoad with the ADRP(+ADD)+LDR slot address, or DNPNoteNone.
static inline DNPNote DNPTrackInstruction(uint32_t insn, uintptr_t pc, uintptr_t regs[32], uintptr_t *address) {
    *address = 0;
    if (DNPIsAdrp(insn)) {
        uint32_t rd = insn & 0x1F;
        if (rd != 31) regs[rd] = (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(insn);  // 31 is XZR
        return DNPNoteNone;
    }
    if (DNPIsAddX(insn)) {
        uint32_t rn = (insn >> 5) & 0x1F, rd = insn & 0x1F;
        if (!regs[rn]) {
            regs[rd] = 0;
            return DNPNoteNone;
        }
        uintptr_t imm = (insn >> 10) & 0xFFF;
        if (insn & 0x00400000) imm <<= 12;
        *address = regs[rn] + imm;
        // Keep tracking (ADRP/ADD/LDR [xd, #imm] is common), but never for SP (rd == 31).
        regs[rd] = rd == 31 ? 0 : *address;
        return DNPNoteRef;
    }
    if (DNPIsLdrX(insn)) {
        uint32_t rn = (insn >> 5) & 0x1F, rt = insn & 0x1F;
        DNPNote note = DNPNoteNone;
        if (regs[rn]) {
            *address = regs[rn] + ((insn >> 10) & 0xFFF) * 8;
            note = DNPNoteLoad;
        }
        regs[rt] = 0;
        return note;
    }
    DNPForgetWrittenRegisters(insn, regs);
    return DNPNoteNone;
}
