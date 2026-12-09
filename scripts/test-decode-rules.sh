#!/bin/sh
# Focused check of the probe's AArch64 register-tracking rules (probe/src/DNPDecodeRules.h).
# Each case is assembled with the CLT clang for arm64e, then fed through the exact header the probe
# compiles, on the Mac. It checks which instructions produce `ref`/`load` annotations. Nothing is
# installed and no device is touched. Usage: scripts/test-decode-rules.sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-decode.XXXXXX")
trap 'rm -rf "$work"' EXIT

cat > "$work/harness.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include "DNPDecodeRules.h"
// argv: instruction words in hex. Prints the annotations as "ref@i load@i ..." or "-".
int main(int argc, char **argv) {
    uintptr_t regs[32] = {0};
    int printed = 0;
    for (int i = 1; i < argc; i++) {
        uintptr_t address = 0;
        uint32_t insn = (uint32_t)strtoul(argv[i], NULL, 16);
        DNPNote note = DNPTrackInstruction(insn, 0x100000000 + (uintptr_t)(i - 1) * 4, regs, &address);
        if (note != DNPNoteNone) printf("%s%s@%d", printed++ ? " " : "", note == DNPNoteRef ? "ref" : "load", i - 1);
    }
    printf("%s\n", printed ? "" : "-");
    return 0;
}
EOF
clang -std=c11 -Wall -Wextra -Werror -I"$root/probe/src" "$work/harness.c" -o "$work/harness"

pass=0 fail=0
# check NAME EXPECTED ASM...   (one instruction per argument; annotations are indexed from 0)
check() {
    name=$1 expected=$2; shift 2
    printf '%s\n' "$@" > "$work/case.s"
    if ! clang -c -target arm64e-apple-ios16.4 "$work/case.s" -o "$work/case.o" 2>"$work/err"; then
        echo "[FAIL] $name: does not assemble"; sed 's/^/  | /' "$work/err"; fail=$((fail + 1)); return
    fi
    words=$(otool -t "$work/case.o" | awk '/^0/ { $1 = ""; print }' | tr -s ' \t' '\n' | grep . | tr '\n' ' ')
    got=$("$work/harness" $words)
    if [ "$got" = "$expected" ]; then
        echo "[ok]   $name: $got"; pass=$((pass + 1))
    else
        echo "[FAIL] $name: expected '$expected', got '$got' (words: $words)"; fail=$((fail + 1))
    fi
}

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

echo "== $pass ok, $fail bad"
[ "$fail" -eq 0 ]
