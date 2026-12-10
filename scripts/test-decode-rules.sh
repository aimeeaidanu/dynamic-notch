#!/bin/sh
# Focused check of the probe's AArch64 decoding rules (probe/src/DNPDecodeRules.h): the register
# tracker behind the ref/load/store annotations, the import/branch stub decoder and the
# objc_msgSend$<sel> stub decoder. Each case is assembled with the CLT clang for arm64e, then fed
# through the exact header the probe compiles, on the Mac. Nothing is installed and no device is
# touched. Usage: scripts/test-decode-rules.sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-decode.XXXXXX")
trap 'rm -rf "$work"' EXIT

cat > "$work/harness.c" <<'HARNESS'
#include <stdio.h>
#include <stdlib.h>
#include "DNPDecodeRules.h"
// argv: mode, then instruction words in hex; the first word is at pc 0x100000000.
//   track: annotations as "ref@i load@i ..." (indexed from 0), or "-".
//   stub:  DNPDecodeStub result as "slot:+0xN", "direct:+0xN" or "hop:+0xN" (N relative to pc), or "-".
//   objc:  DNPDecodeObjcStub result as "selref:+0xN" or "selstr:+0xN", or "-".
//   insn:  predicates matching the first word: "cmp#N", "movz#N", "cmn1", "ret", "local:+0xN", or "-".
// Offsets relative to pc are signed ("+0xN" or "-0xN").
static const char *const kNotes[] = { "-", "ref", "load", "store", "loadb", "storeb", "loads", "loadd" };
static void print_offset(const char *kind, uintptr_t value, uintptr_t pc) {
    if (value >= pc) printf("%s:+0x%lx", kind, (unsigned long)(value - pc));
    else printf("%s:-0x%lx", kind, (unsigned long)(pc - value));
}
int main(int argc, char **argv) {
    const uintptr_t pc = 0x100000000;
    if (argc < 2) return 2;
    if (strcmp(argv[1], "insn") == 0) {
        if (argc < 3) return 2;
        uint32_t insn = (uint32_t)strtoul(argv[2], NULL, 16), imm = 0;
        int printed = 0;
        if (DNPIsCmpImmediate(insn, &imm)) printf("%scmp#%u", printed++ ? " " : "", imm);
        if (DNPIsMovzUnshifted(insn, &imm)) printf("%smovz#%u", printed++ ? " " : "", imm);
        if (DNPIsCmnOne(insn, DNPRn(insn))) printf("%scmn1", printed++ ? " " : "");
        if (DNPIsRet(insn)) printf("%sret", printed++ ? " " : "");
        uintptr_t local = DNPLocalBranchTarget(insn, pc);
        if (local) {
            if (printed++) printf(" ");
            print_offset("local", local, pc);
        }
        printf("%s\n", printed ? "" : "-");
        return 0;
    }
    if (strcmp(argv[1], "track") == 0) {
        uintptr_t regs[32] = {0};
        int printed = 0;
        for (int i = 2; i < argc; i++) {
            uintptr_t address = 0;
            uint32_t insn = (uint32_t)strtoul(argv[i], NULL, 16);
            DNPNote note = DNPTrackInstruction(insn, pc + (uintptr_t)(i - 2) * 4, regs, &address);
            if (note != DNPNoteNone) printf("%s%s@%d", printed++ ? " " : "", kNotes[note], i - 2);
        }
        printf("%s\n", printed ? "" : "-");
        return 0;
    }
    uint32_t w[8] = {0};
    for (int i = 2; i < argc && i < 10; i++) w[i - 2] = (uint32_t)strtoul(argv[i], NULL, 16);
    uintptr_t value = 0;
    const char *kind = "-";
    if (strcmp(argv[1], "stub") == 0) {
        DNPStubKind k = DNPDecodeStub(w, pc, &value);
        kind = k == DNPStubSlot ? "slot" : k == DNPStubDirect ? "direct" : k == DNPStubHop ? "hop" : "-";
    } else if (strcmp(argv[1], "objc") == 0) {
        DNPSelectorKind k = DNPDecodeObjcStub(w, pc, &value);
        kind = k == DNPSelectorRef ? "selref" : k == DNPSelectorString ? "selstr" : "-";
    } else {
        return 2;
    }
    if (strcmp(kind, "-") == 0) printf("-\n");
    else {
        print_offset(kind, value, pc);
        printf("\n");
    }
    return 0;
}
HARNESS
clang -std=c11 -Wall -Wextra -Werror -I"$root/probe/src" "$work/harness.c" -o "$work/harness"

pass=0 fail=0
# run MODE NAME EXPECTED ASM...   (one instruction per argument)
run() {
    mode=$1 name=$2 expected=$3; shift 3
    printf '%s\n' "$@" > "$work/case.s"
    if ! clang -c -target arm64e-apple-ios16.4 "$work/case.s" -o "$work/case.o" 2>"$work/err"; then
        echo "[FAIL] $name: does not assemble"; sed 's/^/  | /' "$work/err"; fail=$((fail + 1)); return
    fi
    words=$(otool -t "$work/case.o" | awk '/^0/ { $1 = ""; print }' | tr -s ' \t' '\n' | grep . | tr '\n' ' ')
    got=$("$work/harness" "$mode" $words)
    if [ "$got" = "$expected" ]; then
        echo "[ok]   $name: $got"; pass=$((pass + 1))
    else
        echo "[FAIL] $name: expected '$expected', got '$got' (words: $words)"; fail=$((fail + 1))
    fi
}
check() { run track "$@"; }
check_stub() { run stub "$@"; }
check_objc() { run objc "$@"; }
check_insn() { run insn "$@"; }

P='adrp x0, 0x3000'  # page 3 pages after the first instruction
# Baseline: the tracker still annotates ADRP+ADD and ADRP+ADD+LDR, and keeps unrelated registers.
check "adrp+add+ldr"            "ref@1 load@2" "$P" 'add x0, x0, #8' 'ldr x1, [x0, #16]'
check "unrelated write keeps x0" "ref@2"       "$P" 'mov x9, x10' 'add x1, x0, #8'
check "ldr offset keeps base"   "load@1 ref@2" 'adrp x8, 0x3000' 'ldr x9, [x8, #8]' 'add x0, x8, #4'
check "ldp offset keeps base"   "ref@2"        'adrp x8, 0x3000' 'ldp x9, x10, [x8, #16]' 'add x0, x8, #4'
# Calls clobber every caller-saved register (x0 is the return value afterwards).
check "bl"                      "ref@1"        "$P" 'add x0, x0, #8' 'bl 8' 'ldr x1, [x0, #8]'
check "blr (x1 argument)"       "ref@1"        'adrp x1, 0x3000' 'add x1, x1, #8' 'blr x8' 'ldr x2, [x1, #8]'
check "blraa"                   "ref@1"        "$P" 'add x0, x0, #8' 'blraa x8, x17' 'ldr x1, [x0, #8]'
check "blrab"                   "ref@1"        "$P" 'add x0, x0, #8' 'blrab x8, x17' 'ldr x1, [x0, #8]'
check "blraaz"                  "ref@1"        "$P" 'add x0, x0, #8' 'blraaz x8' 'ldr x1, [x0, #8]'
check "blrabz"                  "ref@1"        "$P" 'add x0, x0, #8' 'blrabz x8' 'ldr x1, [x0, #8]'
# Writeback addressing changes the base register.
check "ldr pre-index"           "-"            'adrp x8, 0x3000' 'ldr x9, [x8, #8]!' 'add x0, x8, #4'
check "ldr post-index"          "-"            'adrp x8, 0x3000' 'ldr x9, [x8], #8' 'add x0, x8, #4'
check "str pre-index"           "-"            'adrp x8, 0x3000' 'str x9, [x8, #8]!' 'add x0, x8, #4'
check "ldrb pre-index"          "-"            'adrp x8, 0x3000' 'ldrb w9, [x8, #1]!' 'add x0, x8, #4'
check "ldp pre-index"           "-"            'adrp x8, 0x3000' 'ldp x9, x10, [x8, #16]!' 'add x0, x8, #4'
check "ldp post-index"          "-"            'adrp x8, 0x3000' 'ldp x9, x10, [x8], #16' 'add x0, x8, #4'
check "stp pre-index"           "-"            'adrp x8, 0x3000' 'stp x9, x10, [x8, #-16]!' 'add x0, x8, #4'
check "ldraa pre-index"         "-"            'adrp x8, 0x3000' 'ldraa x9, [x8, #8]!' 'add x0, x8, #4'
check "ldraa offset keeps base" "ref@2"        'adrp x8, 0x3000' 'ldraa x9, [x8, #8]' 'add x0, x8, #4'
check "ld1 post-index"          "-"            'adrp x8, 0x3000' 'ld1 {v0.16b}, [x8], #16' 'add x0, x8, #4'
# Paired destination registers.
check "ldp second register"     "-"            'adrp x9, 0x3000' 'ldp x8, x9, [sp]' 'add x0, x9, #8'
check "ldnp second register"    "-"            'adrp x9, 0x3000' 'ldnp x8, x9, [sp]' 'add x0, x9, #8'
check "ldpsw second register"   "-"            'adrp x9, 0x3000' 'ldpsw x8, x9, [x1]' 'add x0, x9, #8'
check "ldxp second register"    "-"            'adrp x9, 0x3000' 'ldxp x8, x9, [x1]' 'add x0, x9, #8'
check "ldaxp second register"   "-"            'adrp x9, 0x3000' 'ldaxp x8, x9, [x1]' 'add x0, x9, #8'
check "stxr status register"    "-"            'adrp x9, 0x3000' 'stxr w9, x8, [x1]' 'add x0, x9, #8'
check "cas compare register"    "-"            'adrp x4, 0x3000' 'cas x4, x6, [x1]' 'add x0, x4, #8'
check "casp first register"     "-"            'adrp x4, 0x3000' 'casp x4, x5, x6, x7, [x1]' 'add x0, x4, #8'
check "casp second register"    "-"            'adrp x5, 0x3000' 'casp x4, x5, x6, x7, [x1]' 'add x0, x5, #8'
# Hint-space PAC instructions write x17 or x30 implicitly; NOP and BTI write nothing.
check "autia1716 writes x17"    "-"            'adrp x17, 0x3000' 'autia1716' 'add x0, x17, #8'
check "paciasp writes x30"      "-"            'adrp x30, 0x3000' 'paciasp' 'add x0, x30, #8'
check "nop and bti keep x17"    "ref@3"        'adrp x17, 0x3000' 'nop' 'bti c' 'add x0, x17, #8'

# 0.0.3: callee-saved registers (x19-x28) survive calls; x0-x18 and x30 do not.
check "x21 survives bl"         "load@2"       'adrp x21, 0x3000' 'bl 8' 'ldr x8, [x21, #0x58]'
check "bl clears x18"           "-"            'adrp x18, 0x3000' 'bl 8' 'ldr x8, [x18, #8]'
check "blr keeps x19"           "load@2"       'adrp x19, 0x3000' 'blr x8' 'ldr x8, [x19, #8]'
check "blraa keeps x28"         "load@2"       'adrp x28, 0x3000' 'blraa x8, x17' 'ldr x8, [x28, #8]'
# 0.0.3: store, byte and FP annotations.
check "str keeps Rt"            "store@2 ref@3" 'adrp x8, 0x3000' 'adrp x9, 0x4000' 'str x9, [x8, #8]' 'add x0, x9, #4'
check "strb"                    "storeb@1"     'adrp x8, 0x3000' 'strb w9, [x8, #0xfd8]'
check "ldrb clears destination" "loadb@1"      'adrp x8, 0x3000' 'ldrb w8, [x8, #0xfd8]' 'add x0, x8, #4'
check "ldr x clears destination" "load@1"      'adrp x8, 0x3000' 'ldr x8, [x8, #8]' 'add x0, x8, #4'
check "ldr s keeps x0"          "loads@1 ref@2" "$P" 'ldr s0, [x0, #0xac0]' 'add x1, x0, #4'
check "ldr d"                   "loadd@1"      'adrp x8, 0x3000' 'ldr d0, [x8, #8]'

# Import/branch stub shapes (DNPDecodeStub).
check_stub "adrp+ldr+br"        "slot:+0x3010"   'adrp x16, 0x3000' 'ldr x16, [x16, #16]' 'br x16'
check_stub "adrp+add+ldr+braa"  "slot:+0x3020"   'adrp x17, 0x3000' 'add x17, x17, #0x20' 'ldr x16, [x17]' 'braa x16, x17'
check_stub "adrp+add+br"        "direct:+0x3040" 'adrp x16, 0x3000' 'add x16, x16, #0x40' 'br x16'
check_stub "adrp+add+braaz"     "direct:+0x3040" 'adrp x16, 0x3000' 'add x16, x16, #0x40' 'braaz x16'
check_stub "ldr literal+br"     "slot:+0x8"      'ldr x16, #8' 'br x16'
check_stub "b hop"              "hop:+0x100"     'b #0x100'
check_stub "register mismatch"  "-"              'adrp x16, 0x3000' 'ldr x16, [x16, #16]' 'br x17'
check_stub "not a stub"         "-"              'mov x0, x1' 'ret'

# objc_msgSend$<sel> stubs in __objc_stubs (DNPDecodeObjcStub).
check_objc "selref form"        "selref:+0x3018" 'adrp x1, 0x3000' 'ldr x1, [x1, #0x18]' 'adrp x16, 0x5000' 'ldr x16, [x16, #8]' 'br x16'
check_objc "selref braa form"   "selref:+0x3018" 'adrp x1, 0x3000' 'ldr x1, [x1, #0x18]' 'adrp x17, 0x5000' 'add x17, x17, #8' 'ldr x16, [x17]' 'braa x16, x17'
check_objc "selstr form"        "selstr:+0x3040" 'adrp x1, 0x3000' 'add x1, x1, #0x40' 'b #0x100'
check_objc "not x1"             "-"              'adrp x2, 0x3000' 'ldr x1, [x2, #8]' 'br x16'
check_objc "no branch"          "-"              'adrp x1, 0x3000' 'ldr x1, [x1, #8]' 'nop' 'nop' 'nop' 'nop' 'nop' 'nop'

# Single-instruction predicates (artwork-subtype immediates, dispatch_once test, function ends, local
# branch targets with negative offsets).
check_insn "cmp x8 #2556"         "cmp#2556"     'cmp x8, #2556'
check_insn "cmp w0 #2532"         "cmp#2532"     'cmp w0, #2532'
check_insn "cmp shifted"          "cmp#4096"     'cmp x0, #1, lsl #12'
check_insn "cmn is not cmp"       "-"            'cmn w0, #12'
check_insn "mov #2796"            "movz#2796"    'mov w8, #2796'
check_insn "movz shifted"         "-"            'movz w0, #1, lsl #16'
check_insn "cmn x8 #1"            "cmn1"         'cmn x8, #1'
check_insn "cmn x8 #2"            "-"            'cmn x8, #2'
check_insn "ret"                  "ret"          'ret'
check_insn "ret x1"               "ret"          'ret x1'
check_insn "retab"                "ret"          'retab'
check_insn "b backwards"          "local:-0x24"  'b #-0x24'
check_insn "cbz backwards"        "local:-0x10"  'cbz x0, #-0x10'
check_insn "b.ne backwards"       "local:-0x8"   'b.ne #-0x8'
check_insn "tbnz backwards"       "local:-0x20"  'tbnz w0, #3, #-0x20'
check_insn "cbnz forwards"        "local:+0x40"  'cbnz w1, #0x40'
check_insn "bl is not local"      "-"            'bl #0x40'
check_stub "ldr literal backwards" "slot:-0x8"   'ldr x16, #-8' 'br x16'

echo "== $pass ok, $fail bad"
[ "$fail" -eq 0 ]
