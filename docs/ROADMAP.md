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
- [x] Timer Live Activity shows in compact, minimal and expanded states. *(Tests 6 and 8.)* Expansion and collapse use the native
      animation and haptics.
- [ ] Now Playing, an incoming or ongoing call, and Emergency SOS are fully usable. Now Playing passes on 0.1.6 (device test 8, RESEARCH §8.21); calls and SOS untested.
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

## M1b close-out (done, 2026-12-13)

Device test 8 on 0.1.6 passed every functional check (RESEARCH §8.21):
- Music and the third-party app: Now Playing compact and expanded, with native artwork, waveform and
  controls;
- the Clock timer, and the timer and music together (detached minimal island);
- the Lock Screen and Control Center media players.

0.1.6 is the known-good baseline: tag `m1b-0.1.6-baseline`, with the `.deb` in
`diagnostics/release/baseline-0.1.6/`. Under the simplified policy (AGENTS.md), the unchecked items
above are no longer merge blockers. They carry into M2 or are fixed when a regression is observed.
**Privacy indicators are still unverified**; nothing suppresses them on purpose.

## M2: notch-adapted island (separate PR)

Goal: an island that looks designed for the notch, not an iPhone 14 Pro island moved up. Keep
Apple's rendering, animations and interaction; change geometry only, in the SpringBoard geometry
layer, with no new capability hooks. Priorities:

1. Island shape and curvature matching the physical notch.
2. Status-bar overlap, especially with two activities (the detached minimal island).
3. Expanded timer controls intersecting the notch (RESEARCH §8.17: the buttons need about 19 pt more).
4. Compact and expanded positioning, spacing and animations.
5. Auto Layout conflicts and the new SpringBoard error lines (§8.17), as they relate to 1–4.

Progress:
- [x] 0.2.0: notch shape and layout logging. Device test 9: shape unchanged (background views are
  re-parented outside the container), metrics and frames logged (RESEARCH §8.22).
- [x] 0.2.1: shape applied to the re-parented background layers. Device test 10: shape changed;
  remaining issues in RESEARCH §8.23.
- [x] 0.2.2: notch silhouette (top extension, concave ears, banded outline and shadow), compact
  width cap 274 pt, stable-launch guard clearing. Device test 11: top attaches; sides read as an
  S-curve.
- [x] 0.2.3: three-section sides (ear, straight edge, smaller bottom radius), expanded timer buttons fit
  left of the notch, compact cap removed. Device test 12: silhouette better; buttons became diamonds.
- [x] 0.2.4: circular timer buttons, silhouette limited to island-sized layers, read-only status-bar
  runtime log. Device test 13: buttons square after reopening; slight indentation at the ear.
- [x] 0.2.5: silhouette aligned to Apple's fill, outline fade-in below the ears, circular layers follow
  the button size, diagnostics consolidated. Device test 14: better; buttons circular over repeated
  expansions; idle bottom corners sharper than the notch.
- [x] 0.2.6: notch-template geometry (ear 6.733, bottom 22.444, circular) at every size, using
  extended native background layers. Device test 15: pass; visual baseline (tag
  `m2-0.2.6-visual-baseline`). Silhouette frozen unless a concrete defect is found.
- [x] 0.2.7: status bars make room for the compact island. SpringBoard publishes the island span; a
  UIKit status-bar dylib widens the notch provider's cutout in every app (RESEARCH §8.28). Device
  test 16: no effect (hook target and notify state lifetime, §8.29).
- [x] 0.2.8: status-bar hook on the guide setter, persistent notify state, no edge reserve. Device test
  17: no change; apps never build a notch status bar, and the time region is not tied to the cutout.
- [x] 0.2.9: SpringBoard moves the status bar's own regions around the island (app dylib removed,
  RESEARCH §8.30). Device test 18: first visible move, but the wrong guides; the time left the screen.
- [x] 0.2.10: SpringBoard moves the item views by their measured frames, clamped on screen, fading icons
  that do not fit, in step with the island's animation (RESEARCH §8.31). Device test 19: works after
  a respring, then Apple's item updates erase it; the idle pop moves the time.
- [x] 0.2.11: shifts composed with Apple's display-item transform and alpha, re-placed on region updates,
  cosmetic island animations ignored (RESEARCH §8.32). Device test 20: every item disappeared;
  reverted.
- [x] 0.2.12: back to 0.2.10's view-level placement with Apple's values as the base, re-placed on region
  updates, cosmetic animations ignored (RESEARCH §8.33). Device test 21: pass (music, short and long
  timers; time and battery fully visible); status-bar baseline (tag `m2-0.2.12-statusbar-baseline`).
  Status-bar architecture frozen.
- [x] 0.2.13: the Focus icon beside the time may fade when a long timer leaves no room (RESEARCH
  §8.34). Device test 22: pass.

## M2 close-out (done, 2026-12-14)

- Device test 22 passed on 0.2.13: Focus fix, status-bar positioning and existing island features.
- Baselines: `m2-0.2.6-visual-baseline` (silhouette), `m2-0.2.12-statusbar-baseline` (status bar),
  `m2-0.2.13-baseline` (release; package in `diagnostics/release/baseline-0.2.13/`).
- PR #4 merged. Next: M3, more native Dynamic Island features (separate PR).

## M3: more native Dynamic Island features (separate PR)

Goal: the native features an island phone has: AirPods connections, charging, silent mode, calls,
Maps navigation, Face ID, third-party Live Activities. Open the shared activation paths (RESEARCH
§8.35), not each feature. Geometry and the status bar stay as in the M2 baselines.

- [x] 0.3.0: gate map (SpringBoard, read-only) and client discovery (observe-only in every process
  that loads SpringBoardUIServices). Test 23: gates attributed (RESEARCH §8.36).
- [x] 0.3.1: lock element, silent mode and charging sites promoted; Maps and BluetoothUIService enabled;
  no earlier latch (the pre-latch callers are proximity set-up). Test 24: all pass except AirPods
  (wrong path) and status-bar items disappearing (RESEARCH §8.37).
- [x] 0.3.2: BluetoothUIService path fixed (AirPods pass); status-bar state diagnostics. Test 25: Apple
  empties the status bars (RESEARCH §8.38).
- [x] 0.3.3: status-bar part diagnostics and a placement-off A/B switch. Test 26: placement off keeps
  the items; our shift triggers UIKit's item-frame overflow (RESEARCH §8.39).
- [x] 0.3.4: overflow check off while items are shifted. Test 27 passed: **M3 stability baseline**
  `m3-0.3.4-stability-baseline`.
- [x] 0.3.5: diagnostics removed, quiet observers; app zoom from the island. Test 28 passed except the
  third-party Live Activity, which Apple suppressed because the app's own PiP window was open (§8.41).
- [x] Third-party Live Activities: **deferred** to a later milestone, unverified (owner, §8.42).
- [x] 0.3.6: InCallService enabled (calls); time and battery fade under the wide charging/Focus alert;
  compact-limit diagnostics. Test 29: calls, screen recording, hotspot and the fade pass. The charging
  percentage is still clipped. The expanded call's speaker button sits under the notch (§8.43).
- [x] 0.3.7: client filter narrowed to the five proven processes, observers and discovery dumps removed.
  Test 30: passed except the charging digits; the compact-maximum hooks never ran (§8.44).
- [x] 0.3.8: compact-maximum hooks removed; one dump of the charging alert. Test 31 passed: **M3
  baseline** `m3-0.3.8-baseline` (§8.45).
- [x] AirDrop: **deferred**. AirDropUI's own check refuses its ActivityKit activity and does not ask
  `SBUIIsSystemApertureEnabled` (§8.43).
- [x] Stuck silent-mode alert: **deferred**, Apple's manager stops reevaluating after an invalidation in
  a touch (§8.42). Workaround: lock and unlock.
- Not offered by this firmware's island: flashlight. Work through the pill path: screen recording,
  Personal Hotspot (test 29).

## M3 close-out (done, 2026-12-15)

- Device test 31 passed on 0.3.8: timer, music, calls (compact and expanded, controls), Maps, AirPods,
  silent switch, Face ID, app zoom, screen recording, status bar. Personal Hotspot passed in test 29.
- Baseline: `m3-0.3.8-baseline` (package in `diagnostics/release/baseline-0.3.8/`). The earlier
  `m3-0.3.4-stability-baseline` stays.
- Merged in PR #5. Next: M4, Settings and customization.

## M4: Settings and customization (separate PR)

- [x] 0.4.0: Settings pane (PreferenceLoader). Master switch; status bar: Adaptive Positioning, Fade Covered
  Icons; system activities: Charging, Silent Mode, Face ID, AirPods; Live Activities: Timers, Now Playing,
  Maps. Plus Respring, Reset to Defaults, version and source link. Defaults equal 0.3.8. No appearance
  or gesture options: nothing there is configurable without changing the approved geometry or Apple's
  behavior (RESEARCH §8.46).
- [x] Test 32 passed (DEVICE_TESTING §13.1, RESEARCH §8.46).

## M4 close-out (done, 2026-12-15)

- Device test 32 passed on 0.4.0: every Settings option, the master switch, Respring, Reset to Defaults,
  persistence, the kill switch and the regression run.
- Baseline: `m4-0.4.0-baseline` (package in `diagnostics/release/baseline-0.4.0/`). The M3 baselines stay.
- Merged in PR #6. Next: M5, the two High backlog items (charging percentage and expanded call button clipping).

## Backlog (owner priorities, 2026-12-15; the two High items are M5)

| Issue | Priority | Known | Next step |
| --- | --- | --- | --- |
| Charging percentage clipping | High | The alert is 310 pt (x 40–350) whatever the sensor size. Its trailing label (x 254.3–287.3, wants 33) and battery (289.3–331.3) are right-aligned, so the label's first 21 pt fall under the notch and the sensor shadow. `SBUISystemApertureLayoutMetrics maximumCompactSize` is not what sizes the alert (§8.44, §8.45). | Find where the 310 pt comes from (SystemApertureUI's own layout, or `SBPowerAlertElement`), then widen it by the notch's extra 36.33 pt. |
| Expanded call button clipping | High | The audio-route button (centre 277.2, 42.3; r 24.8) overlaps the notch at x 252–275.67, y 17.5–33.67. InCallService lays it out inside its own scene, and masks the notch-sized sensor's round end (§8.44). | Find how InCallService places its trailing buttons (expanded frame top, sensor rect), then give it room below or beside the notch. |
| Stuck silent-mode alert | Medium | After the alert's assertion expires during a touch, `SystemAperture:Manager` stops reevaluating until the lock (§8.42). Workaround: lock and unlock. | A safe entry point that re-runs the reevaluation, or show that it also happens on a 14 Pro. |
| Third-party Live Activities | Medium | The native ActivityKit path works. In test 28 Apple suppressed the activity because the same app's PiP window was open (§8.41). Unverified otherwise. | Test with a third-party app without PiP. |
| AirDrop integration | Low | AirDropUI logs "ActivityKit activity for AirDrop not supported on this device" and does not ask `SBUIIsSystemApertureEnabled` (§8.43). | Identify AirDropUI's capability check. |

## Out of scope

- Other devices or firmware.
- Rootful.
- App-side UIKit changes.
- Persistent MobileGestalt edits.
- Independently re-implementing activity types.
