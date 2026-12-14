#!/bin/sh
# Inspect the built M1b tweak package without installing it anywhere.
#
# Usage: scripts/verify-tweak-package.sh tweak/packages/<package>.deb
#
# The tweak counterpart of scripts/verify-package.sh (which stays the probe's read-only gate and
# rejects this package). Checks: rootless layout and arch, firmware pin, no maintainer scripts, and
# exactly the three approved dylibs, each with its exact process filter (RESEARCH.md §8.14, §8.20, §8.28):
#   zDynamicNotch.dylib            Bundles=[com.apple.springboard]; MSHookFunction (1 call site:
#                                  SBFEffectiveArtworkSubtype) and MSHookMessageEx (3 call sites, 4 hooks)
#   zDynamicNotch-Client.dylib     Bundles=[com.apple.ClockAngel, com.apple.MediaRemoteUI]; MSHookFunction
#                                  (1 call site: SBUIIsSystemApertureEnabled) and, since 0.2.3,
#                                  MSHookMessageEx (1 call site: SBUISystemApertureButton, ClockAngel only)
#   zDynamicNotch-StatusBar.dylib  Bundles=[com.apple.UIKit] (0.2.7); MSHookMessageEx only (1 call site:
#                                  -[_UIStatusBarVisualProvider_Split setCutoutLayoutGuide:], 0.2.8)
# For each: arm64e new-ABI Mach-O, minos 16.4, rootless rpaths, CydiaSubstrate (ElleKit) via @rpath,
# code signature, no other hooking or mutating import, its scope strings present and the excluded
# scopes absent.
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
printf './%s/zDynamicNotch-Client.dylib\n./%s/zDynamicNotch-Client.plist\n./%s/zDynamicNotch-StatusBar.dylib\n./%s/zDynamicNotch-StatusBar.plist\n./%s/zDynamicNotch.dylib\n./%s/zDynamicNotch.plist\n' \
    "$dir" "$dir" "$dir" "$dir" "$dir" "$dir" | LC_ALL=C sort > "$work/expected-files"
LC_ALL=C sort -o "$work/files" "$work/files"
check "payload entries (files, symlinks, anything but directories) are exactly the three dylibs and their three filters in $dir" \
    "cmp -s '$work/files' '$work/expected-files'"

# check_dylib NAME BUNDLES HOOK_IMPORTS (BUNDLES: the exact JSON array body, e.g. "a","b") N_MSHOOKFUNCTION N_MSHOOKMESSAGEEX "PRESENT…" "ABSENT…" ["ABSENT LINES…"] ["PRESENT LINES…"]
# PRESENT/ABSENT match substrings. The LINES variants are for a legacy /var/mobile path that is a suffix
# of its /var/jb one: they count only strings(1) lines that contain the path but not its /var/jb form.
# (Not whole lines: a static array in __TEXT,__const can follow other constant bytes without a NUL,
# which strings(1) prints as a prefix, as in 0.2.3.)
check_dylib() {
    name=$1 bundle=$2 hooks=$3 want_fun=$4 want_msg=$5 present=$6 absent=$7 absent_lines=${8:-} present_lines=${9:-}
    bin="$work/root/$dir/$name.dylib"
    plist="$work/root/$dir/$name.plist"
    out="$work/$name"
    mkdir -p "$out"
    [ -f "$bin" ] && [ -f "$plist" ] || { echo "  [FAIL] $name dylib or filter missing"; fail=1; return; }

    echo "== /$dir/$name.dylib"
    plutil -convert json -o "$out/filter.json" "$plist"
    sed 's/^/  | /' "$out/filter.json"; echo
    printf '{"Filter":{"Bundles":[%s]}}' "$bundle" > "$out/filter.expected"
    check "filter is exactly Bundles=[$bundle]" "[ \"\$(cat '$out/filter.json')\" = \"\$(cat '$out/filter.expected')\" ]"
    # Stable across clean rebuilds of the same commit (see "Reproducible payload" in mk/toolchain.mk).
    echo "  payload digests (reproducible):"
    (cd "$work/root" && shasum -a 256 "./$dir/$name.dylib" "./$dir/$name.plist") | sed 's/^/  | /'

    # Tool output goes to files first so a failing tool cannot turn a negative grep into a pass.
    lipo -archs "$bin" > "$out/archs"
    otool -h "$bin" > "$out/hdr"
    otool -l "$bin" > "$out/lc"
    otool -L "$bin" > "$out/libs"
    otool -D "$bin" > "$out/id"
    nm -um "$bin" > "$out/imports"
    otool -tvV "$bin" > "$out/text"
    strings -a "$bin" > "$out/strings"
    for f in archs hdr lc libs id imports text strings; do
        [ -s "$out/$f" ] || { echo "  [FAIL] tool output '$f' is empty"; fail=1; }
    done

    check "thin arm64e only" "grep -qx arm64e '$out/archs'"
    # cpusubtype 0x80000002: CPU_SUBTYPE_ARM64E with CPU_SUBTYPE_PTRAUTH_ABI (new arm64e ABI).
    check "new arm64e ABI (cpusubtype 2, caps 0x80)" \
        "awk 'NR==4 {ok=(\$3==2 && \$4==\"0x80\")} END {exit !ok}' '$out/hdr'"
    awk '/LC_BUILD_VERSION/ {f=1} f && /platform|minos|sdk/ {print "  | " $0} f && /ntools/ {f=0}' "$out/lc"
    check "LC_BUILD_VERSION platform iOS (2), minos 16.4" \
        "awk '/LC_BUILD_VERSION/{f=1} f&&/platform/{p=\$2} f&&/minos/{m=\$2; exit} END{exit !(p==2 && m==\"16.4\")}' '$out/lc'"
    check "install name is @rpath/$name.dylib" "tail -1 '$out/id' | grep -qx '@rpath/$name.dylib'"
    check "rpath /var/jb/usr/lib" "grep -q 'path /var/jb/usr/lib ' '$out/lc'"
    echo "  linked libraries:"
    tail -n +2 "$out/libs" | sed 's/^[[:space:]]*/  | /'
    check "CydiaSubstrate linked via @rpath (ElleKit's substrate shim)" \
        "grep -q '^[[:space:]]*@rpath/CydiaSubstrate.framework/CydiaSubstrate ' '$out/libs'"
    check "no other hooking library linked (libsubstrate/libellekit/libhooker)" \
        "! grep -qiE 'libsubstrate|libellekit|libhooker' '$out/libs'"
    check "no build-machine paths embedded (/Users/)" "! grep -q '/Users/' '$out/strings'"
    check "embedded code signature (CodeDirectory)" "ldid -h '$bin' 2>/dev/null | grep -q '^CDHash='"

    echo "== $name hooking surface"
    grep -oE '_(MS|LH)[A-Za-z]+' "$out/imports" | sort -u > "$out/hook-imports"
    printf "$hooks" > "$out/expected-hook-imports"
    sed 's/^/  | /' "$out/hook-imports"
    check "hooking imports are exactly: $(tr '\n' ' ' < "$out/expected-hook-imports")" \
        "cmp -s '$out/hook-imports' '$out/expected-hook-imports'"
    check "no other hooking or state-mutating imports" \
        "! grep -qE '_(rebind_symbols|method_setImplementation|method_exchangeImplementations|class_replaceMethod|class_addMethod|class_addIvar|class_setSuperclass|method_setTypeEncoding|object_setIvar|object_setClass|objc_setAssociatedObject|objc_allocateClassPair|objc_registerClassPair|class_addProtocol|class_addProperty|class_replaceProperty|imp_implementationWithBlock|MGSetAnswer|MGCopyAnswer|CFPreferencesSet|vm_protect|mach_vm_protect|mprotect|vm_write|mach_vm_write|vm_remap|mach_vm_remap|dlopen)' '$out/imports'"
    # Direct calls and tail calls to each stub in __text (otool annotates them as "symbol stub for").
    calls() { grep -cE "[[:space:]]bl?[[:space:]].*symbol stub for: $1\$" "$out/text" || true; }
    nfun=$(calls _MSHookFunction); nmsg=$(calls _MSHookMessageEx)
    check "MSHookFunction called from exactly $want_fun site(s) (found $nfun)" "[ '$nfun' -eq '$want_fun' ]"
    check "MSHookMessageEx called from exactly $want_msg site(s) (found $nmsg)" "[ '$nmsg' -eq '$want_msg' ]"

    echo "== $name scope strings"
    for s in $present; do check "present: $s" "grep -qF -- '$s' '$out/strings'"; done
    for s in $absent; do check "absent: $s" "! grep -qF -- '$s' '$out/strings'"; done
    for s in $present_lines; do
        check "present (own string): $s" "grep -F -- '$s' '$out/strings' | grep -vF -- '/var/jb$s' | grep -q ."
    done
    for s in $absent_lines; do
        check "absent (own string): $s" "! { grep -F -- '$s' '$out/strings' | grep -vF -- '/var/jb$s' | grep -q .; }"
    done
}

# 0.1.4 (RESEARCH.md §8.15): arm file and kill switch under the jailbreak root, shared by both dylibs;
# the pre-0.1.4 kill switch is still honored, the pre-0.1.4 arm file must no longer arm.
arm=/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed
kill=/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled
legacy_kill=/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled
legacy_arm=/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed
island=com.aimeeaidanu.dynamicnotch.island

# SpringBoard: MSHookFunction on S; MSHookMessageEx on pill init, the shared getter helper (called
# twice) and the island container's layoutSubviews (0.2.0, notch shape, RESEARCH.md §8.22).
check_dylib zDynamicNotch '"com.apple.springboard"' '_MSHookFunction\n_MSHookMessageEx\n' 1 3 \
    "SBFEffectiveArtworkSubtype SBSEnableJindo SBEnableJindo SBUIIsSystemApertureEnabled
     SBSystemApertureStatusBarPillElementProvider SBUISystemApertureLayoutMetrics sensorRegionSize
     minimumScreenEdgeInsets _exclusionArea UISDisplaySingleRectShape SBSystemApertureContainerView $arm $kill
     $island /var/mobile/Library/Logs/DynamicNotch/tweak.launches /var/jb/usr/lib/TweakInject/zDynamicNotch.dylib" \
    "interSensorRegion MobileGestalt MGCopyAnswer RecordingIndicator ProudLock UISDisplayContext
     clockangel.launches com.apple.ClockAngel com.apple.MediaRemoteUI _UIStatusBarVisualProvider_Split" \
    "$legacy_arm" "$legacy_kill"

# Client: one function hook in the exact allowlist and the timer-button fit (0.2.3), nothing from the
# SpringBoard side's scope.
check_dylib zDynamicNotch-Client '"com.apple.ClockAngel","com.apple.MediaRemoteUI"' '_MSHookFunction\n_MSHookMessageEx\n' 1 1 \
    "SBUIIsSystemApertureEnabled SBSIsSystemApertureAvailable SBSEnableJindo com.apple.ClockAngel
     com.apple.MediaRemoteUI /Applications/ClockAngel.app/ClockAngel
     /Applications/MediaRemoteUI.app/MediaRemoteUI
     /System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices
     /System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices
     SBUISystemApertureButton $arm $kill" \
    "SBFEffectiveArtworkSubtype SBEnableJindo SBSystemApertureStatusBarPillElementProvider
     SBUISystemApertureLayoutMetrics sensorRegionSize minimumScreenEdgeInsets _exclusionArea
     SBSystemApertureContainerView interSensorRegion MobileGestalt MGCopyAnswer RecordingIndicator ProudLock UISDisplayContext
     tweak.launches clockangel.launches clockangel.rate $island _UIStatusBarVisualProvider_Split" \
    "$legacy_arm" "$legacy_kill"

# Status bar (0.2.7): one method hook in every UIKit app, the published island span, nothing from the
# SpringBoard or client scopes. Arming is read only in SpringBoard; apps follow the published state.
check_dylib zDynamicNotch-StatusBar '"com.apple.UIKit"' '_MSHookMessageEx\n' 0 1 \
    "_UIStatusBarVisualProvider_Split _UIStatusBarVisualProvider_DynamicSplit setCutoutLayoutGuide:
     cutoutLayoutGuide /System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore $island $arm $kill" \
    "SBFEffectiveArtworkSubtype SBSEnableJindo SBUIIsSystemApertureEnabled SBSystemApertureContainerView
     SBUISystemApertureLayoutMetrics sensorRegionSize minimumScreenEdgeInsets _exclusionArea MobileGestalt
     MGCopyAnswer RecordingIndicator ProudLock UISDisplayContext tweak.launches clockangel.launches
     com.apple.ClockAngel com.apple.MediaRemoteUI SBUISystemApertureButton" \
    "$legacy_arm" "$legacy_kill"

[ "$fail" -eq 0 ] && echo "== ALL CHECKS PASSED" || { echo "== CHECKS FAILED"; exit 1; }
