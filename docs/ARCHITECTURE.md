# Architecture

## Goal

The goal is to bring up Apple's **own** System Aperture (Dynamic Island) stack in SpringBoard on an
iPhone 14 and fit its geometry to the physical notch. Native elements, layout modes, animations,
gestures and haptics then come from iOS itself. Nothing is reimplemented.

## How the native stack is put together (iOS 16.x)

```mermaid
flowchart TD
    MG["MobileGestalt ArtworkDeviceSubType (2532 on iPhone 14)"] -->|"read once, dispatch_once"| GATES
    subgraph GATES["Capability gates (exported C functions)"]
        SBF["SBFEffectiveArtworkSubtype (SBF)"]
        SBS["SBSIsSystemApertureAvailable (SBS)"]
        SBUI["SBUIIsSystemApertureEnabled (SBUIS)"]
        JINDO["SBSEnableJindo / SBEnableJindo"]
    end
    GATES --> CTRL["SBSystemApertureController (per window scene)"]
    GATES --> SIDE["Other SpringBoard consumers: Face ID glyph, recording indicators, legacy status-bar pill, CoverSheet layout"]
    CTRL --> WIN["SBSystemApertureWindow + window scenes + curtain"]
    CTRL --> VC["SBSystemApertureViewController / ContainerView / animators / gestures / haptics"]
    METRICS["SBUISystemApertureLayoutMetrics: sensorRegionSize, minimumScreenEdgeInsets"] --> VC
    ELEM["Elements: Live Activities, calls, timers, Now Playing, Face ID, ..."] -->|"registerElement:"| CTRL
    SHAPE["sb_thisDeviceDisplayShape -> UISDisplayContext.exclusionArea"] --> APPS["Every app: status bar provider (Split* notch vs DynamicSplit island)"]
```

All of this is SpringBoard-side, except the exclusion area that SpringBoard publishes to apps. The
evidence and its confidence levels are in [RESEARCH.md](RESEARCH.md).

## Options considered

| | Approach | Native content/animation | Persistence and risk | Verdict |
|---|---|---|---|---|
| A | Persistent MobileGestalt cache write (DynamicCowTS) | yes | Writes a system cache. Affects **every** process (apps' UIKit, ActivityKit, CoverSheet) and survives tweak removal | **Rejected**: violates the "no persistent MG modification" rule |
| B | In-process `MGCopyAnswer`/`MGGetSInt32Answer` spoof of ArtworkDeviceSubType, SpringBoard only | yes | Non-persistent, but hooks a very hot, generic function. Changes every MG consumer in SpringBoard, including unknown ones | Fallback only, if C turns out to be impossible |
| **C** | **In-process hook of the exported capability gate(s) in SpringBoard, plus notch geometry through `SBUISystemApertureLayoutMetrics`** | **yes** | Non-persistent and SpringBoard-only. It touches only functions whose 16.4.1 bodies the probe has inspected. Removing the package or disabling injection restores stock behaviour | **Recommended** |
| D | Independent reimplementation drawn around the notch (DynamicPeninsula style) | no: every activity type rebuilt | Large surface and never feels native | **Rejected** |
| E | Host an aperture outside SpringBoard (DynamicPlayground style) | partial | Content never reaches it naturally | **Rejected** |

## Recommended architecture (smallest viable)

A single SpringBoard-only tweak package, `com.aimeeaidanu.dynamicnotch` (dylib `zDynamicNotch.dylib`),
implemented in M1b as stage 1 in `tweak/` (module map: RESEARCH.md §8.9). It is not part of M0 or
M1a and contains:

1. **Guard layer** (constructor, before anything else; order in RESEARCH.md §8.2):
   - Exact target: SpringBoard, `iPhone14,7`, iOS 16.4.1, `/var/jb`.
   - Arming: disabled by default. It runs only if the arm file
     `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` exists (since 0.1.4, under the jailbreak
     root so that sandboxed ClockAngel can read it, RESEARCH.md §8.15). The kill switch
     `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled`, or the pre-0.1.4
     `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled`, overrides it.
   - Crash guard: refuses on the third attempted launch within 10 minutes and then stays off until the
     owner deletes its file (RESEARCH.md §8.2 steps 3 and 6). It writes its record after the read-only
     checks and **before** the first call into SpringBoard code, so a crash there is counted while
     clean refusals are not (RESEARCH.md §8.7 risk 10).
   - **Code fingerprint check**: every hooked C function and IMP must match the instruction words
     recorded by the probe on this firmware. On any mismatch, install nothing and log once.
   - Conflict check: stay inert if a DynamicPeninsula image is loaded. The check runs before
     any hook is installed. The dylib name `zDynamicNotch.dylib` sorts after DynamicPeninsula's images
     in byte order, the order ElleKit uses on the device, so `%ctor` sees them (RESEARCH.md §6.9, §7.6).
     It also checks that its own image is the installed `zDynamicNotch.dylib` (`realpath` comparison,
     since `/var/jb` is a symlink) and refuses
     if any TweakInject dylib sorts after it, so its hook is installed last (RESEARCH.md §8.2 step 4).
     Pass-through hooks alongside DynamicPeninsula are not approved.
2. **Enable layer** (final plan: [RESEARCH.md §8.4](RESEARCH.md)): one call-site-scoped hook on
   `SBFEffectiveArtworkSubtype`, the only gate that keeps the aperture off on this device (RESEARCH.md
   §7.3, §7.4; the Jindo feature flag is already on).
   - Installed with ElleKit `MSHookFunction` in the constructor, after the guard (plain C hooks, no Logos). The creators run before
     `didFinishLaunching` (RESEARCH.md §7.6, F4).
   - Returns 2556 only to the 10 stage-1 call sites (the aperture controller and its creators, the
     status-bar pill provider, `_completeStartupAfterMainSceneConnect:`, `_enableActivities:`, the mesh
     wrapper's `viewDidLoad` and `SBUIIsSystemApertureEnabled`), matched by the return address. A
     one-shot token owned by the calling thread, armed by a
     `-[SBSystemApertureStatusBarPillElementProvider init]` hook covers the pill independently of the
     return address, because a 2532 there would assert. Twelve unattributed Jindo-idiom sites are
     stage-2 candidates, added only with evidence.
   - Every other direct caller gets the native 2532: Face ID glyph, recording indicators,
     `UISDisplayContext` (apps), CoverSheet, home screen. Exception by design: the
     `SBUIIsSystemApertureEnabled` site makes that function true for every caller in SpringBoard, as on
     an island phone (RESEARCH.md §8.4, residual risk §8.7).
   - A latch, decided once on the main thread at the controller's own subtype test (site `749360`),
     commits to "island" or "stock" for the SpringBoard lifetime. It has a "deciding" state against
     reentrancy and changes only by compare-and-swap, so a DynamicPeninsula load during the decision
     wins. "Island" requires the notch check, so the island never runs with island-phone geometry.
     Since 0.1.1 the activity-observer site in `-[SpringBoard _enableActivities:]` (`da298`) may
     decide earlier, but only "island": a failed check there leaves the latch undecided for
     `749360` (RESEARCH.md §8.10). 0.1.2 adds one-time diagnostic logging in the same replacement
     (`DNTTrace.m`, RESEARCH.md §8.11); it changes no answer.
   - Not hooked: `SBEnableJindo`/`SBSEnableJindo`, `SBSIsSystemApertureAvailable`,
     `SBUIIsSystemApertureEnabled` itself, MobileGestalt.
3. **Geometry layer** (RESEARCH.md §7.5, §8.5): `MSHookMessageEx` on `SBUISystemApertureLayoutMetrics`
   so that the island's *minimal* shape is the physical notch. Active only once the latch says
   "island" and `UIScreen._exclusionArea` equals the notch rect:
   - `-sensorRegionSize` → the notch size, 161.333 × 33.667 pt (native 125 × 36.667);
   - `-minimumScreenEdgeInsets` → `.top = 0`, the other edges unchanged (11.333), so the island grows
     out of the notch rather than floating 11.333 pt below it. The scalar `-_minimumScreenEdgeInset`
     is not hooked, because it also feeds the other edges;
   - `-interSensorRegionInWindowSpace` is not hooked in stage 1: its consumers are unknown, so a
     replacement value would be a guess. The device test watches for artifacts.

   **HYPOTHESIS**: compact, minimal and expanded layouts all derive from these metrics, which would
   give native animations from the notch outwards. Not established: the unhooked
   `-interSensorRegionInWindowSpace` and scalar `-_minimumScreenEdgeInset` feed other geometry. The
   M1b device test checks it (RESEARCH.md §8.8).
4. **Untouched on purpose**:
   - the exclusion area and the apps' status bar (the notch layout is already correct for the hardware);
   - MobileGestalt;
   - UIKit in app processes (the SpringBoard dylib's filter is SpringBoard only; the 0.1.3 ClockAngel
     dylib's filter is `com.apple.ClockAngel` only, and it hooks only `SBUIIsSystemApertureEnabled`
     there, RESEARCH.md §8.14);
   - privacy indicator drawing and Face ID logic, except as the native island hosts them.

### Why C over B

- C changes a handful of SpringBoard-internal functions that we can identify exactly. B changes
  the answer to a global hardware question for every caller in SpringBoard.
- C's hooks can be fingerprinted against the one firmware we support. If iOS ever differs, the
  tweak does nothing instead of misbehaving.

### Known risks to resolve in M1 (supervised)

| Risk | Mitigation |
|---|---|
| Creation gate is `SBFEffectiveArtworkSubtype`, which pulls in all 2556 consumers | Confirmed (RESEARCH.md §7.3). Handled by the call-site allowlist: each of the 35 consumers in SpringBoard and SpringBoardUIServices is classified (§7.7); direct callers in unscanned images keep 2532. `SBUIIsSystemApertureEnabled` becomes true process-wide (§8.4); Face ID and CoverSheet are acceptance checks |
| Assertion in unscanned images, later runtime paths, or the 14 scanned sites that keep 2532 untraced while the aperture runs | Not found in the scanned creation path; the untraced sites are an owner decision at the M1a gate. Crash guard for fast loops, kill switch for slow ones (RESEARCH.md §8.7 risks 6 and 9) |
| Status-bar pill provider asserts if its subtype test fails after the aperture window exists | Allowlisted site plus a per-thread one-shot token, cleared in `@finally`; latch never falls back after committing (RESEARCH.md §8.4) |
| Island top corners and notch "ears" do not match | Anchor the island so its top edge sits at y = 0. Tune corner radius and curtain in M2 |
| Face ID glyph or recording indicator are mispositioned or lost | Their consumers stay on 2532. Explicit M1b acceptance checks |
| An expanded island covers the classic privacy dots (`SBRecordingIndicatorWindow`, level 1125, under the aperture scene at level 10000002) | **Expected** from the plan's geometry, not just possible. Blocking M1b acceptance item. Owner decision: accepted as a development defect for controlled testing only; no speculative privacy hook; if the first test shows hidden indicators, stop, disable and design a separately reviewed fix (RESEARCH.md §8.7 risk 8, DEVICE_TESTING.md §11.6) |
| Banner and CoverSheet positions | Acceptance checks. VisibleIsland's `SBBannerWindow` adjustment is a known reference point |
| Conflict with DynamicPeninsula | The tweak never installs a hook while it is loaded. The load-order guard runs in the constructor before any hook (RESEARCH.md §6.9). A later load of DynamicPeninsula is a residual risk the owner accepted for supervised testing only; it is never unhooked live. For the device test the owner excludes it from SpringBoard with Choicy |
| Respring loop | Crash guard, kill switch, arm file, Dopamine tweak-injection toggle, hard reboot (see DEVICE_TESTING.md §11) |

## Repository layout

```
mk/toolchain.mk   shared Theos configuration (target, CLT overrides, install safety rail)
probe/            M0: read-only diagnostic dylib (no hooks)
tweak/            M1b: the DynamicNotch tweak, stage 1 (RESEARCH.md §8, module map §8.9)
scripts/          verify-package.sh (probe), verify-tweak-package.sh, test-tweak-rules.sh,
                  test-decode-rules.sh, disasm-words.sh
docs/             this file, RESEARCH, TOOLCHAIN, DEVICE_TESTING, ROADMAP
```

## The M0 probe

`probe/` is a separate package (`com.aimeeaidanu.dynamicnotch.probe`) and contains **zero hooks**.
It is injected into SpringBoard only and does nothing unless the exact target matches
(iPhone14,7, iOS 16.4.1 build 20E252, `/var/jb`). It runs 5 s after launch on the main thread, and
only once, until `probe.done` is deleted (uninstalling does not delete it). It records:

| Module | What it records |
|---|---|
| `DNPEnvironment` | `hw.machine`/`hw.model`/build, `/var/jb`, read-only `MGCopyAnswer` values (ProductType, BuildVersion, ArtworkDeviceSubType, ArtworkTraits, …), and every non-system image loaded in SpringBoard, with island/notch tweaks flagged |
| `DNPSymbols` | For each candidate gate function and gate-consuming method: presence, then up to 512 instructions read with `vm_read_overwrite`. It decodes calls (with import, shared-cache and `objc_msgSend$` stub resolution), ADRP-based references, loads and stores with their current values, `cmp`/`mov` of artwork subtypes, and follows `dispatch_once` global blocks one level deep. It reads the cached SBS gate state (fingerprint-checked) and flags code that is not Apple's (`[FOREIGN]`, `[HOOKED?]`). Nothing is called |
| `DNPRuntime` | Presence and type encodings of every selector M1 would hook (found without messaging the class), full dumps of the focus classes, and aperture-related class names per framework image |
| `DNPLiveState` | Screen bounds/scale, `_displayCornerRadius`, `_peripheryInsets`, `_artworkSubtype`, `_exclusionArea.rect`; windows per scene; the aperture window's view tree (if any); aperture-related ivars on SpringBoard and its scenes, as declared type plus `set`/`nil` (the pointer is read, never dereferenced or logged). Only whitelisted public getters and type-verified private getters are messaged (see `DNPLiveState.h`) |
| `DNPLoadOrder` (0.0.3) | Image counts at the constructor and at launch (taken only when no probe marker file exists), scene and aperture-window counts at launch, and the TweakInject load order compared with ElleKit's expected order (DynamicPeninsula guard evidence) |
| `DNPScan` (0.0.3) | Bounded call-site scan of SpringBoard (then SpringBoardUIServices, after a complete SpringBoard scan and if the 160 ms scan stop has not passed) for calls to the known gate functions, artwork-subtype compares and classrefs, with exact attribution and surrounding words. Scans stop at 160 ms, attribution at 180 ms (cooperative, RESEARCH.md §6.7.1); capped sites are counted as `sitesDropped=`, unattributed ones as `sitesNotAttributed=` |

Shared helpers: `DNPBudget` (monotonic run clock and the two stop thresholds), `DNPCode` (bounded
code reads, image sections, and a memoized `dladdr`, `DNPDladdr`, freed at the end of the run) and
`DNPDecodeRules.h` (pure instruction decoders, unit-tested by `scripts/test-decode-rules.sh`).

Output goes to `/var/mobile/Library/Logs/DynamicNotch/probe-report.txt` (capped at 4 MiB of UTF-8,
written atomically once at the end). os_log subsystem `com.aimeeaidanu.dynamicnotch.probe` gets public
status lines and `%{private}` summary lines (see `DNPLog.h` and DEVICE_TESTING.md §4.1). Each section's
main-thread time is recorded as a `[time]` line. Marker files live in the same directory:

- `probe.inprogress` is a crash sentinel, created before the run. It is removed only after a fully
  successful run (all sections completed, no exception, report written, `probe.done` created). After
  a crash, a caught exception or a failed write it stays, and later launches skip the probe until it is
  deleted by hand.
- `probe.done` is written after a successful run, which makes the probe one-shot. Delete it to re-run.
- `probe.disabled` disables the probe entirely.
