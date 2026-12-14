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

## Status: M1b stage 1 implemented (pending review gate; supervised device testing in progress)

- `tweak/` is the first functional build: a SpringBoard tweak that enables the native System
  Aperture at ten verified call sites and sizes the island to the measured notch. Since 0.1.3 it also
  has a ClockAngel-only component (one hook), so that the Clock timer's Live Activity can reach
  the island. It is **disabled by default** until armed. Supervised device tests 1 (0.1.0) and 2
  (0.1.1) were stable but showed no timer activity. Retest 3 (0.1.2, diagnostics) traced the stall to
  ClockAngel, the out-of-process renderer. Device test 4 (0.1.3) showed ClockAngel's sandbox hiding the
  arm file; 0.1.4 moves the shared state under the jailbreak root and shows the native Clock timer in the notch (device test 6, tagged baseline); 0.1.5 corrects the ClockAngel crash guard; 0.1.6 adds MediaRemoteUI (native Now Playing) through a shared Live Activity client dylib. It passed device test 8 and is the M1b baseline (`m1b-0.1.6-baseline`); M3 (more native island features) is in progress: 0.3.0 maps the activation gates. M2 (geometry) is done (release baseline `m2-0.2.13-baseline`): 0.2.6 shapes the island to the notch and fits the expanded timer controls beside it (visual baseline); 0.2.12 moves the status bar items aside for the compact island (status-bar baseline); 0.2.13 fades the Focus icon when a long timer leaves no room. Design: [docs/RESEARCH.md](docs/RESEARCH.md)
  §8; procedure: [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md) §11; handoff:
  [docs/M1B_HANDOFF.md](docs/M1B_HANDOFF.md).
- `probe/` is the read-only SpringBoard diagnostic used for M0 and M1a (two device runs done).
- The architecture is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (option C: SpringBoard-only
  gate + geometry hooks).

## Repository layout

```
mk/toolchain.mk          shared Theos settings (target, arm64e, rootless, CLT overrides, install guard)
probe/                   read-only SpringBoard probe (Theos tweak, no hooks)
tweak/                   the DynamicNotch tweak, M1b stage 1 (zDynamicNotch.dylib)
scripts/verify-package.sh  static checks for the probe .deb (rejects any hooking import)
scripts/verify-tweak-package.sh  static checks for the tweak .deb
scripts/test-tweak-rules.sh, test-decode-rules.sh  host tests of the pure decision and decoder rules
scripts/disasm-words.sh  offline disassembly of instruction words from a probe report
docs/                    research, architecture, toolchain, device testing, roadmap, M1b handoff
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

cd ../tweak
rm -rf packages .theos && gmake package FINALPACKAGE=1
../scripts/verify-tweak-package.sh packages/*.deb
../scripts/test-tweak-rules.sh
```

`gmake install` / `gmake do` are blocked on purpose. Packages go onto the device only by hand,
following [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md).

## Safety

- One device, one firmware. The code refuses to activate anywhere else.
- No MobileGestalt edits and no system file changes. Face ID, privacy indicators and emergency calls must
  always keep working.
- Every component fails safe on unexpected runtime conditions. The tweak needs an arm file to run,
  has a kill switch and a launch-rate crash guard.
- Recovery procedure: [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md) §11.8 (tweak) and §6 (probe).

## Documentation

- [docs/RESEARCH.md](docs/RESEARCH.md): findings (confirmed vs hypotheses), upstream projects, licenses, sources
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): options compared, recommended design, risks
- [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md): local environment and package verification
- [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md): supervised testing and rollback
- [docs/ROADMAP.md](docs/ROADMAP.md): M1/M2 scope
- [docs/M1B_HANDOFF.md](docs/M1B_HANDOFF.md): M1b status, decisions and open items
- [AGENTS.md](AGENTS.md): rules for coding agents working in this repo

## License

No license has been chosen yet. All rights reserved by the owner until one is added. The probe, the
tweak and all other project code contain no third-party code. The one vendored third-party file set is the
Council agent skill in `.agents/skills/council/` (MIT, license and upstream revision kept there; see
its UPSTREAM.md). Upstream projects were studied for research only; see RESEARCH.md for their licenses.
