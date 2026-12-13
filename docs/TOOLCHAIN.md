# Toolchain (Command Line Tools only)

DynamicNotch builds on a MacBook with the **Xcode Command Line Tools only**. Xcode.app is not
required. Every override lives in [`mk/toolchain.mk`](../mk/toolchain.mk). No shell profile,
`xcode-select` setting or other system-wide configuration is changed.

## Verified environment (M0)

| Component | Version / location | Notes |
|---|---|---|
| macOS | 14.6 (23G80), arm64 | |
| Command Line Tools | 15.3.0 (`/Library/Developer/CommandLineTools`) | Apple clang 15.0.0 (clang-1500.3.9.4). Ships macOS SDKs only |
| Xcode.app | not installed | Not needed |
| Theos | `~/theos` @ `8167f59de02f` (2026-11-07) | `git clone --recursive https://github.com/theos/theos` |
| iOS SDK | `~/theos/sdks/iPhoneOS16.5.sdk` (from github.com/theos/sdks) | **Despite its name, it contains iOS 16.4 (build 20E238)** per `SDKSettings.plist` and `SystemVersion.plist`. That is the closest available SDK to the target's 16.4.1 (20E252) |
| GNU make | 4.4.1 as `gmake` (Homebrew `make`) | macOS `/usr/bin/make` is 3.81, which is too old for Theos. Use `gmake` |
| dpkg | 1.23.12 (Homebrew), `dpkg-deb` | Packaging |
| ldid | 2.1.5 (Homebrew, procursus fork) | Ad-hoc signing |
| Perl, xz, zstd, python3 | Homebrew / system | Theos helpers |

> [!NOTE]
> The SDKs at github.com/theos/sdks are extracted from Xcode and are covered by Apple's Xcode
> and SDK license agreement. They are used locally and never committed to this repo.

## Why overrides are needed

On a CLT-only Mac, `xcode-select -p` exists, so Theos assumes Xcode and resolves each tool with
`xcrun -sdk iphoneos -f <tool>`. That call fails because the CLT has no iPhoneOS platform.
`mk/toolchain.mk` detects this case (`xcrun --sdk iphoneos --show-sdk-path` fails) and points
`TARGET_CC/CXX/LD/LIPO/STRIP/CODESIGN_ALLOCATE/LIBTOOL/DSYMUTIL` at the CLT binaries next to
`xcrun -f clang`.

Only tool **paths** are overridden. Target triple, ABI, sysroot (`-isysroot ~/theos/sdks/...`),
deployment target and rootless flags all come from stock Theos. No unsupported ABI workaround is
used: Apple clang 15 emits the current arm64e (ptrauth) ABI natively when the deployment target is
iOS 14 or later.

## Build

```sh
cd probe
rm -rf packages                     # gmake clean keeps old .debs; never verify a stale one
gmake package FINALPACKAGE=1        # -> probe/packages/*.deb
gmake clean                         # remove .theos/ and build products
../scripts/verify-package.sh packages/com.aimeeaidanu.dynamicnotch.probe_0.0.2_iphoneos-arm64.deb
```

`gmake install`, `gmake do` and every other goal ending in `install` (`internal-install`,
`before-install`, `after-install`, …) are **refused at parse time** unless `DN_ALLOW_DEVICE_INSTALL=1`
is set. An `internal-install::` recipe that fails runs before Theos's own as a second rail. Only set it in a session where the device owner has explicitly approved an install (see
[DEVICE_TESTING.md](DEVICE_TESTING.md)).

## Verification results (probe 0.0.2)

Command: `gmake package FINALPACKAGE=1`. It compiles six ObjC files with
`-fobjc-arc -Wall -Wextra -Werror` and produces no compiler warnings. The linker prints one
warning from Theos's default flags: `ld: warning: -multiply_defined is obsolete`. It is harmless.

`scripts/verify-package.sh` output, summarized:

| Check | Result |
|---|---|
| Package | `com.aimeeaidanu.dynamicnotch.probe_0.0.2_iphoneos-arm64.deb`. Its digest changes with every rebuild (tar mtimes), so it identifies one file only. The PR description records the **payload digests** for matching builds to the commit (see Reproducibility below), plus the `.deb` digest of the one file handed over for installation (DEVICE_TESTING.md §2) |
| `Architecture` | `iphoneos-arm64` (rootless); payload listing (via `tar -tf`) is non-empty and entirely under `/var/jb` |
| `Depends` | `mobilesubstrate, firmware (>= 16.4), firmware (<< 16.5)` |
| Payload | `/var/jb/Library/MobileSubstrate/DynamicLibraries/DynamicNotchProbe.{dylib,plist}` only. No maintainer scripts |
| Filter | exactly `{"Filter":{"Bundles":["com.apple.springboard"]}}` (compared as JSON) |
| Mach-O | thin `arm64e`. `cpusubtype 0x80000002` (`CPU_SUBTYPE_ARM64E` + `CPU_SUBTYPE_PTRAUTH_ABI`) means the new arm64e ABI that iOS 14+ requires for injection into arm64e processes |
| `LC_BUILD_VERSION` | platform 2 (iOS), minos 16.4, sdk 16.4 |
| Install name / rpaths | `@rpath/DynamicNotchProbe.dylib`; rpaths `/var/jb/Library/Frameworks`, `/var/jb/usr/lib`, `@loader_path/.jbroot/{Library/Frameworks,usr/lib}` (stock Theos rootless module) |
| Linked | libobjc, Foundation, CoreFoundation, UIKit, libMobileGestalt, libSystem. **CydiaSubstrate/ElleKit are not linked**: the probe calls no hook API |
| Signature | ldid embedded CodeDirectory (sha1+sha256), no entitlements. This is the standard form for Dopamine tweaks: the jailbreak trusts ad-hoc-signed `/var/jb` binaries and no Apple certificate is needed |
| Build paths | `strings` finds no `/Users/` path in the dylib (no build-machine paths shipped) |
| Hook / mutation imports | none. Checked against `MSHook*`, `LHHook*`, `rebind_symbols`, `method_setImplementation`, `method_exchangeImplementations`, `class_replaceMethod`, `class_addMethod`, `class_addIvar`, `class_setSuperclass`, `method_setTypeEncoding`, `object_setIvar`, `object_setClass`, `objc_setAssociatedObject`, `objc_allocateClassPair`, `objc_registerClassPair`, `class_addProtocol`, `class_addProperty`, `class_replaceProperty`, `imp_implementationWithBlock`, `MGSetAnswer`, `CFPreferencesSet*`, `(mach_)vm_protect`, `mprotect`, `(mach_)vm_write`, `(mach_)vm_remap`, `dlopen`. Tool output is captured to files first, so a failing `otool`/`nm` cannot produce a false pass |

Negative tests: a copy of the package with an added `postinst` and an added `Executables` filter
entry fails with `CHECKS FAILED`, on exactly the maintainer-script and filter checks.

Decoder rules: `scripts/test-decode-rules.sh` assembles short arm64e sequences with the CLT clang
and runs them through `probe/src/DNPDecodeRules.h`, the exact header the probe compiles. It checks
which instructions produce `ref`/`load` annotations: calls (BL, BLR, BLRAA/AB/AAZ/ABZ) clobber the
tracked registers, writeback forms (pre/post-index LDR/STR/LDP/STP/LDRAA, SIMD post-index) clobber
the base, and paired forms (LDP/LDNP/LDPSW Rt2, LDXP/LDAXP Rt2, STXR status, CAS/CASP Rs and Rs+1)
clobber the second register, and the hint-space PAC forms (PACIA1716 etc. write x17; PACIASP, PACIAZ,
XPACLRI etc. write x30) clobber their implicit register. It needs no device and nothing beyond the CLT.

## Tweak (M1b)

```sh
(cd tweak && rm -rf packages .theos && gmake package FINALPACKAGE=1)   # -> tweak/packages/*.deb
scripts/test-tweak-rules.sh                                            # must print "0 bad"
scripts/test-decode-rules.sh                                           # must print "0 bad"
scripts/verify-tweak-package.sh tweak/packages/com.aimeeaidanu.dynamicnotch_0.1.3_iphoneos-arm64.deb
```

The SpringBoard dylib compiles the ten ObjC files `tweak/src/*.m`, and the ClockAngel dylib (0.1.3) compiles
`tweak/src/clockangel/DNCTweak.m` plus four shared files (`tweak/Makefile`). Both use the same flags as the probe, plus `-I../probe/src` for the
shared stub decoder (`DNPDecodeRules.h`). It links `CydiaSubstrate` through `@rpath` (ElleKit
provides it on the device). The only linker output is the same `-multiply_defined` warning.

- `scripts/test-tweak-rules.sh` compiles `tweak/src/DNTRules.h` and `tweak/src/DNTFingerprints.h`,
  the exact headers the tweak builds with, into a host program and checks the decision rules and the
  call-site table against the run-2 stub evidence (RESEARCH.md §8.9). No device needed.
- `scripts/verify-tweak-package.sh` is the tweak's package check. It checks the same package, Mach-O,
  signature and path properties as `verify-package.sh`, but expects `CydiaSubstrate` to be linked
  and the hooking imports to be exactly `MSHookFunction` and `MSHookMessageEx` (one and two call
  sites). Every other hooking or mutating import on the probe's list, plus `MGCopyAnswer`, fails it,
  and so do the strings of the excluded scopes. It prints the payload digests like
  `verify-package.sh`.
- `scripts/verify-package.sh` is unchanged and stays the probe's read-only check: it rejects the
  tweak package, and `verify-tweak-package.sh` rejects the probe package.

## Reproducibility

ld64 derives `LC_UUID` from the linked output, including the debug map that Theos later strips.
That map records object-file mtimes and the absolute build path, so by default the dylib digest
changes on every clean build and between checkouts at different paths. `mk/toolchain.mk` removes
both:

- `ZERO_AR_DATE=1` zeroes the recorded mtimes;
- `-fdebug-compilation-dir=.` records `.` as the compilation directory. It is a constant flag, so
  Theos's object-file tag (a hash of the CFLAGS) stays path-independent;
- `-Wl,-oso_prefix,<project dir>/` makes debug-map object paths relative to the project directory,
  where Theos runs `dsymutil`, so the `.dSYM` still resolves.

Result (round 2 test): three clean builds of the same commit from checkouts at paths of different
lengths gave the same dylib digest. `verify-package.sh` prints the dylib and plist digests as
"payload digests (reproducible)". The `.deb` is still not reproducible (tar member mtimes), so its
digest only identifies one file. To match a build to a reviewed commit, compare payload digests,
not `.deb` digests. A different Theos, CLT or SDK version may change the payload; that is expected
and is not a verification failure by itself.

## Offline disassembly

The probe records the first instructions of candidate gate functions as raw words. The CLT has
neither `llvm-mc` nor `llvm-objdump`. `scripts/disasm-words.sh` therefore assembles the words as
`.inst` directives with `clang -target arm64e-apple-ios16.4` and disassembles them with
`otool -tvV`.
