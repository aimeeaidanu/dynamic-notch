#!/bin/sh
# Inspect a built DynamicNotch package without installing it anywhere.
#
# Usage: scripts/verify-package.sh probe/packages/<package>.deb
#
# Checks: rootless layout and arch, no maintainer scripts, SpringBoard-only filter, arm64e-only
# new-ABI (ptrauth) Mach-O, LC_BUILD_VERSION (iOS, minos 16.4), rootless rpaths, linked
# libraries, code signature, and no hooking/mutating imports (the M0 probe is read-only).
set -eu

deb=${1:?usage: $0 path/to/package.deb}
[ -f "$deb" ] || { echo "no such file: $deb" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-verify.XXXXXX")
trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "  [ok]   $1"; else echo "  [FAIL] $1"; fail=1; fi; }

echo "== $deb"
# The .deb digest changes on every rebuild (tar mtimes); it only identifies this exact file.
echo "  .deb digest (this file only, not reproducible):"
shasum -a 256 "$deb" | sed 's/^/  | /'
dpkg-deb -I "$deb" control > "$work/control"
dpkg-deb -I "$deb" > "$work/info"
dpkg-deb --fsys-tarfile "$deb" | tar -tf - > "$work/paths"
dpkg-deb -x "$deb" "$work/root"
sed 's/^/  | /' "$work/control"

echo "== Package metadata"
check "Architecture: iphoneos-arm64 (rootless)" "grep -qx 'Architecture: iphoneos-arm64' '$work/control'"
check "firmware pinned to 16.4.x" "grep -q 'firmware (>= 16.4), firmware (<< 16.5)' '$work/control'"
paths_rootless() {
    [ -s "$work/paths" ] || return 1
    ! grep -vE '^(\./?)?(var/?|var/jb(/.*)?)?$' "$work/paths" | grep -q .
}
check "payload listing non-empty and every path under /var/jb" paths_rootless
# dpkg-deb -I lists control-archive members; only `control` (and optionally md5sums) is allowed.
check "no maintainer scripts (preinst/postinst/prerm/postrm/extrainst_/triggers)" \
    "! grep -qE ' (preinst|postinst|prerm|postrm|extrainst_|triggers|config)( |\$)' '$work/info'"

bins=$(find "$work/root" -type f -name '*.dylib')
nbins=$(printf '%s\n' "$bins" | grep -c . || true)
check "exactly one tweak dylib in payload (found $nbins)" "[ '$nbins' -eq 1 ]"

# Payload paths come from our own Makefile and contain no spaces (the nbins check guards anyway).
for bin in $bins; do
    rel=${bin#"$work/root"}
    echo "== $rel"
    plist="${bin%.dylib}.plist"
    check "filter plist present" "test -f '$plist'"
    if [ -f "$plist" ]; then
        plutil -convert json -o "$work/filter.json" "$plist"
        sed 's/^/  | /' "$work/filter.json"; echo
        check "filter is exactly Bundles=[com.apple.springboard]" \
            "grep -qx '{\"Filter\":{\"Bundles\":\\[\"com.apple.springboard\"\\]}}' '$work/filter.json'"
    fi
    # Stable across clean rebuilds of the same commit from any checkout path with the same toolchain
    # (see the "Reproducible payload" note in mk/toolchain.mk). Compare these, not the .deb digest.
    echo "  payload digests (reproducible):"
    (cd "$work/root" && shasum -a 256 ".$rel" ".${rel%.dylib}.plist") | sed 's/^/  | /'
    check "thin arm64e only" "lipo -archs '$bin' | grep -qx arm64e"
    # Tool output goes to files first so a failing otool/nm cannot turn a negative grep into a pass.
    otool -h "$bin" > "$work/hdr"
    otool -l "$bin" > "$work/lc"
    otool -L "$bin" > "$work/libs"
    otool -D "$bin" > "$work/id"
    nm -um "$bin" > "$work/imports"
    [ -s "$work/lc" ] && [ -s "$work/libs" ] && [ -s "$work/imports" ] || { echo "  [FAIL] otool/nm produced no output"; fail=1; }
    # cpusubtype 0x80000002: CPU_SUBTYPE_ARM64E with CPU_SUBTYPE_PTRAUTH_ABI (new arm64e ABI).
    check "new arm64e ABI (cpusubtype 2, caps 0x80)" \
        "awk 'NR==4 {ok=(\$3==2 && \$4==\"0x80\")} END {exit !ok}' '$work/hdr'"
    awk '/LC_BUILD_VERSION/ {f=1} f && /platform|minos|sdk/ {print "  | " $0} f && /ntools/ {f=0}' "$work/lc"
    check "LC_BUILD_VERSION platform iOS (2), minos 16.4" \
        "awk '/LC_BUILD_VERSION/{f=1} f&&/platform/{p=\$2} f&&/minos/{m=\$2; exit} END{exit !(p==2 && m==\"16.4\")}' '$work/lc'"
    check "install name is @rpath (rootless)" "tail -1 '$work/id' | grep -q '^@rpath/'"
    check "rpath /var/jb/usr/lib" "grep -q 'path /var/jb/usr/lib ' '$work/lc'"
    echo "  linked libraries:"
    tail -n +2 "$work/libs" | sed 's/^[[:space:]]*/  | /'
    check "no substrate/ElleKit linked (probe needs no hooking library)" \
        "! grep -qiE 'CydiaSubstrate|libsubstrate|libellekit|libhooker' '$work/libs'"
    check "no build-machine paths embedded (/Users/)" "! strings -a '$bin' | grep -q '/Users/'"
    check "embedded code signature (CodeDirectory)" "ldid -h '$bin' 2>/dev/null | grep -q '^CDHash='"
    check "no hooking or state-mutating imports" \
        "! grep -qE '_(MSHook|LHHook|rebind_symbols|method_setImplementation|method_exchangeImplementations|class_replaceMethod|class_addMethod|class_addIvar|class_setSuperclass|method_setTypeEncoding|object_setIvar|object_setClass|objc_setAssociatedObject|objc_allocateClassPair|objc_registerClassPair|class_addProtocol|class_addProperty|class_replaceProperty|imp_implementationWithBlock|MGSetAnswer|CFPreferencesSet|vm_protect|mach_vm_protect|mprotect|vm_write|mach_vm_write|vm_remap|mach_vm_remap|dlopen)' '$work/imports'"
done

[ "$fail" -eq 0 ] && echo "== ALL CHECKS PASSED" || { echo "== CHECKS FAILED"; exit 1; }
