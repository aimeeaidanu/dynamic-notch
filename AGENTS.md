# AGENTS.md: rules for anyone (human or agent) working on DynamicNotch

## Product

DynamicNotch adapts Apple's **native** Dynamic Island (System Aperture, internal codename
"Jindo") to the physical notch of one specific phone. The goal is for it to feel as if Apple
designed it for a notched iPhone. Prefer native activity management, content, animations,
gestures and haptics. Do not reimplement them.

## Exclusive target (do not generalize)

- iPhone 14, `iPhone14,7`, A15, **arm64e only**
- iOS **16.4.1** (20E252) only
- Dopamine, **rootless** (`/var/jb`), ElleKit injection
- Personal use. Do not add compatibility layers, other devices, other firmwares or rootful/roothide builds.

All runtime code must check the exact target first (`DNPIsExactTarget` or its successor) and
stay completely inert on mismatch.

## Hard safety rules

1. **Never connect to, install on, respring or modify the iPhone** without explicit owner approval
   for that specific action in the current session. `gmake install`/`do` (and every `*install`
   goal) are blocked unless `DN_ALLOW_DEVICE_INSTALL=1` is set. Agents never set it.
2. Do not disable DynamicPeninsula or alter the owner's other tweaks.
3. **No persistent MobileGestalt modification**. Do not write to
   `com.apple.MobileGestalt.plist` or any other cache. Do not modify iOS system files. Do not
   weaken security controls.
4. Preserve Face ID, privacy indicators (camera/mic dots, recording indicator), emergency calls
   and normal system behavior. If something unexpected happens at runtime (missing class,
   unexpected signature, unexpected geometry), **fail safe**: do nothing and log once.
5. Ask before installing Mac dependencies or changing system-wide Mac configuration.
6. Local builds only. **No GitHub Actions / CI.**
7. Never commit proprietary binaries (SDKs, dyld caches, decrypted frameworks), device dumps,
   probe reports, crash logs, credentials or `.deb` files. Use `diagnostics/` (gitignored) for
   anything pulled off the device.

## Engineering rules

- Verify private API signatures (probe report, type encodings, disassembly) **before** writing a
  hook. Record the evidence in `docs/RESEARCH.md`.
- Keep confirmed findings and hypotheses apart, and label them as such.
- Check upstream licenses before reusing any code. As of M0, **no upstream code is reused**:
  VisibleIsland and DynamicNotLand have no license, and DynamicCowTS is GPL-3.0.
- Keep code minimal, modular and readable. Use one Theos subproject per package
  (`probe/`, later `tweak/`). Shared build settings live in `mk/toolchain.mk`.
- Code compiles with `-Wall -Wextra -Werror` and ARC.
- Never use assertions or exceptions that can take down SpringBoard. Guard, log and return instead.
- The probe stays strictly read-only. It installs no hooks and calls no setters. It sends only the
  messages whitelisted in `probe/src/DNPLiveState.h`, never dereferences ivars, and never calls
  the gate functions it disassembles. `verify-package.sh` fails on hooking or mutating imports.

## Build and verify

```sh
cd probe && rm -rf packages && gmake package FINALPACKAGE=1   # gmake clean keeps stale .debs
scripts/verify-package.sh probe/packages/*.deb
scripts/disasm-words.sh diagnostics/probe-report.txt [Function]
```

Use `gmake` (GNU make 4.x), not `/usr/bin/make` (3.81). Theos lives at `~/theos`, or wherever
`THEOS` points. The toolchain is CLT-only; see `docs/TOOLCHAIN.md`.

## Layout

```
mk/toolchain.mk        shared Theos target/toolchain settings and install safety rail
probe/                 M0 read-only SpringBoard diagnostic (no hooks)
scripts/               local package verification and offline disassembly helpers
docs/                  architecture, research, toolchain, device testing, roadmap
diagnostics/           (gitignored) device reports pulled with owner approval
```

## Workflow

Development happens on branches with PRs into `main`. Each milestone stops at a review gate.
The coordinating reviewer issues the next assignment. Do not begin behavior-changing hooks or
device installs before that gate is passed.
