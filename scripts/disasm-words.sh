#!/bin/sh
# Disassemble the raw instruction words that DynamicNotchProbe records for each candidate gate
# function ("[found] NAME ..." followed by "words +0x...: xxxxxxxx ..." lines).
#
# Usage: scripts/disasm-words.sh diagnostics/probe-report.txt [NAME-SUBSTRING]
#
# Uses only the Command Line Tools (clang assembles `.inst` words, otool disassembles).
# PC-relative operands (ADRP, B/BL) are shown relative to offset 0 of each function; the probe's
# own "ref"/"load"/"bl" lines in the report carry the resolved on-device targets.
set -eu

report=${1:?usage: $0 probe-report.txt [function]}
only=${2:-}
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-disasm.XXXXXX")
trap 'rm -rf "$work"' EXIT

awk -v only="$only" '
    /^\[found\] / {
        name = $2; emit = (only == "" || index(name, only) > 0)
        label = name; gsub(/[^A-Za-z0-9_]/, "_", label)
        if (seen[label]++) label = label "_" seen[label]  # same block reached from two functions
        if (emit) printf "\n.p2align 2\n_%s: ; %s\n", label, name
        next
    }
    /^\[MISSING\] / || /^====/ { emit = 0; next }
    emit && $1 == "words" { for (i = 3; i <= NF; i++) printf "    .inst 0x%s\n", $i }
' "$report" > "$work/words.s"

if ! grep -q '\.inst' "$work/words.s"; then
    echo "no instruction words found${only:+ for $only}" >&2
    exit 1
fi

clang -Wno-incompatible-sysroot -c -target arm64e-apple-ios16.4 "$work/words.s" -o "$work/words.o"
otool -tvV "$work/words.o"
