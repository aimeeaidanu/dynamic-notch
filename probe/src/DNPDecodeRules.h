// DNPDecodeRules.h: pure AArch64 decoding rules for the probe's static inspection (DNPSymbols.m,
// DNPScan.m, DNPCode.m). No Objective-C, no memory access and no logging, so
// scripts/test-decode-rules.sh can compile and check these exact rules on the Mac. Everything here
// only feeds report annotations, which are a heuristic: control flow is not followed, and the raw
// instruction words remain the ground truth.
#pragma once

#include <stdint.h>
#include <string.h>

static inline int64_t DNPAdrpPageOffset(uint32_t insn) {
    int64_t immlo = (insn >> 29) & 0x3, immhi = (insn >> 5) & 0x7FFFF;
    return (int64_t)((uint64_t)((immhi << 2) | immlo) << 43) >> 31;  // sext(imm21) << 12
}

static inline uint32_t DNPRn(uint32_t insn) { return (insn >> 5) & 0x1F; }
static inline uint32_t DNPRt(uint32_t insn) { return insn & 0x1F; }
static inline uint32_t DNPImm12(uint32_t insn) { return (insn >> 10) & 0xFFF; }

static inline int DNPIsAdrp(uint32_t insn) { return (insn & 0x9F000000) == 0x90000000; }
static inline int DNPIsLdrX(uint32_t insn) { return (insn & 0xFFC00000) == 0xF9400000; }  // LDR Xt, [Xn, #imm]
static inline int DNPIsAddX(uint32_t insn) { return (insn & 0xFF800000) == 0x91000000; }  // ADD Xd, Xn, #imm{, LSL #12}
static inline int DNPIsDirectCall(uint32_t insn) { return (insn & 0xFC000000) == 0x94000000; }  // BL imm26
static inline int DNPIsDirectBranch(uint32_t insn) { return (insn & 0xFC000000) == 0x14000000; }  // B imm26
// BLR Xn and BLRAA/BLRAB/BLRAAZ/BLRABZ. Bits 0-4 hold Rm (or 31), not a destination register.
static inline int DNPIsIndirectCall(uint32_t insn) { return (insn & 0xFEFFF000) == 0xD63F0000; }
// BR Xn and BRAA/BRAB/BRAAZ/BRABZ. The branch target register is Rn (bits 5-9).
static inline int DNPIsIndirectBranch(uint32_t insn) {
    return (insn & 0xFFFFFC1F) == 0xD61F0000 || (insn & 0xFEFFF800) == 0xD61F0800;
}
// RET Xn, RETAA, RETAB.
static inline int DNPIsRet(uint32_t insn) {
    return (insn & 0xFFFFFC1F) == 0xD65F0000 || insn == 0xD65F0BFF || insn == 0xD65F0FFF;
}

// Target of B/BL imm26 at pc.
static inline uintptr_t DNPBranchImm26Target(uint32_t insn, uintptr_t pc) {
    int64_t offset = (int64_t)((uint64_t)(insn & 0x03FFFFFF) << 38) >> 36;
    return pc + (uintptr_t)offset;
}

// Sign-extended byte offset of an imm19 field (B.cond, CBZ/CBNZ, LDR literal).
static inline int64_t DNPImm19Offset(uint32_t insn) {
    return (int64_t)((uint64_t)((insn >> 5) & 0x7FFFF) << 45) >> 43;
}

// Target of a PC-relative B.cond, CBZ/CBNZ, TBZ/TBNZ or B imm26 at pc, or 0.
static inline uintptr_t DNPLocalBranchTarget(uint32_t insn, uintptr_t pc) {
    if ((insn & 0xFF000010) == 0x54000000 || (insn & 0x7E000000) == 0x34000000) {  // B.cond, CBZ/CBNZ
        return pc + (uintptr_t)DNPImm19Offset(insn);
    }
    if ((insn & 0x7E000000) == 0x36000000) {  // TBZ/TBNZ (imm14)
        int64_t offset = (int64_t)((uint64_t)((insn >> 5) & 0x3FFF) << 50) >> 48;
        return pc + (uintptr_t)offset;
    }
    if (DNPIsDirectBranch(insn)) return DNPBranchImm26Target(insn, pc);
    return 0;
}

// CMP Wn/Xn, #imm (SUBS with Rd = ZR). Returns 1 and the (possibly shifted) immediate.
static inline int DNPIsCmpImmediate(uint32_t insn, uint32_t *imm) {
    if ((insn & 0x7F800000) != 0x71000000 || (insn & 0x1F) != 0x1F) return 0;
    *imm = DNPImm12(insn);
    if (insn & 0x00400000) *imm <<= 12;
    return 1;
}

// MOVZ Wd/Xd, #imm16 with no shift. Returns 1 and the immediate.
static inline int DNPIsMovzUnshifted(uint32_t insn, uint32_t *imm) {
    if ((insn & 0x7F800000) != 0x52800000 || ((insn >> 21) & 0x3) != 0) return 0;
    *imm = (insn >> 5) & 0xFFFF;
    return 1;
}

// CMN Xn, #1 (ADDS XZR, Xn, #1): the dispatch_once "already done" test (predicate == -1).
static inline int DNPIsCmnOne(uint32_t insn, uint32_t rn) { return insn == (0xB100041Fu | (rn << 5)); }

// Calls clobber the caller-saved registers x0-x18 and x30 (AAPCS64). x19-x29 survive a call.
static inline void DNPForgetCallerSaved(uintptr_t regs[32]) {
    for (int r = 0; r <= 18; r++) regs[r] = 0;
    regs[30] = 0;
}

// Forgets every tracked register that an instruction other than ADRP / ADD (imm) / an
// unsigned-offset LDR/STR handled by DNPTrackInstruction may write. It over-approximates (stores and
// compares also clear their Rt/Rd slot, and SIMD forms clear the X slot with the same number), which
// only loses annotations.
static inline void DNPForgetWrittenRegisters(uint32_t insn, uintptr_t regs[32]) {
    if (DNPIsDirectCall(insn) || DNPIsIndirectCall(insn)) {
        DNPForgetCallerSaved(regs);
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

typedef enum {
    DNPNoteNone = 0,
    DNPNoteRef,         // ADRP+ADD address
    DNPNoteLoad,        // LDR Xt, [page + imm]: 64-bit slot
    DNPNoteStore,       // STR Xt, [page + imm]
    DNPNoteLoadByte,    // LDRB Wt
    DNPNoteStoreByte,   // STRB Wt
    DNPNoteLoadSingle,  // LDR St (float constant)
    DNPNoteLoadDouble,  // LDR Dt (double constant)
} DNPNote;

// Unsigned-offset loads and stores whose address the tracker can annotate. Returns the note kind
// (DNPNoteNone for anything else) and the immediate scale in bytes.
static inline DNPNote DNPAccessKind(uint32_t insn, uint32_t *scale) {
    switch (insn & 0xFFC00000) {
        case 0xF9400000: *scale = 8; return DNPNoteLoad;
        case 0xF9000000: *scale = 8; return DNPNoteStore;
        case 0x39400000: *scale = 1; return DNPNoteLoadByte;
        case 0x39000000: *scale = 1; return DNPNoteStoreByte;
        case 0xBD400000: *scale = 4; return DNPNoteLoadSingle;
        case 0xFD400000: *scale = 8; return DNPNoteLoadDouble;
        default: *scale = 0; return DNPNoteNone;
    }
}

// Advances the ADRP page tracker over one non-B/BL-imm instruction at pc. Returns DNPNoteRef with the
// ADRP+ADD address, one of the access notes with the ADRP(+ADD)-based address, or DNPNoteNone.
static inline DNPNote DNPTrackInstruction(uint32_t insn, uintptr_t pc, uintptr_t regs[32], uintptr_t *address) {
    *address = 0;
    if (DNPIsAdrp(insn)) {
        uint32_t rd = insn & 0x1F;
        if (rd != 31) regs[rd] = (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(insn);  // 31 is XZR
        return DNPNoteNone;
    }
    if (DNPIsAddX(insn)) {
        uint32_t rn = DNPRn(insn), rd = DNPRt(insn);
        if (!regs[rn]) {
            regs[rd] = 0;
            return DNPNoteNone;
        }
        uintptr_t imm = DNPImm12(insn);
        if (insn & 0x00400000) imm <<= 12;
        *address = regs[rn] + imm;
        // Keep tracking (ADRP/ADD/LDR [xd, #imm] is common), but never for SP (rd == 31).
        regs[rd] = rd == 31 ? 0 : *address;
        return DNPNoteRef;
    }
    uint32_t scale = 0;
    DNPNote kind = DNPAccessKind(insn, &scale);
    if (kind != DNPNoteNone) {
        uint32_t rn = DNPRn(insn), rt = DNPRt(insn);
        DNPNote note = DNPNoteNone;
        if (regs[rn]) {
            *address = regs[rn] + (uintptr_t)DNPImm12(insn) * scale;
            note = kind;
        }
        // Integer loads write Xt/Wt. Stores only read Rt, and FP loads write a SIMD&FP register, so
        // neither changes a tracked X register. The unsigned-offset forms never write the base back.
        if (kind == DNPNoteLoad || kind == DNPNoteLoadByte) regs[rt] = 0;
        return note;
    }
    DNPForgetWrittenRegisters(insn, regs);
    return DNPNoteNone;
}

#pragma mark - Stubs

typedef enum {
    DNPStubNone = 0,
    DNPStubSlot,    // value = address of the pointer slot the stub branches through
    DNPStubDirect,  // value = branch target computed from immediates (ADRP+ADD+BR*)
    DNPStubHop,     // value = target of a leading B imm26
} DNPStubKind;

// Decodes the first four words of a branch target as an import/branch stub:
//   ADRP xN; LDR xM, [xN, #imm]; BR* xM                 -> slot
//   ADRP xN; ADD xA, xN, #imm; LDR xM, [xA, #imm]; BR* xM -> slot
//   ADRP xN; ADD xA, xN, #imm; BR* xA                   -> direct
//   LDR xN, <literal>; BR* xN                           -> slot
//   B imm26                                             -> hop
static inline DNPStubKind DNPDecodeStub(const uint32_t w[4], uintptr_t pc, uintptr_t *value) {
    *value = 0;
    if (DNPIsAdrp(w[0])) {
        uint32_t rd = DNPRt(w[0]);
        uintptr_t page = (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(w[0]);
        if (DNPIsLdrX(w[1]) && DNPRn(w[1]) == rd && DNPIsIndirectBranch(w[2]) && DNPRn(w[2]) == DNPRt(w[1])) {
            *value = page + (uintptr_t)DNPImm12(w[1]) * 8;
            return DNPStubSlot;
        }
        if (DNPIsAddX(w[1]) && !(w[1] & 0x00400000) && DNPRn(w[1]) == rd && DNPRt(w[1]) != 31) {
            uint32_t ra = DNPRt(w[1]);
            uintptr_t address = page + DNPImm12(w[1]);
            if (DNPIsLdrX(w[2]) && DNPRn(w[2]) == ra && DNPIsIndirectBranch(w[3]) && DNPRn(w[3]) == DNPRt(w[2])) {
                *value = address + (uintptr_t)DNPImm12(w[2]) * 8;
                return DNPStubSlot;
            }
            if (DNPIsIndirectBranch(w[2]) && DNPRn(w[2]) == ra) {
                *value = address;
                return DNPStubDirect;
            }
        }
        return DNPStubNone;
    }
    if ((w[0] & 0xFF000000) == 0x58000000 && DNPIsIndirectBranch(w[1]) && DNPRn(w[1]) == DNPRt(w[0])) {
        *value = pc + (uintptr_t)DNPImm19Offset(w[0]);
        return DNPStubSlot;
    }
    if (DNPIsDirectBranch(w[0])) {
        *value = DNPBranchImm26Target(w[0], pc);
        return DNPStubHop;
    }
    return DNPStubNone;
}

typedef enum {
    DNPSelectorNone = 0,
    DNPSelectorRef,     // value = __objc_selrefs slot holding the selector pointer
    DNPSelectorString,  // value = the selector's C string
} DNPSelectorKind;

// Decodes an objc_msgSend$<sel> stub from __objc_stubs (up to eight words at pc):
//   ADRP x1; LDR x1, [x1, #imm]; ...; BR*/B   -> selector reference slot
//   ADRP x1; ADD x1, x1, #imm; ...; BR*/B     -> selector C string
static inline DNPSelectorKind DNPDecodeObjcStub(const uint32_t w[8], uintptr_t pc, uintptr_t *value) {
    *value = 0;
    if (!DNPIsAdrp(w[0]) || DNPRt(w[0]) != 1) return DNPSelectorNone;
    uintptr_t page = (pc & ~(uintptr_t)0xFFF) + (uintptr_t)DNPAdrpPageOffset(w[0]);
    DNPSelectorKind kind;
    uintptr_t address;
    if (DNPIsLdrX(w[1]) && DNPRn(w[1]) == 1 && DNPRt(w[1]) == 1) {
        kind = DNPSelectorRef;
        address = page + (uintptr_t)DNPImm12(w[1]) * 8;
    } else if (DNPIsAddX(w[1]) && !(w[1] & 0x00400000) && DNPRn(w[1]) == 1 && DNPRt(w[1]) == 1) {
        kind = DNPSelectorString;
        address = page + DNPImm12(w[1]);
    } else {
        return DNPSelectorNone;
    }
    for (int i = 2; i < 8; i++) {
        if (DNPIsIndirectBranch(w[i]) || DNPIsDirectBranch(w[i])) {
            *value = address;
            return kind;
        }
    }
    return DNPSelectorNone;
}
