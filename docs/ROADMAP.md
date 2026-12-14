# Roadmap

Each milestone ends at a review gate. Nothing that changes behavior ships until the
gate before it is passed.

## M0: feasibility and probe (merged)

- Toolchain, research, architecture decision (option C in [ARCHITECTURE.md](ARCHITECTURE.md)).
- Read-only SpringBoard probe; package builds and verifies locally.
- Device testing and recovery procedure ([DEVICE_TESTING.md](DEVICE_TESTING.md)).

## M1a: confirm on device (supervised, owner runs it)

1. Run the probe once using DEVICE_TESTING.md. Collect the report into `diagnostics/`.
2. Use `scripts/disasm-words.sh` to determine, for iOS 16.4.1 specifically:
   - which gate actually decides whether `SBSystemApertureController` is created
     (`SBEnableJindo`, `SBSEnableJindo`, `SBFEffectiveArtworkSubtype`, or something in
     `SpringBoard -init…`/`SBEmbeddedDisplayWindowSceneDelegate`);
   - whether those gates cache their result (dispatch_once). If they do, the hook has to be in place before the first call,
     which means installing it in `%ctor`;
   - the exact `SBUISystemApertureLayoutMetrics` selectors and type encodings for the sensor
     size, insets and corner radius;
   - the real notch exclusion rect and display corner radius reported by `UIScreen`.
3. Record the **confirmed** signatures, together with a byte fingerprint of each hooked function prologue, in
   RESEARCH.md. Mark each one confirmed or hypothesis. A fingerprint only counts if it comes from a
   clean baseline: no DynamicPeninsula image and no `[FOREIGN]`/`[HOOKED?]` flag for that function.
   Getting one needs a separate owner approval (DEVICE_TESTING.md §7: run 2 with only DynamicPeninsula
   excluded from SpringBoard first; offline IPSW analysis deferred until shown to be needed).
4. Decide the minimal gate set. Review gate.

Status: **complete** (merged at the M1a review gate). Run 1 (with DynamicPeninsula) is analysed in
RESEARCH.md §6, run 2 (clean baseline, probe 0.0.3) in §7. Every step 2 question is answered at L3
(§7.9), the fingerprints are clean (§8.3), and the minimal gate set is one call-site-scoped
`SBFEffectiveArtworkSubtype` hook (§8.4). No further diagnostic run is planned.

## M1b: minimal native island in the notch

New `tweak/` package (`com.aimeeaidanu.dynamicnotch`): `zDynamicNotch.dylib` (SpringBoard) and, since
0.1.3, `zDynamicNotch-ClockAngel.dylib` (`com.apple.ClockAngel` only, RESEARCH.md §8.14).
The exact plan, with fingerprints and site offsets, is RESEARCH.md §8; the implementation record
is §8.9.

Status: **functional baseline reached in 0.1.4.**
- Device test 6 showed the native Clock timer in the notch, compact and expanded, with both components
  active (RESEARCH.md §8.17).
- 0.1.4 is the known-good baseline. Its activation architecture is frozen, and no further capability
  hook is planned.
- Earlier history: 0.1.0–0.1.2 (§8.10–§8.11), the ClockAngel discovery (§8.13), 0.1.3 (§8.14), and
  0.1.4's jailbreak-root shared state (§8.15, test 5 §8.16).
- 0.1.5 corrects only the ClockAngel crash guard (§8.18). The 0.1.4 baseline is tagged
  `m1b-0.1.4-baseline`.
- 0.1.6 (§8.21): the Live Activity client dylib (ClockAngel + MediaRemoteUI) for native Now Playing,
  with simplified safeguards (development policy in AGENTS.md). Next: other island features, then
  geometry and visual polish (M2).
- Remaining work: the M1b close-out below.
The package is disabled by default until armed.

- **Guard layer**, which runs completely in the constructor **before any hook is installed**. If any check
  fails, nothing is installed. Hooks that are installed but pass through while DynamicPeninsula runs
  are **not approved** (RESEARCH.md §6.9, §8.2).
  - exact target (iPhone14,7 / 16.4.1 / rootless);
  - arming: an arm file is required and the kill-switch file overrides it;
  - crash guard: refuses on the third attempted launch within 10 minutes and stays off until its file is
    deleted; it records the attempt after the read-only checks and before the first call into
    SpringBoard code, so clean refusals are never counted (RESEARCH.md §8.7 risk 10);
  - fingerprint check of `SBFEffectiveArtworkSubtype`, every allowlisted call site and every hooked
    method against the run-2 words; on any mismatch, install nothing;
  - never coexist with DynamicPeninsula, and log a clear reason. `zDynamicNotch.dylib` sorts after
    DynamicPeninsula's images in byte order, so its `%ctor` runs after they are loaded. It refuses if
    either is loaded, if its own image is not the installed `zDynamicNotch.dylib` (`realpath`
    comparison), if its
    load-order self-check fails, or if any TweakInject dylib sorts after it
    (RESEARCH.md §6.9 option 3, validated in §7.6, final rules in §8.2; the residual risk of a later
    load was accepted by the owner for supervised testing only).
- **Enable layer**: one `MSHookFunction` hook on `SBFEffectiveArtworkSubtype`, installed in the constructor.
  It returns 2556 only to the 10 stage-1 call sites (matched by return address) and to the pill
  provider's `init` (a one-shot token owned by the calling thread), behind a once-decided latch. Every other direct caller gets
  2532; the `SBUIIsSystemApertureEnabled` site makes that function true for all its SpringBoard
  callers, as on an island phone (RESEARCH.md §8.4). No
  flag-side hook (the Jindo flag is on natively), no MobileGestalt writes, and apps keep their
  current status bar.
- **Geometry layer**: `MSHookMessageEx` on `SBUISystemApertureLayoutMetrics`: `sensorRegionSize` =
  161.333 × 33.667 pt, `minimumScreenEdgeInsets.top` = 0 (other edges unchanged).
  `interSensorRegionInWindowSpace` is not hooked in stage 1. The idle island is then exactly the notch rect
  `{{114.333, 0}, {161.333, 33.667}}`.

Steps:

1. Create `tweak/` (Theos subproject, shared `mk/toolchain.mk`) with the guard, resolution and
   fingerprint checks, and no hooks yet. Build and verify locally. **Done.**
2. Add the enable layer, then the geometry layer, exactly as in RESEARCH.md §8.4–§8.5. **Done.**
3. A tweak-specific package check, `scripts/verify-tweak-package.sh` (`verify-package.sh` stays the
   probe's strict read-only check), and the host test `scripts/test-tweak-rules.sh`. **Done.** Council
   review. Review gate.
4. Supervised device test (each device action approved by the owner), against the acceptance list,
   in the staged order of DEVICE_TESTING.md §11.6.

The probe can stay in the repo as a development-only diagnostic.

**Acceptance on device (owner supervised):**

- [ ] Idle island is invisible and fits inside the notch.
- [ ] Timer Live Activity shows in compact, minimal and expanded states. *(Compact and expanded:
      passed in test 6, §8.17. Minimal, Lock Screen and cancel: still open.)* Expansion and collapse use the native
      animation and haptics.
- [ ] Now Playing, an incoming or ongoing call, and Emergency SOS are fully usable. Now Playing is not shown with a third-party music app on 0.1.4 or 0.1.5. Test 7 (RESEARCH §8.20) shows Now Playing is a Live Activity rendered by MediaRemoteUI, blocked like the timer was; the 0.1.6 activity-host proposal awaits approval.
- [ ] Face ID unlock works and the lock glyph animates correctly, with no duplicate glyph.
- [ ] Privacy indicators (camera and mic dots, recording indicator) stay visible and correct,
      including while the island is expanded. **Blocking**: by the plan's geometry an expanded island
      is expected to cover the classic dots (RESEARCH.md §8.7 risk 8); M1b is not accepted until
      that is fixed.
- [ ] No duplicate legacy status-bar pill (call, recording, location) next to the island.
- [ ] Banners, Notification Center/CoverSheet, Control Center and screenshots behave normally.
- [ ] Apps' status bars are unchanged (Split layout, no clipped content).
- [ ] Kill switch, crash guard (including recovery when tripped) and DynamicPeninsula refusal are
      each tested once.
- [ ] Rollback per DEVICE_TESTING.md is verified.

Contingency, only with evidence from the device test: remove a misbehaving stage-1 site from the
allowlist (it then gets stock 2532) if the island still works without it, or add a stage-2 site
(a tier-B row, RESEARCH.md §8.3 and §8.8) after its own review and a trace of its identity, callers
and 2556 branch (RESEARCH.md §8.7 promotion rule). A crash traced to a site that keeps 2532 in stage 1
is such evidence (RESEARCH.md §8.7 risk 9).
The first removal candidate is `c5834` (`_completeStartupAfterMainSceneConnect:`), which is
allowlisted on an untraced island-parity hypothesis (RESEARCH.md §7.7).

## M1b close-out

M1b stays open, and PR #3 stays open, until every acceptance item above passes on device
(DEVICE_TESTING.md §11.6, the remaining run in §11.14).
- The only code change planned before acceptance is the ClockAngel guard correction.
- Geometry stays as is for M1b unless a blocking item (privacy) fails.

1. **ClockAngel guard confirmation (P2, RESEARCH.md §8.16). Implemented in 0.1.5 (§8.18); awaiting
   its device test.** Confirmation 3 s after `ready` on the main queue, plus a 2-minute launch-rate
   tier.
   - Keep the three-launch trip rule.
   - Add a host test and one focused review.
   - Ship it as 0.1.5. Its only difference from 0.1.4 is this timing; the verifier and the hook scope
     are unchanged.
2. **Remaining device acceptance** (§11.14): Lock Screen, minimal, cancel, privacy indicators
   (blocking), status bar, Now Playing, calls, Face ID, system integration, the safety controls on
   both components, and rollback.
3. **Close-out record:** results and checksums in PR #3, then merge after the owner accepts.

## M2: polish (separate PR after M1b merges; each item needs evidence and approval before code)

Goal: an interface adapted to the notch, not an iPhone 14 Pro island moved up. In priority order:

1. **Privacy indicators stay visible** in every island state.
2. **Status-bar clearance:** time and battery around the notch.
3. **Expanded controls positioned** for the wider notch.
4. **Notch curvature:** the idle and compact shapes follow the notch outline.
5. **Resolve the observed Auto Layout conflicts** (RESEARCH.md §8.17).

Work items:

1. **Expanded layout on the wider notch.** The expanded timer's buttons overflow the space left of
   the 161.333-pt obstructed area by about 19 pt (RESEARCH.md §8.17).
   - Measure on device with screenshots.
   - Evaluate an expanded-mode obstructed width, or per-mode metrics, against the privacy-indicator
     constraint.
   - It must stay in the geometry layer: no new capability hook.
2. **Compact and idle shape.** Make them follow the notch outline (the "ears"), with shadow and blend.
   The compact view is 166 × 35 against a 161.333 × 33.667 notch (test 6).
3. **Classify the new error lines** (`Snapshot failed`, CoreGraphics invalid context, singular
   matrix) against a stock island log.
4. **Orientation, Reachability, and the always-on wallpaper dim state.**
5. **Optional preferences**, kept minimal.

## Out of scope

- Other devices or firmware.
- Rootful.
- App-side UIKit changes.
- Persistent MobileGestalt edits.
- Independently re-implementing activity types.
