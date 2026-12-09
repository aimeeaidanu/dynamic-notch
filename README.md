# DynamicNotch

Personal jailbreak project. The goal is to make Apple's **native** Dynamic Island (SpringBoard's
System Aperture, codename "Jindo") run in the physical notch of one specific iPhone 14. It should feel like
Apple designed Dynamic Island for notched iPhones. Live Activities, animations, gestures and
haptics stay Apple's own; DynamicNotch only enables the native system and fits its geometry to the notch.

## Target (exclusive)

| | |
| --- | --- |
| Device | iPhone 14 (`iPhone14,7`), A15, arm64e |
| Firmware | iOS 16.4.1 (20E252) |
| Jailbreak | Dopamine (rootless, ElleKit) |
| Use | Personal; no other devices or firmware are supported |

## Status: M0 (feasibility + read-only probe)

- No behavior-changing code exists yet.
- `probe/` is a read-only SpringBoard diagnostic. It verifies the private classes, selectors and gate
  functions that the M1 tweak will rely on, and it writes a report on the device.
- The recommended architecture is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (option C: SpringBoard-only
  gate + geometry hooks).

## Repository layout

```
mk/toolchain.mk          shared Theos settings (target, arm64e, rootless, CLT overrides, install guard)
probe/                   read-only SpringBoard probe (Theos tweak, no hooks)
scripts/verify-package.sh  static checks for a built .deb
scripts/disasm-words.sh  offline disassembly of instruction words from a probe report
docs/                    research, architecture, toolchain, device testing, roadmap
.agents/skills/council/  vendored Council review skill (MIT, see UPSTREAM.md); .claude/skills/council links to it
```

Rules for working on the repo, including the two-reviewer Council configuration, are in
[AGENTS.md](AGENTS.md).

## Build (macOS, Command Line Tools + Theos)

Requirements: Theos at `~/theos` with an iOS 16.x SDK in `~/theos/sdks/`, plus Homebrew `make` (`gmake`),
`dpkg` and `ldid`. Xcode is **not** required; see [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md).

```sh
cd probe
rm -rf packages && gmake clean && gmake package FINALPACKAGE=1
../scripts/verify-package.sh packages/*.deb
```

`gmake install` / `gmake do` are blocked on purpose. Packages go onto the device only by hand,
following [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md).

## Safety

- One device, one firmware. The code refuses to activate anywhere else.
- No MobileGestalt edits and no system file changes. Face ID, privacy indicators and emergency calls must
  always keep working.
- Every component has a kill switch and fails safe on unexpected runtime conditions.
- Recovery procedure: [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md#6-recovery-ladder).

## Documentation

- [docs/RESEARCH.md](docs/RESEARCH.md): findings (confirmed vs hypotheses), upstream projects, licenses, sources
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): options compared, recommended design, risks
- [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md): local environment and package verification
- [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md): supervised testing and rollback
- [docs/ROADMAP.md](docs/ROADMAP.md): M1/M2 scope
- [AGENTS.md](AGENTS.md): rules for coding agents working in this repo

## License

No license has been chosen yet. All rights reserved by the owner until one is added. The probe and
all other project code contain no third-party code. The one vendored third-party file set is the
Council agent skill in `.agents/skills/council/` (MIT, license and upstream revision kept there; see
its UPSTREAM.md). Upstream projects were studied for research only; see RESEARCH.md for their licenses.
