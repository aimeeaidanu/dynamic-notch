#!/bin/sh
# Inspect the built M1b tweak package without installing it anywhere.
#
# Usage: scripts/verify-tweak-package.sh tweak/packages/<package>.deb
#
# The tweak counterpart of scripts/verify-package.sh (which stays the probe's read-only gate and
# rejects this package). Checks: rootless layout and arch, firmware pin, no maintainer scripts,
# exactly zDynamicNotch.dylib + its SpringBoard-only filter, arm64e new-ABI Mach-O, minos 16.4,
# rootless rpaths, CydiaSubstrate (ElleKit) linked via @rpath, code signature, hooking imports
# limited to MSHookFunction (1 call site) and MSHookMessageEx (2 call sites, 3 hooks), no other
# mutating import, the stage-1 scope strings present and the excluded scopes absent.
set -eu

deb=${1:?usage: $0 path/to/package.deb}
[ -f "$deb" ] || { echo "no such file: $deb" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/dn-verify-tweak.XXXXXX")
trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "  [ok]   $1"; else echo "  [FAIL] $1"; fail=1; fi; }

dir=var/jb/Library/MobileSubstrate/DynamicLibraries
echo "== $deb"
echo "  .deb digest (this file only, not reproducible):"
shasum -a 256 "$deb" | sed 's/^/  | /'
dpkg-deb -I "$deb" control > "$work/control"
dpkg-deb -I "$deb" > "$work/info"
dpkg-deb --fsys-tarfile "$deb" | tar -tf - > "$work/paths"
dpkg-deb -x "$deb" "$work/root"
sed 's/^/  | /' "$work/control"

echo "== Package metadata"
check "Package: com.aimeeaidanu.dynamicnotch" "grep -qx 'Package: com.aimeeaidanu.dynamicnotch' '$work/control'"
check "Architecture: iphoneos-arm64 (rootless)" "grep -qx 'Architecture: iphoneos-arm64' '$work/control'"
check "Depends: mobilesubstrate (provided by ElleKit) and firmware pinned to 16.4.x" \
    "grep -qx 'Depends: mobilesubstrate, firmware (>= 16.4), firmware (<< 16.5)' '$work/control'"
paths_rootless() {
    [ -s "$work/paths" ] || return 1
    ! grep -vE '^(\./?)?(var/?|var/jb(/.*)?)?$' "$work/paths" | grep -q .
}
check "payload listing non-empty and every path under /var/jb" paths_rootless
check "no maintainer scripts (preinst/postinst/prerm/postrm/extrainst_/triggers)" \
    "! grep -qE ' (preinst|postinst|prerm|postrm|extrainst_|triggers|config)( |\$)' '$work/info'"
(cd "$work/root" && find . ! -type d | sort) > "$work/files"
printf './%s/zDynamicNotch.dylib\n./%s/zDynamicNotch.plist\n' "$dir" "$dir" > "$work/expected-files"
check "payload entries (files, symlinks, anything but directories) are exactly zDynamicNotch.dylib and zDynamicNotch.plist in $dir" \
    "cmp -s '$work/files' '$work/expected-files'"

bin="$work/root/$dir/zDynamicNotch.dylib"
plist="$work/root/$dir/zDynamicNotch.plist"
[ -f "$bin" ] && [ -f "$plist" ] || { echo "  [FAIL] dylib or filter missing"; echo "== CHECKS FAILED"; exit 1; }

echo "== /$dir/zDynamicNotch.dylib"
plutil -convert json -o "$work/filter.json" "$plist"
sed 's/^/  | /' "$work/filter.json"; echo
check "filter is exactly Bundles=[com.apple.springboard]" \
    "grep -qx '{\"Filter\":{\"Bundles\":\\[\"com.apple.springboard\"\\]}}' '$work/filter.json'"
# Stable across clean rebuilds of the same commit (see "Reproducible payload" in mk/toolchain.mk).
echo "  payload digests (reproducible):"
(cd "$work/root" && shasum -a 256 "./$dir/zDynamicNotch.dylib" "./$dir/zDynamicNotch.plist") | sed 's/^/  | /'

# Tool output goes to files first so a failing tool cannot turn a negative grep into a pass.
lipo -archs "$bin" > "$work/archs"
otool -h "$bin" > "$work/hdr"
otool -l "$bin" > "$work/lc"
otool -L "$bin" > "$work/libs"
otool -D "$bin" > "$work/id"
nm -um "$bin" > "$work/imports"
otool -tvV "$bin" > "$work/text"
strings -a "$bin" > "$work/strings"
for f in archs hdr lc libs id imports text strings; do
    [ -s "$work/$f" ] || { echo "  [FAIL] tool output '$f' is empty"; fail=1; }
done

check "thin arm64e only" "grep -qx arm64e '$work/archs'"
# cpusubtype 0x80000002: CPU_SUBTYPE_ARM64E with CPU_SUBTYPE_PTRAUTH_ABI (new arm64e ABI).
check "new arm64e ABI (cpusubtype 2, caps 0x80)" \
    "awk 'NR==4 {ok=(\$3==2 && \$4==\"0x80\")} END {exit !ok}' '$work/hdr'"
awk '/LC_BUILD_VERSION/ {f=1} f && /platform|minos|sdk/ {print "  | " $0} f && /ntools/ {f=0}' "$work/lc"
check "LC_BUILD_VERSION platform iOS (2), minos 16.4" \
    "awk '/LC_BUILD_VERSION/{f=1} f&&/platform/{p=\$2} f&&/minos/{m=\$2; exit} END{exit !(p==2 && m==\"16.4\")}' '$work/lc'"
check "install name is @rpath/zDynamicNotch.dylib" "tail -1 '$work/id' | grep -qx '@rpath/zDynamicNotch.dylib'"
check "rpath /var/jb/usr/lib" "grep -q 'path /var/jb/usr/lib ' '$work/lc'"
echo "  linked libraries:"
tail -n +2 "$work/libs" | sed 's/^[[:space:]]*/  | /'
check "CydiaSubstrate linked via @rpath (ElleKit's substrate shim)" \
    "grep -q '^[[:space:]]*@rpath/CydiaSubstrate.framework/CydiaSubstrate ' '$work/libs'"
check "no other hooking library linked (libsubstrate/libellekit/libhooker)" \
    "! grep -qiE 'libsubstrate|libellekit|libhooker' '$work/libs'"
check "no build-machine paths embedded (/Users/)" "! grep -q '/Users/' '$work/strings'"
check "embedded code signature (CodeDirectory)" "ldid -h '$bin' 2>/dev/null | grep -q '^CDHash='"

echo "== Hooking surface"
grep -oE '_(MS|LH)[A-Za-z]+' "$work/imports" | sort -u > "$work/hook-imports"
printf '_MSHookFunction\n_MSHookMessageEx\n' > "$work/expected-hook-imports"
sed 's/^/  | /' "$work/hook-imports"
check "hooking imports are exactly _MSHookFunction and _MSHookMessageEx" \
    "cmp -s '$work/hook-imports' '$work/expected-hook-imports'"
check "no other hooking or state-mutating imports" \
    "! grep -qE '_(rebind_symbols|method_setImplementation|method_exchangeImplementations|class_replaceMethod|class_addMethod|class_addIvar|class_setSuperclass|method_setTypeEncoding|object_setIvar|object_setClass|objc_setAssociatedObject|objc_allocateClassPair|objc_registerClassPair|class_addProtocol|class_addProperty|class_replaceProperty|imp_implementationWithBlock|MGSetAnswer|MGCopyAnswer|CFPreferencesSet|vm_protect|mach_vm_protect|mprotect|vm_write|mach_vm_write|vm_remap|mach_vm_remap|dlopen)' '$work/imports'"
# Direct calls and tail calls to each stub in __text (otool annotates them as "symbol stub for").
calls() { grep -cE "[[:space:]]bl?[[:space:]].*symbol stub for: $1\$" "$work/text" || true; }
nfun=$(calls _MSHookFunction); nmsg=$(calls _MSHookMessageEx)
check "MSHookFunction called from exactly 1 site (found $nfun): SBFEffectiveArtworkSubtype" "[ '$nfun' -eq 1 ]"
check "MSHookMessageEx called from exactly 2 sites (found $nmsg): pill init + shared getter helper (x2)" "[ '$nmsg' -eq 2 ]"

echo "== Scope strings"
for s in SBFEffectiveArtworkSubtype SBSEnableJindo SBEnableJindo SBUIIsSystemApertureEnabled \
         SBSystemApertureStatusBarPillElementProvider SBUISystemApertureLayoutMetrics sensorRegionSize \
         minimumScreenEdgeInsets _exclusionArea UISDisplaySingleRectShape \
         /var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed \
         /var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled \
         /var/mobile/Library/Logs/DynamicNotch/tweak.launches /var/jb/usr/lib/TweakInject/zDynamicNotch.dylib; do
    check "present: $s" "grep -qF -- '$s' '$work/strings'"
done
for s in interSensorRegion MobileGestalt MGCopyAnswer RecordingIndicator ProudLock UISDisplayContext; do
    check "absent: $s" "! grep -qF -- '$s' '$work/strings'"
done

[ "$fail" -eq 0 ] && echo "== ALL CHECKS PASSED" || { echo "== CHECKS FAILED"; exit 1; }
