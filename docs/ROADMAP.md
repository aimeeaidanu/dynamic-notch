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

Status: run 1 (with DynamicPeninsula) is analysed in RESEARCH.md §6. It answers the gate and
caching questions at the code-shape level and confirms the notch rect. Probe 0.0.3 for a clean run 2
is implemented and verified on the Mac (RESEARCH.md §6.7.1). The supervised run follows
DEVICE_TESTING.md §7.1 and needs the owner's approval for each device action.

## M1b: minimal native island in the notch

New `tweak/` package (`com.aimeeaidanu.dynamicnotch`), SpringBoard only.

- **Guard layer**, which runs completely in `%ctor` **before any hook is installed**. If any check
  fails, nothing is installed. Hooks that are installed but pass through while DynamicPeninsula runs
  are **not approved** (RESEARCH.md §6.8, §6.9).
  - exact target (iPhone14,7 / 16.4.1 / rootless);
  - kill-switch file;
  - crash counter, which disables the tweak after 2 consecutive unfinished launches;
  - fingerprint check of each hook target's prologue against the M1a values; on any mismatch, install nothing;
  - never coexist with DynamicPeninsula, and log a clear reason. The tweak's dylib name sorts after
    DynamicPeninsula's images, so its `%ctor` runs after they are loaded. It refuses if either is
    loaded or if its load-order self-check fails (RESEARCH.md §6.9, option 3; the residual risk of a
    later load is for the owner to decide at this gate).
- **Enable layer**: the smallest confirmed gate hook, using ElleKit `MSHookFunction` / `%hookf` inside
  `%ctor`. The hook covers SpringBoard-side gates only. No MobileGestalt writes, and apps keep their
  current status bar.
- **Geometry layer**: override `SBUISystemApertureLayoutMetrics` so the idle sensor
  region matches the notch (about 161.333 × 33.667 pt at y = 0, to be confirmed in M1a), with the minimum
  inset adjusted to match.

The probe can stay in the repo as a development-only diagnostic.

**Acceptance on device (owner supervised):**

- [ ] Idle island is invisible and fits inside the notch.
- [ ] Timer Live Activity shows in compact, minimal and expanded states. Expansion and collapse use the native
      animation and haptics.
- [ ] Now Playing, an incoming or ongoing call, and Emergency SOS are fully usable.
- [ ] Face ID unlock works and the lock glyph animates correctly.
- [ ] Privacy indicators (camera and mic dots, recording indicator) stay visible and correct.
- [ ] Banners, Notification Center/CoverSheet, Control Center and screenshots behave normally.
- [ ] Apps' status bars are unchanged (Split layout, no clipped content).
- [ ] Kill switch, crash counter and DynamicPeninsula refusal are each tested once.
- [ ] Rollback per DEVICE_TESTING.md is verified.

## M2: polish

- Make the idle and compact shapes follow the notch outline (the "ears"), with shadows and blend.
- Landscape and orientation behavior, Reachability, and the always-on wallpaper dim state.
- Tune the expanded layout margins for the wider notch.
- Optional preferences, kept minimal.

## Out of scope

- Other devices or firmware.
- Rootful.
- App-side UIKit changes.
- Persistent MobileGestalt edits.
- Independently re-implementing activity types.
