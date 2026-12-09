# Research findings (M0, M1a run 1)

Target: iPhone 14 (`iPhone14,7`), iOS 16.4.1 (20E252), Dopamine rootless, arm64e.

Labels used below:

- **CONFIRMED (16.4)**: seen in an iOS 16.4 artifact (SDK TBD export lists, 16.4 protocol dump).
- **CONFIRMED (other)**: seen directly in source code, a header dump or decompiled code for a
  *different* iOS version. The version is always named. These need a 16.4.1 check.
- **HYPOTHESIS**: inferred, or backed only by secondary sources.
- **PROBE**: the M0 probe is designed to settle this on the device. It is still open until a
  report is collected.

> [!IMPORTANT]
> No iOS 16.4 SpringBoard *class* headers or decompiles were available. developer.limneos.net
> returned HTTP 403 and was not bypassed. headers.cynder.me was unreachable. The 16.4 class-dump
> repo (lechium) has SpringBoard protocols only. Method *bodies* below come from iOS 17.6.1 and
> 18.2 decompiles. Exact 16.x selectors come from an open-source iOS 16.5 injector. Everything
> about 16.4.1 behaviour is therefore **PROBE** until the device report exists.
>
> The first device report (M1a run 1) is analysed in **§6**. Where §6 settles one of the items
> below, the item points to it.

## 1. Upstream projects and licenses

No upstream code is reused in this repository.

| Project | License | Approach | Relevance |
|---|---|---|---|
| [ethxnn88/VisibleIsland](https://github.com/ethxnn88/VisibleIsland) @ `85b14f94` | **none** (all rights reserved); commits `.deb` binaries | Does **not** enable the island. It assumes it was enabled through MobileGestalt (e.g. DynamicCowTS). It hooks `SBSystemApertureWindow -layoutSubviews` (moves the island to y=24 on iPhone14,7), hides `_SBSystemApertureMagiciansCurtainView`, removes `_SBGainMapView`, recolors `_SBSystemApertureContainerViewContentView`, edits `SBFTouchPassThroughView` subviews and overrides the `SBBannerWindow` frame | Shows the geometry/chrome classes that matter on notched phones |
| [verygenericname/DynamicNotLand](https://github.com/verygenericname/DynamicNotLand) @ `9cdc5c58` | **none** | For 14 Pro hardware. Hides the idle island through `SBSystemApertureController -systemApertureViewController:containsAnyContent:`, plus gain-map/curtain/container/haptics hooks | Content-state callback and haptics entry points |
| [matteozappia/DynamicCowTS](https://github.com/matteozappia/DynamicCowTS) @ `372fed47` | **GPL-3.0** | TrollStore app that **persistently** rewrites `CacheExtra["oPeik/9e8lQWMszEjbPzng"]` (ArtworkDeviceSubType) in `com.apple.MobileGestalt.plist` to 2556/2796. It also edits `IOMobileGraphicsFamily.plist` on XR/11 and kills backboardd | **Forbidden approach** for this project (persistent MobileGestalt write). Confirms that ArtworkDeviceSubType is the switch |
| [hxfuxyy/ios-macan `inject_island.m`](https://github.com/hxfuxyy/ios-macan/blob/main/userland/src/inject_island.m) | none listed | **In-process SpringBoard enabler for iOS 16.5.** Uses `MSHookFunction` (ElleKit/libsubstrate) on `SBFEffectiveArtworkSubtype`→2556 and `SBSEnableJindo`→YES. Hooks `SBUISystemApertureLayoutMetrics`, `UIScreen -_exclusionArea`, `+[UISDisplaySingleRectShape sb_thisDeviceDisplayShape]` and `+[_UIStatusBarVisualProvider_DynamicSplit height]` | Strongest evidence that architecture C (below) works on 16.x |
| [34306/mineland](https://github.com/34306/mineland) | MIT | Needs the island already enabled. Offsets `SBSystemApertureViewController.view`; orientation hooks | Reference only |
| [551UK/Dynamic-Island-Battery-Notch](https://github.com/551UK/Dynamic-Island-Battery-Notch) | none | Reads the capsule rect and corner radius from `SBSystemApertureContainerView` | Reference only |
| [khanhduytran0/DynamicPlayground](https://github.com/khanhduytran0/DynamicPlayground) | none | Builds a sandboxed island in an app with a fake window scene | Reference only |
| DynamicPeninsula (Limneos) | closed, paid | Island-like UI around the notch. Whether it reuses the native aperture is unknown (HYPOTHESIS) | Must not run alongside DynamicNotch. The probe reports whether it is loaded |

## 2. How the native island is switched on

### Confirmed

- **CONFIRMED (16.4)**: the gate-like C functions are exported. Sources: theos `iPhoneOS16.5.sdk`
  TBDs (contents are iOS 16.4, 20E238) and the xybp888 iOS 16.4 SDK TBDs.
  - `SBEnableJindo`: `SpringBoard.framework` (on 16.x the SpringBoard code lives in this private framework)
  - `SBSEnableJindo`, `SBSIsSystemApertureAvailable`: SpringBoardServices
  - `SBUIIsSystemApertureEnabled`: SpringBoardUIServices
  - `SBFEffectiveArtworkSubtype`, `SBFEffectiveHomeButtonType`, `SBFEffectiveDeviceClass`,
    `SBFEffectiveDisplayCornerRadius`: SpringBoardFoundation
  - `SBHScreenTypeForCurrentDevice`, `SBHScreenTypeLookup`: SpringBoardHome
  - `SBCreateSystemApertureMagiciansView`, `SBSAIsCustomLayout`,
    `SBSystemApertureLayoutDidChangeNotification`, `SBSystemApertureFramesKey`: SpringBoard
- **CONFIRMED (16.4)**: about 70 System Aperture classes exist in SpringBoard, including:
  - `SBSystemApertureController`, `SBSystemApertureViewController`, `SBSystemApertureWindow`,
    `SBSystemApertureContainerView`, `SBSystemApertureSettings`, `SBSystemApertureZStackPolicyAssistant`
  - `SBSystemApertureSceneElement`, `SBSystemApertureStatusBarPillElement(Provider)`,
    `SBSystemApertureElementAuthority`, `SBSystemAperturePresentableManager`
  - `SBSystemApertureCurtainViewController`, `SBSystemApertureWindowScene`,
    `SBSystemApertureAnimator`, `SBSystemApertureFluidAnimator`, `SBSystemApertureLongPress/ResizeGestureRecognizer`
  - `_SBSystemApertureMagiciansCurtainView`, `_SBGainMapView`, `_SBSystemApertureGainMapView`
  - `SBRecordingIndicatorSystemApertureElement`, `SBActivitySystemApertureElementObserver`,
    `SBSystemApertureProvidedContentElement`

  Elsewhere:
  - SpringBoardFoundation: `SBSystemApertureDefaults`
  - SpringBoardUIServices: `SBUISystemApertureLayoutMetrics`, `SBUIProudLockIconView`, `SBUISystemApertureCustomContentProvider`
  - SystemApertureUI: `SAUISystemApertureManager`, `SAUIElementViewController`, …
  - UIKitServices: `UISDisplaySingleRectShape`, `UISDisplayContext`
  - UIKitCore: `_UIStatusBarVisualProvider_Split1170_Wide`, `…_DynamicSplit`, `…_Phone`

  `SBSAContext` and `SBSAPreferences` (the iOS 17 layout engine) are **absent** in 16.4.
- **CONFIRMED (iOS 17.6.1 decompile)**: `SBSIsSystemApertureAvailable()` and
  `SBFEffectiveArtworkSubtype()` read ArtworkDeviceSubType from MobileGestalt **once** inside
  `dispatch_once` and cache it. `SBSIsSystemApertureAvailable` returns
  `subtype == 2556 || subtype == 2796`. `SBUIIsSystemApertureEnabled` uses the same set.
- **CONFIRMED (iOS 18.2 decompile)**: `-[SBSystemApertureController initWithWindowScene:]` and
  the scene/window creation methods return nil unless `SBFEffectiveArtworkSubtype()` is an island
  subtype. The window is named "Jindo Window". `SBSystemApertureDefaults.suppressDynamicIslandCompletely`
  can suppress the island.
- **CONFIRMED (iOS 16.5 open-source injector)**: forcing `SBFEffectiveArtworkSubtype`→2556 and
  `SBSEnableJindo`→YES from a SpringBoard tweak, with no MobileGestalt write, brings up the
  native island on 16.5.
- **CONFIRMED (iOS 17.6.1 decompile)**: other SpringBoard code also checks for 2556, so it changes
  behaviour when the subtype is faked:
  - `SBUIProudLockIconView` (Face ID lock glyph position)
  - `SBRecordingIndicatorManager` (privacy indicators move into the aperture)
  - `SBSystemApertureStatusBarPillElementProvider` (the legacy status-bar pill is disabled)
  - `CSDeviceDetermination` (CoverSheet layout)
  - `SBPlatformController`, `TPUIConfiguration`, `SBStatusBarStateAggregator`, and the flashlight, ringer and lock elements

### Hypotheses (open)

- HYPOTHESIS: on 16.4.1, `SBSystemApertureController` creation is gated by
  `SBFEffectiveArtworkSubtype()` as in 18.2. It could instead be gated by `SBSIsSystemApertureAvailable()`
  or `SBEnableJindo()`. **Run 1 (§6.3)**: the subtype comparison inside `-initWithWindowScene:` is
  read from disassembly (L2, with DynamicPeninsula). That the compared value comes from
  `SBFEffectiveArtworkSubtype` is still a hypothesis.
- HYPOTHESIS: `SBSEnableJindo`/`SBEnableJindo` are feature-flag checks
  (`os_feature_enabled(SpringBoard, Jindo)`) rather than hardware checks. **Run 1 (§6.2)**: this is
  supported for `SBSEnableJindo`. The live value of the flag is unknown.
- HYPOTHESIS: there is no separate "has Dynamic Island" MobileGestalt key; everything derives
  from ArtworkDeviceSubType. **Run 1 (§6.2)**: both caching gate blocks read only
  `ArtworkTraits` → `ArtworkDeviceSubType`.
- HYPOTHESIS: because the gates cache their result, hooks must be installed in the tweak
  constructor, before SpringBoard's first call. ElleKit loads tweaks before `UIApplicationMain`,
  so this should hold. **Refined by §6.8**: this applies only to a hook that changes a cached value
  (the global fallback). A call-site-scoped entry hook only has to precede the first
  aperture-creator call.
- CAVEAT for reading probe dumps: if DynamicPeninsula or another loaded tweak has already hooked a
  gate function or method, the probe reads the tweak's trampoline instead of Apple's code. Reading it is
  safe. The probe flags this itself: `[FOREIGN]` when the function or IMP lies outside Apple images
  (a swizzled method), `[HOOKED?]` when one of its first four instructions branches to non-Apple
  code (B, or BR/BRAA through LDR-literal, ADRP+ADD or ADRP+LDR). This is a heuristic and can miss
  other patch shapes. `DNPSymbolize` of the start address and of each branch also shows the owning
  image. Every result from a run with DynamicPeninsula loaded is labeled "with DynamicPeninsula".
  It is re-taken in a clean baseline (DEVICE_TESTING.md §7, separately approved) before it is used
  as a hook fingerprint.

## 3. Content, animation, gestures, haptics

- **CONFIRMED (16.4 TBD/protocols)**: content is element-based. SpringBoard registers elements
  (`-registerElement:` on `SBSystemApertureController` / `SAUISystemApertureManager`). Live
  Activities flow through `SBActivity*` → `SBActivitySystemApertureElementObserver` →
  `SBSystemApertureProvidedContentElement`. System elements have identifiers in
  SpringBoardUIServices (LiveActivity, Lock, Call, Timer, NowPlaying, …). Layout modes, transitions,
  animators (`SBSystemApertureAnimator`/`FluidAnimator`), gesture recognizers and the haptic
  feedback generator (`+[SBSystemApertureViewController _sharedFeedbackGenerator]`) all live
  inside the aperture stack.
- **HYPOTHESIS (strong)**: once the aperture controller exists in SpringBoard, every element type
  (Live Activities, calls, timers, Now Playing, Face ID, AirPods, charging, …) works without
  being reimplemented. ActivityKit has no separate hardware gate on iOS 16.1+ iPhones. This is
  the main reason for architecture C.

## 4. Geometry and status bar

- **CONFIRMED (iOS 17.6.1 and 18.2 decompiles; selectors confirmed for 16.5)**: island geometry is
  hard-coded in `SBUISystemApertureLayoutMetrics` and is not read from MobileGestalt.
  - `-sensorRegionSize` = 125 pt (125.333 on even pixel widths) × 36.667 pt
  - `-_minimumScreenEdgeInset` = 11.333 pt, which feeds `-minimumScreenEdgeInsets` (`NSDirectionalEdgeInsets`) and the top offset
  - `-interSensorRegionInWindowSpace` = a 9 pt gap between the camera and the Face ID sensors

  `SBSystemApertureViewController -minimumSensorRegionFrame`, the curtain view's `sizeThatFits:`
  and `-[SBSystemApertureController defaultIslandFrameInCoordinateSpace:]` all derive from these
  metrics. **This is the single override point for the notch rect.**
- **CONFIRMED (iOS 18.2 decompile)**: `+[_UIStatusBarVisualProvider_Split1170_Wide notchSize]` =
  161.333 × 33.667 pt. iPhone 14 screen = 390 × 844 pt @3x, so the derived notch rect is
  `{{114.333, 0}, {161.333, 33.667}}`. Mapping iPhone14,7 to `Split1170_Wide` is HYPOTHESIS.
  **Run 1 (§6.4)**: `UIScreen._exclusionArea` on the device is exactly this rect.
- **CONFIRMED (iOS 17.6.1 decompile; iOS 16.7 third-party RE note)**: the status-bar layout in every
  app is chosen from the display **exclusion area** that SpringBoard publishes through
  `UISDisplayContext` (`+[UISDisplaySingleRectShape sb_thisDeviceDisplayShape]`, which uses
  `SBHScreenTypeForCurrentDevice`). An exclusion rect with y > 0 selects the island provider
  `DynamicSplit` (53.667 pt tall). A notch rect at y = 0 selects `Split*` (47 pt). If no `Split*`
  class matches while the Jindo flag is on, the result is the red "rdar://45025538" bar.
- HYPOTHESIS: faking the subtype only inside SpringBoard falls back to screen type D53
  (390 × 844) because no exact 390 × 844 + 2556 entry exists. The exclusion area then stays the real
  notch, so apps keep their normal notch status bar. That is the desired behaviour. `UISDisplayContext.artworkSubtype`
  may still publish 2556 to apps. **Run 1 (§6.4)** has the run-1 `UIScreen` values (with
  DynamicPeninsula; `_artworkSubtype = 0` stays open until run 2). The effect after a hook is an M1 check.

## 5. Dopamine, ElleKit and packaging

- **CONFIRMED** ([Dopamine README](https://github.com/opa334/Dopamine)): Dopamine supports iOS 15.0–16.5.1 on
  arm64e, is rootless (`/var/jb`) and is **semi-untethered**: a reboot returns to stock iOS.
- **CONFIRMED** ([theos.dev/docs/rootless](https://theos.dev/docs/rootless),
  [arm64e deployment](https://theos.dev/docs/arm64e-deployment)): `THEOS_PACKAGE_SCHEME=rootless`
  sets `/var/jb`, `iphoneos-arm64` and `@rpath`. Rootless arm64e requires the new (iOS 14+)
  arm64e ABI, and only Apple's macOS ld64 can produce it. The CLT ld64 qualifies (see TOOLCHAIN.md).
- **CONFIRMED (Dopamine source)**:
  - The app's **Tweak Injection** toggle writes `/var/jb/basebin/.safe_mode`. While that file exists, systemhook skips injection.
  - Processes spawned with `_SafeMode=1`/`_MSSafeMode=1` are not injected.
  - The launchd watchdog hook turns a userspace panic into a userspace reboot and touches `.safe_mode`.
- No evidence was found for a "hold Volume Up" safe mode on Dopamine. Do not rely on one.
- **CONFIRMED (ios-macan source)**: ElleKit provides the Substrate API (`MSHookFunction`,
  `MSHookMessageEx`) as `/var/jb/usr/lib/libsubstrate.dylib` / `libellekit.dylib`.

## 6. M1a run 1: device report (with DynamicPeninsula)

The raw report stays in `diagnostics/` (gitignored) and is not committed. Its sha256 is
`922b737d4ffd64980308cbc7a92b7e6e5e66540b0cc66d099e73003bb0ee20be`. Everything in this section comes
from a run **with DynamicPeninsula** loaded. Each finding names its evidence level from
DEVICE_TESTING.md §8.1 (L1 symbol presence, L2 inferred signature, L3 confirmed signature, L4 runtime
behavior).

- **"L2 (read)"** means the control flow and register use were read from `scripts/disasm-words.sh`
  output of the dumped words.
- This is still L2, not L3. L3 needs a clean run, the instruction words written up here and, for C
  functions, an agreeing caller. Run 2 provides these (§6.7).
- The identities of the import stubs these functions call are unresolved (§6.2).

No finding here counts as a hook fingerprint. Fingerprints need the clean run (§6.7).

### 6.1 Run validity

- **CONFIRMED (L4)**: probe 0.0.2 ran once, at `2026-12-09 20:39:48 +0000`. The summary reads
  `completed=1 systemApertureWindowPresent=0 sectionsMs=96`.
  - Per-section times: environment 2 ms, gate symbols 64 ms, manifest 1 ms, focus dumps 7 ms,
    aperture class names 20 ms, live state 1 ms.
  - 96 ms is inside the 250 ms policy (DEVICE_TESTING.md §8.2). The report write is not included.
- **CONFIRMED (L4)**: the device identity matches the exact target.
  - `hw.machine=iPhone14,7`, `hw.model=D27AP`, `kern.osversion=20E252`, iOS 16.4.1.
  - `/var/jb` resolves into the preboot procursus directory (rootless Dopamine).
  - MobileGestalt reports `ProductType`, `ProductVersion` and `BuildVersion` to match.
  - MobileGestalt `ArtworkTraits.ArtworkDeviceSubType = 2532`. A direct query for the key
    `ArtworkDeviceSubType` returns `(null)`, so that key is only reachable through `ArtworkTraits`.
- **CONFIRMED (L1)**: the runtime manifest found all 51 classes. It found 54 of 56 selectors.
  - Missing on 16.4.1: `-[SBSystemApertureDefaults suppressDynamicIslandCompletely]` (seen in the
    18.2 decompile) and `-[SBSystemApertureViewController _handleImpactFeedbackAction:]`.
  - The 18.2 "suppress completely" switch therefore does not exist on this firmware.
- **CONFIRMED (L4)**: the relevant injected images are ElleKit, Choicy (`Choicy.dylib`, `ChoicySB.dylib`),
  `DynamicPeninsula.dylib` and `DynamicPenUIKit.dylib`. Other tweaks loaded in SpringBoard are not
  listed here. Of DynamicPeninsula's two images, the probe tagged only `DynamicPeninsula.dylib` as
  `[RELEVANT]` (§6.7, item 8).

### 6.2 Gate functions

| Function | 16.4.1 behavior | Cached | Level |
| --- | --- | --- | --- |
| `SBSEnableJindo` (SBS) | Loads `x0 = "SpringBoard"`, `x1 = "Jindo"` and tail-branches to import stub `0x1c5649b00` | no | L2: the stub is assumed to be `_os_feature_enabled_impl` (two domain/feature C strings, no other arguments) |
| `SBSIsSystemApertureAvailable` (SBS) | `dispatch_once`, then `ldrb` of a cached byte | **yes** | L2 (read) |
| its once-block | `if (stub_1c5649b00("SpringBoard","Jindo")) { t = MGCopy…(CFSTR("oPeik/9e8lQWMszEjbPzng"), 0); if (t) { v = stub(t, CFSTR("ArtworkDeviceSubType")); if (v) sub = (int)[v …]; } byte = (sub == 2556 \|\| sub == 2796); }`. `sub` is a 64-bit static (`str x8, [x21, #0x58]` at +0x6c, reloaded at +0x7c; page from `adrp x21` at +0x3c). The lookup is a two-argument C call (`x0 = t`, `x1` = the CFString), probably `CFDictionaryGetValue` | n/a | L2 (read) |
| `SBUIIsSystemApertureEnabled` (SBUI) | Outside SpringBoard (`mainBundle.bundleIdentifier` is not `com.apple.springboard`): tail-calls stub A. In SpringBoard: `sub = stub B(); if (sub == 2796 \|\| sub == 2556) tail-call stub C; else return 0` | **no** | L2 (read); stubs A, B and C are unresolved |
| `SBFEffectiveArtworkSubtype` (SBF) | `dispatch_once`. The block runs the same MG `ArtworkTraits` copy and two-argument lookup as the SBS block, then stores the sign-extended 32-bit result of a selector call on the value into a static | **yes** | L2 (read) |
| `SBFEffectiveDisplayCornerRadius` (SBF) | `dispatch_once`; the block reads MG `DeviceCornerRadius` | yes | L2 |
| `SBHScreenTypeForCurrentDevice` (SBH) | `dispatch_once`, then `_SBHScreenTypeLookup` | yes | L2 |
| `SBEnableJindo` (SpringBoard) | First instruction: `b 0x201f76b10` (word `1598a677`). The probe stops reading at that branch, so a one-instruction body is inferred, not shown | n/a | L2, see below |

- **CONFIRMED (L2 read, with DynamicPeninsula)**: the once-block in `SBSIsSystemApertureAvailable`
  first calls the same stub (`0x1c5649b00`) with the same `"SpringBoard"`/`"Jindo"` arguments that
  `SBSEnableJindo` tail-calls. If that call returns 0 (`cbz w0` at +0x28), the block skips everything,
  and the block writes neither the cached byte nor the `sub` static. Both then keep their initial
  values, which are presumably zero (static storage), not shown. This feature-flag
  precondition is **new compared with the 17.6.1 decompile**, which has only the subtype test.
- **CONFIRMED (L4)**: at probe time the `SBFEffectiveArtworkSubtype` once-predicate had already
  run, and the cached value is **2532**. So the SBF cache that SpringBoard reads holds the real
  subtype. Whether DynamicPeninsula changes the subtype elsewhere is not covered by this.
- **CONFIRMED (L4)**: the `SBSIsSystemApertureAvailable` and `SBHScreenTypeForCurrentDevice`
  predicates had also run. They print the same value as the done `SBFEffectiveArtworkSubtype`
  predicate. The code compares it with −1 (`cmn x8, #1`), and `DNPDescribeLoadedValue`
  mis-symbolizes it as ``systemhook.dylib`gJBServerCustomPort+…``.
  - The probe did not read the cached `SBSIsSystemApertureAvailable` result byte or the `sub` static,
    for two separate reasons:
    - The byte (`adrp` at +0x1c, `ldrb` at +0x20, with no call in between) was missed because
      0.0.2's `DNPTrackInstruction` annotates only 64-bit `LDR Xt`, not `LDRB`/`STRB` or `STR`.
    - The `sub` static was missed because `DNPDecode` clears every tracked page on a `bl`, including
      the callee-saved `x21`.
- HYPOTHESIS (strong; L2 read): inside SpringBoard, `SBSIsSystemApertureAvailable()` is **NO**.
  - If the flag call returns 0, the block stores nothing and the byte stays 0.
  - If it returns non-zero, `sub` is the MobileGestalt subtype. The same `ArtworkTraits` lookup in
    the SBF block cached 2532 (L4), so the byte is again 0.
  - Item 3 of §6.7 reads the byte directly.
  - §6.8 does not change this gate. Whether native element plumbing depends on it is an M1b risk
    (§6.8).
- **CONFIRMED (L4)**: the `SBFEffectiveDisplayCornerRadius` predicate was 0. Nothing had called it yet.
  The cached `SBHScreenTypeForCurrentDevice` value was **17**.
- HYPOTHESIS (strong): the `[HOOKED?]` flag on `SBEnableJindo` is a **false positive**.
  - Its target `0x201f76b10` is 16-byte aligned and lies inside the range `0x201f74b70…0x201f78670`
    (32 distinct targets).
  - SpringBoard's ordinary, unflagged calls also go there, including the most heavily used
    runtime-helper stubs (by call count).
  - That range is the dyld shared cache's stub area, which `dladdr` attributes to no image.
  - The branch reach also fits a stub. `b` encodes +0x66299dc (about 102 MiB). A `b` reaches only
    ±128 MiB, and from `SBEnableJindo` that window lies inside the shared region, where no tweak
    image or trampoline can be mapped. Item 1's `_dyld_get_shared_cache_range()` check confirms this
    on the device.
  - The simplest reading is `SBEnableJindo() { return SBSEnableJindo(); }` as a tail call through an
    import stub.
  - The probe's heuristic treats "not in any image" as non-Apple, which causes the flag.
  - It stays a hypothesis until the stub at `0x201f76b10` is resolved (§6.7, item 1). A clean run
    showing the same word would only rule out DynamicPeninsula patching `SBEnableJindo`. It would not
    show where the branch goes.
- Every `0x201f7xxxx` (SpringBoard), `0x1c56xxxxx` (SBS/SBF), `0x1d8eaxxxx` (SBUI) and
  `0x1fb1axxxx` (SBH) target that the report calls "not in any image" is read the same way: a
  shared-cache stub, not evidence of a hook. The same applies to the `__stack_chk_guard` and
  `_dispatch_main_q` GOT slots shown outside any image.
- **CONFIRMED (L4, probe behavior)**: probe 0.0.2's `DNPResolveStub` already decodes the
  `ADRP+LDR+BR*` and `ADRP+ADD+LDR+BR*` stub shapes.
  - It resolved the in-image `__auth_stubs` (for example every `dispatch_once` stub).
  - It returned nothing for every shared-cache target above.
- HYPOTHESIS: those shared-cache stubs use a different shape. `DNPResolveStub` also returns nothing
  when a read fails or a pointer slot is zero. Item 1's raw-word logging settles which case applies.
  The `0x1c56…`/`0x201f7…` ranges lying inside the shared cache is likewise an assumption until item 1
  checks them against `_dyld_get_shared_cache_range()`.

### 6.3 Gate consumers in SpringBoard

All five consumers call the same SpringBoard import stub, `0x201f76300` ("stub S" below), and
compare its result with 2556/2796. None of them carries `[FOREIGN]` or `[HOOKED?]`.

| Method (type encoding) | What it does with stub S | Level |
| --- | --- | --- |
| `-[SBSystemApertureController initWithWindowScene:]` (`@24@0:8@16`) | Builds its state first (domain, defaults observers for `alwaysShowSystemApertureOnClonedDisplays`/`…InSnapshots`), then at +0x1d8: `x0 = S(); x8 = (x0 == 2796 \|\| x0 == 2556) ? self : nil; return objc_retain(x8)`. On 2532 it returns nil. | L2 (read) |
| `-createHighLevelSystemApertureWindowWithWindowScene:` (`v24@0:8@16`) | +0x2c: if `S()` is neither 2796 nor 2556, branch to the end. Otherwise create the `SBSystemApertureWindowScene` / `SBSystemApertureWindow` ("Jindo Window"), `SBSystemApertureViewController`, scene hoster, layout monitor server and portal source. The dump stops at the 160-instruction cap (+0x27c), so the exit after +0x280 and the `cbnz` path to +0x2ac are not seen. | L2 (read) |
| `-createHighLevelWindowSceneWithDisplayConfiguration:` (`v24@0:8@16`) | +0x20: same early exit. Otherwise create an `SBSystemApertureSceneSpecification` scene named "SystemAperture". | L2 (read) |
| `-[SBSystemApertureStatusBarPillElementProvider init]` (`@16@0:8`) | `if (!SBEnableJindo() \|\| (S() != 2556 && S() != 2796))` → `NSAssertionHandler` with "Nope. You cannot do this without this feature being enabled and being on a Jindo device." | L2 (read) |
| `+[UISDisplayContext sb_embeddedDisplayDefaultContext]` (`@16@0:8`) | +0xa4: passes `S()` straight to a setter on the mutable display context (selector unresolved; probably `setArtworkSubtype:`). | L2 |

- **CONFIRMED (L2 read, with DynamicPeninsula)**: on 16.4.1 the only gate-function test in the
  dumped bodies of the native aperture controller's init, its window creator and its window-scene
  creator is stub S being 2556 or 2796.
  - None of them calls `SBEnableJindo` or `SBSIsSystemApertureAvailable` directly.
  - Most of their other callees are unresolved stubs.
  - The window creator also branches on other state:
    - on the `_auxillarySuperHighLevelWindow` ivar (`ldr [x19, #0x8]`, then `cbnz` to +0x2ac at
      +0x44), so the curtain-window state changes its path;
    - on `cbz x22` to +0x2e8 at +0x160.
- **CONFIRMED (L2 read, with DynamicPeninsula)**: the status-bar pill provider needs **both**
  `SBEnableJindo()` and stub S. If either is false it raises an assertion, which would take down
  SpringBoard. Any enabler that makes its caller construct it must make both true.
- HYPOTHESIS (strong): stub S is `SBFEffectiveArtworkSubtype`.
  - It is compared with artwork subtypes at every call site.
  - It takes no arguments.
  - The 18.2 decompile names `SBFEffectiveArtworkSubtype` at the same place in `-initWithWindowScene:`.
  - Not yet resolved on 16.4.1 (§6.7, item 1).
- HYPOTHESIS: the pill provider is created inside the window creator's flow.
  - `SBSystemApertureController` has an ivar `_legacyStatusBarPillElementProvider` (`@64`) and
    three methods: `-_configureBacklightEnvironmentSceneProviderIfNecessary`,
    `-_configureLegacyStatusBarPillElementProviderIfNecessary` and `-_configureNoticeManagerIfNecessary`.
    All three are `v16@0:8`.
  - `-createHighLevelSystemApertureWindowWithWindowScene:` makes three zero-argument calls on
    `self` at +0x1a8…+0x1bc (`mov x0, x19; bl <in-image stub>`).
  - Reading these as the three `_configure…IfNecessary` messages is a hypothesis.
  - If it is right, a design that forces only the window creator's stub S result would reach the pill
    provider's `init`. There, stub S still returns 2532 and the assertion fires (§6.8).
- OPEN: who creates `SBSystemApertureController` and the pill provider, and under which condition.
  - Candidates: `-[SpringBoard systemApertureControllerForMainDisplay]`,
    `-[SBEmbeddedDisplayWindowSceneDelegate _configureForConnectingWindowScene:windowSceneContext:]`
    and `-_configureLegacyStatusBarPillElementProviderIfNecessary`.
  - The controller also has `-createSuperHighLevelCurtainWindowSceneWithDisplayConfiguration:` and
    `-createSuperHighLevelCurtainWithWindowScene:`, which were not dumped.

### 6.4 Geometry and layout selectors

| Value (UIScreen in SpringBoard) | Observed (L4) | Expectation |
| --- | --- | --- |
| `bounds` / `nativeBounds` / scale | 390 × 844 pt / 1170 × 2532 px / 3.0 | matches |
| `_exclusionArea` | `UISDisplaySingleRectShape` `{{114.333, 0}, {161.333, 33.667}}` | **matches** the §4 notch rect exactly |
| `_displayCornerRadius` | 47.33 pt | none recorded |
| `_peripheryInsets` | `{32, 0, 32, 0}` | none recorded |
| `_artworkSubtype` | **0** | 2532 expected; see below |

- **CONFIRMED (L4)**: the notch exclusion rect is `{{114.333, 0}, {161.333, 33.667}}` pt (x
  114.333 = (390 − 161.333) / 2, y = 0). This is the target idle-island rect for M1b.
- OPEN: `-[UIScreen _artworkSubtype]` (`Q16@0:8`) returned 0, although `SBFEffectiveArtworkSubtype`
  caches 2532. Not explained. It may simply not be populated for the main screen in SpringBoard, or
  something loaded may change it. Run 2 excludes only DynamicPeninsula, so it cannot fully decide
  this. Item 6 dumps `-[UIScreen _artworkSubtype]` to show where the value comes from.
- **CONFIRMED (L1/L2)**: `SBUISystemApertureLayoutMetrics` on 16.4.1:
  - `-sensorRegionSize` (`{CGSize=dd}16@0:8`): two calls produce a BOOL (an import stub, then an SBUI
    selector stub, possibly a "large phone" test). Width = `BOOL ? const[+0x768] : const[+0x760]`,
    height = `const[+0x770]`.
  - `-_minimumScreenEdgeInset` (`d16@0:8`): returns `const[+0x7b0]` (`adrp; ldr d0; ret`, 12 bytes).
  - `-interSensorRegionInWindowSpace` (`{CGRect=…}16@0:8`): x = `BOOL ? 232.0 : const[+0x778]`, y
    from a method on self, width = 9.0, height = `const[+0x770]` (the sensor height).
  - The probe does not print the `__const` doubles (§6.7, item 2). The 17.6.1/18.2 values from §4 are
    likely but unconfirmed for 16.4.1.
- **CONFIRMED (L1)**: `-minimumScreenEdgeInsets` (`{NSDirectionalEdgeInsets=dddd}16@0:8`),
  `-_inertSize` (`{CGSize=dd}16@0:8`), `+sharedInstanceForEmbeddedDisplay`,
  `-[SBSystemApertureViewController minimumSensorRegionFrame]`,
  `-[SBSystemApertureController defaultIslandFrameInCoordinateSpace:]` and
  `+[_UIStatusBarVisualProvider_Split1170_Wide notchSize]` exist.
- HYPOTHESIS: `-minimumSensorRegionFrame` takes its top inset from `-minimumScreenEdgeInsets`.
  - At +0xe8 it calls an in-image stub and keeps the first returned double (`fmov d11, d0`), which
    would be `.top`.
  - How `-minimumScreenEdgeInsets` uses `-_minimumScreenEdgeInset` is not dumped (§6.7, item 6).

### 6.5 Live state and interference

- **CONFIRMED (L4)**: one `SBWindowScene` with 16 windows, none of them an `SBSystemApertureWindow`.
  `SpringBoard._activitySystemApertureElementObserver` is nil. The native aperture is **not running**.
- HYPOTHESIS: DynamicPeninsula draws its island itself, without the native aperture. This is an
  inference from the missing aperture window, not an observation.
- **CONFIRMED (L4)**: none of the inspected gate functions, once-blocks or gate-consuming methods
  is `[FOREIGN]`. The only `[HOOKED?]` is `SBEnableJindo` (§6.2, likely a false positive).
- **CONFIRMED (L4)**: besides `DynamicPeninsula.dylib` and `DynamicPenUIKit.dylib`, one more
  non-Apple image in the run-1 list appears from its name to belong to DynamicPeninsula's licensing.
  It is named only in the private report. A Choicy exclusion of the two DynamicPeninsula images may
  leave it loaded, so the run-2 analysis judges cleanliness with that image in mind.
  - Scope of the automated check (`DNPCheckForeignCode`):
    - `[FOREIGN]` means the function start lies outside every Apple image.
    - `[HOOKED?]` means one of the first four instructions branches out of Apple code. The check only
      knows two shapes: a `b` imm26, or `br`/`braa*` through a register loaded by LDR (literal),
      ADRP+ADD or ADRP+LDR.
  - It misses these patch shapes: MOVZ/MOVK+BR, ADR+BR, LDRAA-based loads, BLR, sequences longer
    than four instructions, and patches deeper in a function.
  - It also misses stack-block bodies (the `sb_thisDeviceDisplayShape` block was not dumped),
    swizzles of other selectors (the manifest does not check IMP owners) and C-level hooks on
    imports such as `MGCopyAnswer`.
  - **CONFIRMED (offline disassembly of the dumped words)**: a manual check covered the first six
    instructions of all 29 dumped functions. They contain no MOVZ/MOVK+BR, ADR+BR, BR/BRAA*, BLR or
    LDRAA sequence. Two direct `b` instructions occur: `SBEnableJindo`'s first instruction and
    `SBSEnableJindo`'s tail `b` at +0x10. The latter escaped `[HOOKED?]` only because the automated
    check looks at four instructions. One MobileGestalt block sets up an argument with
    `movz x1, #0`, followed by a direct `bl` and no indirect branch.
- Conclusion: **no evidence that DynamicPeninsula touches the native gates or the aperture
  classes, but interference is not excluded.**
  - The cached subtype 2532 and the missing aperture window both fit a tweak that draws its own UI.
  - `UIScreen._artworkSubtype = 0` is the one unexplained value.

### 6.6 What run 1 settles for M1a

| ROADMAP M1a question | Answer from run 1 | Status |
| --- | --- | --- |
| Which gate creates `SBSystemApertureController`? | Stub S (subtype ∈ {2556, 2796}) inside `-initWithWindowScene:` and the two creators. Among the dumped methods, only the pill provider needs `SBEnableJindo`. | Shape read (L2); stub identity, the creator and the pill-provider path are open |
| Do gates cache? | `SBFEffectiveArtworkSubtype` and `SBSIsSystemApertureAvailable` use `dispatch_once`. `SBUIIsSystemApertureEnabled` does not. A hook that changes a cached value must be in place before the first call; a call-site-scoped entry hook only before the first aperture-creator call (§6.8). | Read from disassembly (L2); L3 after run 2 |
| Layout selectors and encodings | Present, with encodings. The constants are not dumped. | Partly |
| Notch rect and corner radius | `{{114.333, 0}, {161.333, 33.667}}`, 47.33 pt | Confirmed (L4) |
| Clean hook fingerprints | Not available from a run with DynamicPeninsula | Open, needs run 2 |

### 6.7 Run 2 proposal (needs owner approval; not implemented)

Run 2 is needed. The reasons:

- ROADMAP M1a step 3 requires fingerprints from a clean baseline.
- `SBEnableJindo`'s `[HOOKED?]` flag is unresolved.
- Stub S, the feature-flag stub and the SBUI stubs are unresolved.
- The live Jindo feature-flag value is unknown.
- The aperture creator and the pill-provider path, a possible crash path, are unknown.
- The layout constants are missing.

Proposed probe 0.0.3. It stays read-only, with no new calls into gate code. Items 1–3 and 5–8 are
mandatory, because M1b depends on each of them. Item 4 is optional corroboration.

**Budget.** The whole report must stay inside the 250 ms `sectionsMs` policy
(DEVICE_TESTING.md §8.2). Run 1 used 96 ms. Every new section checks the clock. Item 7 runs last and
stops at a total of 200 ms, printing `truncated`. Its captured sites are already logged by then.

**Output policy.** As in DEVICE_TESTING.md §4.1, nothing prints absolute addresses of code inside
an image.
- Stub matches print the matched symbol name, such as `-> SpringBoardFoundation`SBFEffectiveArtworkSubtype`.
- Sites print `image`+offset.
- Raw words of out-of-image stubs are allowed, because the policy already exempts code outside
  every image.

1. **Stub resolution (extend, not add).** 0.0.2's `DNPResolveStub` already handles the GOT shapes
   and failed on shared-cache stubs (§6.2). 0.0.3 adds the following:
   - For every out-of-image branch target in the dumped functions, check that the memory is
     readable, then log its first four raw words once per unique target. The shape can then always
     be decoded on the Mac.
   - Report whether each target lies inside `_dyld_get_shared_cache_range()` (a read-only query).
   - Decode further shapes: ADRP+ADD+BR/BRAA* with no LDR (the target comes from the immediates),
     one hop through a `b` imm26, and LDR (literal)+BR.
   - Look up `SBFEffectiveArtworkSubtype`, `SBSEnableJindo`, `SBSIsSystemApertureAvailable`,
     `SBUIIsSystemApertureEnabled` and `_os_feature_enabled_impl` with `dlsym`. The Mach-O symbol is
     `__os_feature_enabled_impl`, so the `dlsym` name keeps one leading underscore. These are
     lookups only, with no calls.
   - Compare each resolved target with these pointers in process and print the matching name.
   - **`__objc_stubs` selectors.** An in-image `bl` into the owning image's `__TEXT,__objc_stubs`
     (bounds from that image's Mach-O header, found via `dladdr`'s `dli_fbase`; this covers
     SpringBoard, SpringBoardUIServices, SpringBoardServices and SpringBoardFoundation alike) is an
     `objc_msgSend$<sel>` stub. Read up to eight words and decode one of two forms:
     - `ADRP x1` + `LDR x1, [x1, #imm]`: the address is a `__objc_selrefs` slot. Read the pointer,
       PAC-strip it, then read the C string.
     - `ADRP x1` + `ADD x1, x1, #imm`: the address is already the selector's C string. Read it
       directly.
     - If a branch follows, print `-> objc_msgSend$<sel>`. Otherwise log the words once.
     - This names the window creator's three `self` calls at +0x1a8…+0x1bc, the
       `-minimumSensorRegionFrame` callee at +0xe8 and the messages in the new dumps, including
       those inside SpringBoardUIServices.
   - Feed resolved targets into the `[HOOKED?]` check. A target no longer counts only if it lies
     inside `_dyld_get_shared_cache_range()` **and** resolves into an Apple image.
2. **FP constants.** Annotate `LDR Dt/St` (unsigned immediate) after ADRP with the loaded value as a
   double or float. Today `DNPIsLdrX` matches only 64-bit integer loads.
   - This also prints the float that `-createHighLevelWindowSceneWithDisplayConfiguration:` passes to
     scene creation (`ldr s0, [x8, #0xac0]` at +0x54). The callee at +0x64 is
     `-_createHighLevelSystemApertureSceneWithIdentifier:sceneSpecificiation:displayConfiguration:atLevel:`
     (`@44@0:8@16@24@32f40`: x2 identifier, x3 spec, x4 configuration, s0 level), so the float is
     the aperture scene level (L1 encoding plus L2 register flow).
3. **Cached gate values and the live flag.**
   - Keep tracked ADRP pages in the callee-saved registers x19–x28 across `bl` (AAPCS64). Only
     x0–x18 and x30 are clobbered. Update `scripts/test-decode-rules.sh` to cover this.
   - Annotate ADRP-based `LDRB`/`STRB` and 64-bit `LDR`/`STR` with the current value.
   - This prints the SBS `sub` static at block +0x6c/+0x7c (§6.2) and the cached result byte. As a
     fallback, compute the static's address explicitly from the `adrp x21` at +0x3c.
   - The predicate is done, so a `sub` of **2532** means the Jindo flag call returned true inside
     SpringBoard. **0** means it returned false; the MG lookup path is excluded because
     ArtworkTraits reads 2532. This is the primary flag evidence.
   - Print −1 as `#-1 (once: done)` instead of symbolizing it.
4. **Feature-flag files (optional, secondary).** Read `/System/Library/FeatureFlags/Domain/SpringBoard.plist`.
   List `/var/preferences/FeatureFlags/` (and its `Domain/`, if present) and print any
   `SpringBoard`/`Jindo` entries. File reads only, and do not call `_os_feature_enabled_impl`. These
   files only corroborate item 3, because flag precedence is not modeled.
5. **Creator and pill-provider path.**
   - Dump `-[SpringBoard systemApertureControllerForMainDisplay]` and
     `-[SBEmbeddedDisplayWindowSceneDelegate _configureForConnectingWindowScene:windowSceneContext:]`.
   - Dump the three `-[SBSystemApertureController _configure…IfNecessary]` methods,
     `-createSuperHighLevelCurtainWindowSceneWithDisplayConfiguration:`,
     `-createSuperHighLevelCurtainWithWindowScene:` and
     `-_createHighLevelSystemApertureSceneWithIdentifier:sceneSpecificiation:displayConfiguration:atLevel:`
     (the scene creator's callee at +0x64, which could hold another gate).
   - Raise the instruction cap from 160 to 512 to reduce truncation; a dump that reaches the cap
     prints `truncated`. The per-dump stack buffer grows to 2 KiB.
6. **Layout methods.** Dump `-[SBUISystemApertureLayoutMetrics minimumScreenEdgeInsets]`,
   `-_inertSize` and `+sharedInstanceForEmbeddedDisplay`. If the last one tests
   `SBUIIsSystemApertureEnabled`, which the scoped hook keeps false, the geometry hooks are never
   reached. Also dump `-[UIScreen _artworkSubtype]` (§6.4). Item 1's selector decoding names the
   remaining `-minimumSensorRegionFrame` callees. This lets the inset change in §6.8 touch only the
   top edge.
7. **Call-site scan (bounded, runs last).**
   - Read SpringBoard's `__TEXT,__text` (bounds from its Mach-O header) in 64 KiB chunks, within the
     budget above.
   - **Branches.** For every `b`/`bl` whose target lies outside `__text`, resolve each unique target
     once with item 1's resolver.
     - First skip every target inside the scanned image's own `__TEXT,__objc_stubs` (bounds read
       from its Mach-O header before the scan). There are tens of thousands of these, and none is a
       C gate. The scan neither decodes them nor logs their words.
     - Memoize the result, and compare pointers with no `dladdr` in the loop.
     - Record sites whose target is `SBFEffectiveArtworkSubtype`, `SBSEnableJindo`,
       `SBSIsSystemApertureAvailable` or `SBUIIsSystemApertureEnabled`, plus stub S.
     - Also record in-image `b`/`bl` to `SBEnableJindo`.
     - Item 1 sees only the dumped functions, so this is how SpringBoard's stubs for the SBS/SBUI
       predicates are found at all.
   - **Classrefs.** Find the `__objc_classrefs` slots for `SBSystemApertureStatusBarPillElementProvider`,
     `SBSystemApertureController` and `SBActivitySystemApertureElementObserver`.
     - Scan SpringBoard's `__DATA_CONST,__objc_classrefs` section (falling back to
       `__DATA,__objc_classrefs`) and compare each PAC-stripped pointer with the class. All three
       classes are already looked up by the manifest.
     - Run 1's slots came from `[super init]` and are superrefs, not classrefs.
     - Record every ADRP+LDR of those slots, tracking ADRP pages per register inside each chunk.
   - **Names.** Build the IMP table only from classes that are already looked up or are cheap to
     look up. Do not call `objc_copyClassList`/`objc_getClassList`, which realize every class in the
     process.
     - Use SpringBoard classes from `objc_copyClassNamesForImage` whose names contain
       `SystemAperture`, `Jindo`, `StatusBarPill`, `RecordingIndicator`, `Activity` or `Curtain`.
     - Add the fixed foreign classes that carry SpringBoard categories (`UISDisplayContext`,
       `UISDisplaySingleRectShape`) and the manifest classes.
     - Index instance and class methods (the metaclass), and keep only IMPs inside SpringBoard's
       `__text`. Check the clock inside the class loop.
     - Realizing these few dozen classes is the same kind of runtime lookup the manifest already
       does.
   - **Attribution, after the scan.** Call `dladdr` only for the recorded sites (a few dozen). In
     run 1, `dli_saddr` gave the exact function start even for `<redacted>` symbols (delta 0 in all
     19 cases). Match `dli_saddr` **exactly** against the IMP table and print the method plus
     offset. Otherwise print `dli_sname` if it is not `<redacted>`, or `(unattributed)` with the
     `image`+offset of the function start and of the site. No nearest-preceding-IMP guess is made,
     because it would misattribute sites in unindexed classes, blocks and C functions.
   - Print the words around each site for later fingerprinting.
   - If time remains, scan SpringBoardUIServices the same way. It calls `SBFEffectiveArtworkSubtype`
     through its own stubs, and `SBUIIsSystemApertureEnabled` directly.
8. **Image list.** Tag `DynamicPenUIKit.dylib` as `[RELEVANT]` too. Run 1 also loaded one more
   non-Apple image whose name suggests it belongs to DynamicPeninsula's licensing. It is named only
   in the private report, so the probe does not tag it. The run-2 analysis checks it by hand in the
   private image list (§6.5).

Run 2 itself follows DEVICE_TESTING.md §7 option B, with one correction found in run 1:
DynamicPeninsula loads **two** images into SpringBoard (`DynamicPeninsula.dylib`,
`DynamicPenUIKit.dylib`). Both must be excluded for one respring. Choicy is already installed
(`ChoicySB.dylib` is loaded), so no new install is needed. Offline IPSW analysis stays deferred.

If item 1 still cannot resolve `0x201f76b10`, run 2 prints `[HOOKED?]` for `SBEnableJindo` again.
The logged raw words then only identify the unhandled stub shape, for a decoder update or for the
deferred offline firmware analysis (DEVICE_TESTING.md §7 option A). They cannot prove an Apple
target offline, because the output policy prints no in-image addresses. In that case the other
functions' fingerprints still count if they carry no flag, provided the target lies inside
`_dyld_get_shared_cache_range()`. `SBEnableJindo` itself stays unresolved, and M1b stays blocked on
its chain (§6.8). Any other `[FOREIGN]`/`[HOOKED?]` line keeps the run from counting as clean.

### 6.8 M1b architecture (draft; depends on run 2)

Run 1 is enough to choose the shape of M1b. It is not enough to start writing hooks, because the
hook targets need L3 identities and clean fingerprints, and the pill-provider path is open. Proposal:

- **Package.** `tweak/` package `com.aimeeaidanu.dynamicnotch`, SpringBoard only, ElleKit.
- **Hook timing.** A call-site-scoped entry hook intercepts calls, not the cached value, so it only
  has to be in place before the first aperture-creator call. Only a global subtype override (the
  fallback below) has to precede SpringBoard's first gate call, because of the `dispatch_once` cache
  (§6.2). No hook point is yet proven to come after injection finishes but before the main
  display's scene connects. So the draft installs hooks in `%ctor`, and M1b first evaluates a
  deferred installation point that would let the guard run before any hook exists.
- **Guard layer.** As in ROADMAP M1b:
  - Exact target, kill switch, crash counter.
  - Never activate alongside DynamicPeninsula.
    - A `%ctor` image check alone cannot do this. Injection loads tweaks in name order, so
      `DynamicNotch…` loads before `DynamicPen…`. Run 1's image list shows this order:
      `DynamicNotchProbe.dylib` comes directly before both DynamicPeninsula images.
    - With `%ctor` installation, every replacement first reads an `inert` flag and, if it is set,
      passes straight through to the original.
    - A `_dyld_register_func_for_add_image` callback sets the flag if either DynamicPeninsula image
      loads. That happens before SpringBoard's first gate call.
    - **Deviation, to be accepted by the owner.** In this variant our hooks are installed, though
      pass-through, in a SpringBoard that also runs DynamicPeninsula. A relocation or chaining bug in
      the pass-through path would then affect DynamicPeninsula users. This differs from "the guard
      runs before any hook is installed" in ROADMAP M1b and from ARCHITECTURE.md; both now point
      here. A proven deferred installation point removes the deviation.
    - DynamicPeninsula's files staying in the injection directory is **not** a refusal reason. A
      Choicy exclusion leaves them on disk, and AGENTS.md rule 2 forbids removing them. At most it
      is logged.
    - Both behaviors are to be verified in M1b.
  - Run-2 prologue fingerprints for every hooked function, plus the instruction words around each
    scoped call site (the `bl` followed by `cmp #2796`/`#2556`).
  - On any mismatch, install nothing and log once.
- **Enable layer, call-site scoped.**
  - Hook stub S's target, expected to be `SBFEffectiveArtworkSubtype`, with `MSHookFunction` (only
    once run 2 makes that identity L3).
  - Return 2556 only when the PAC-stripped return address is one of the verified call sites:
    - `-initWithWindowScene:` +0x1dc;
    - `-createHighLevelSystemApertureWindowWithWindowScene:` +0x30;
    - `-createHighLevelWindowSceneWithDisplayConfiguration:` +0x24;
    - any site run 2 proves necessary (for example the pill provider's).
  - Every other caller gets the original 2532.
  - Assumption to verify: ElleKit enters the replacement by a branch that keeps `x30` as the
    caller's return address.
    - If another hook chains in front before the latch (see **Pill provider**), no address
      matches, and every caller gets 2532 (stock behavior, no island). This side fails safe. The
      pill provider's `SBSEnableJindo` side does not: see the asymmetry under **Pill provider**.
  - Home-screen layout, screen type 17, CoverSheet, the Face ID glyph and the `UISDisplayContext`
    published to apps therefore stay on stock notch behavior.
  - A global subtype override (the 16.5 injector's approach) is the fallback only. It would move
    SpringBoard-wide layout to a 2556 device on a 2532 screen.
- **`SBUIIsSystemApertureEnabled` limitation.**
  - Inside SpringBoard it calls stub B itself, so that call returns into SBUI (+0x54), not into
    SpringBoard.
  - **If** stub B is `SBFEffectiveArtworkSubtype` (unresolved, §6.2), the scoped hook keeps
    `SBUIIsSystemApertureEnabled` false in SpringBoard.
  - If aperture code needs it true, its callers need their own evidence-backed handling. They are
    not covered by this design.
- **Pill provider.** Its init asserts unless `SBEnableJindo()` and stub S both pass (§6.3). It may
  be reached from the window creator's flow (§6.3 hypothesis). M1b does not start until run 2 shows
  the chain.
  - **Asymmetry.** A lost match on the stub S side gives stock behavior. A lost match on the
    `SBSEnableJindo` side, once the aperture window flow has started, sends the pill init to
    `NSAssertionHandler`: SpringBoard crashes on every respring. So the flag side may never rely on
    `x30` matching.
  - **Decide once, then commit (latch).** All checks run once, at the first scoped stub S call
    (whichever verified site comes first), before any 2556 is returned: the `inert` flag, the kill
    switch, hook integrity and the flag-side condition below. The result is latched.
    - If the latch says no, every site returns 2532 for this SpringBoard lifetime (stock, no
      island).
    - If it says yes, every scoped site, the pill's included, returns 2556 from then on and never
      falls back on its own. At the pill site 2532 would itself trigger the assertion, so a later
      fallback is never safe.
    - After the commit point, a failure on the flag side (a hook installed later that
      short-circuits `SBSEnableJindo`, or a DynamicPeninsula image loaded later) cannot be made
      safe. Detection therefore belongs before the commit point, and the crash counter is the
      backstop. `inert` set after the latch is only logged.
  - **Flag on natively (preferred).** If run 2's item 3 shows the flag call returning true, M1b
    hooks nothing on the flag side and scopes the pill's stub S call site in. At the latch, M1b
    calls `SBEnableJindo()` once and stays stock if it returns false. That is allowed only after
    run 2 resolves `SBEnableJindo → SBSEnableJindo → _os_feature_enabled_impl`; only then is
    `SBEnableJindo()` known to be a side-effect-free feature-flag read.
  - **Flag off.** Scope the flag through ObjC, not `x30`:
    - `MSHookMessageEx` on `-[SBSystemApertureStatusBarPillElementProvider init]` sets a
      thread-local one-shot token on entry and clears it on exit.
    - A hook on `SBSEnableJindo` (20 bytes) returns true only by consuming that token on the calling
      thread. Run 1 shows that `bl SBEnableJindo` at +0x20 is the init's first call (no `bl` in
      +0x0…+0x1c), so the first `SBSEnableJindo` call inside the init is the pill's own. Callees
      of the init, such as status-bar code, keep the real flag, and so does every other caller.
    - The token does not depend on `x30`, so a well-behaved chained hook that calls through still
      works. A short-circuiting hook cannot be told apart from a chaining one at runtime, so the
      latch is conservative: it requires both hooks installed and `SBSEnableJindo`'s entry words
      unchanged since our installation. Otherwise it latches no (stock, log once).
    - This needs run 2 to show `SBEnableJindo`'s branch reaching `SBSEnableJindo`. If it goes
      elsewhere, this plan changes.
  - If neither branch applies, the tweak stays inert and logs once.
  - Never inline-patch `SBEnableJindo` itself. Its body is a single 4-byte branch (inferred), so a
    trampoline would overwrite the next function.
- **Geometry layer.** ObjC method hooks with `MSHookMessageEx`, never inline patches.
  `-_minimumScreenEdgeInset` is only 12 bytes long.
  - Targets: `-[SBUISystemApertureLayoutMetrics sensorRegionSize]`, `-interSensorRegionInWindowSpace`,
    and either `-minimumScreenEdgeInsets` (changing only `.top`) or `-_minimumScreenEdgeInset`.
  - Prefer the former if run 2 shows that the scalar also feeds the other edges.
  - The idle sensor region becomes the notch: 161.333 × 33.667 pt at y = 0. Read the size from
    `UIScreen._exclusionArea` and fail safe unless it equals the run-1 rect.
  - The exact replacement inset and gap wait for the run-2 constants.
- **Not hooked.** MobileGestalt, `SBSIsSystemApertureAvailable`, `SBUIIsSystemApertureEnabled`,
  `sb_thisDeviceDisplayShape`/exclusion area and the status-bar providers. Apps keep the notch status bar.
- **Known risks.**
  - Other aperture code may consult stub S or `SBUIIsSystemApertureEnabled` later. The run-2
    call-site list (§6.7, item 7) and the supervised M1b test find these. Each new call site needs
    evidence before it is added.
  - `SBSIsSystemApertureAvailable` stays NO in SpringBoard (§6.2).
    - If native element plumbing depends on it, M1b shows an island without Live Activities.
      Creating `_activitySystemApertureElementObserver` is one candidate; run 1 shows it nil.
    - Item 7's classref xref for `SBActivitySystemApertureElementObserver` shows which code creates
      it and under which test.
    - Changing this gate needs its own evidence. Its once-block reads MobileGestalt directly, so
      the stub S hook cannot scope it.
  - Privacy indicators (AGENTS.md hard rule 4). Run 1 shows `SBRecordingIndicatorWindow` at window
    level 1125. The aperture window is created in its own high-level scene (§6.3), and its level
    relative to 1125 is unknown.
    - Item 2 prints the scene-level float at +0x54. A scene level is not directly comparable with
      a window level inside the main scene, though.
    - An expanded island could cover the camera/mic dots, even though `SBRecordingIndicatorManager`
      stays on 2532.
    - The supervised M1b test must check the dots with an expanded island. If they are covered,
      the indicator handling needs its own evidence-backed fix before M1b passes.

## 7. Sources

- Header and symbol sources:
  - SDK TBDs: `~/theos/sdks/iPhoneOS16.5.sdk` (iOS 16.4 20E238) and [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) (`iPhoneOS16.4.sdk`)
  - [lechium/iPhone_OS_16.4_20E247](https://github.com/lechium/iPhone_OS_16.4_20E247) (16.4 protocols)
  - [qingralf/iOS16-Runtime-Headers](https://github.com/qingralf/iOS16-Runtime-Headers) (16.0)
  - [MTACS/iOS-17-Runtime-Headers](https://github.com/MTACS/iOS-17-Runtime-Headers)
- Decompiles: [SuperChaoM/iPhone15-3_17.6.1_21G101_Restore](https://github.com/SuperChaoM/iPhone15-3_17.6.1_21G101_Restore),
  [EthanArbuckle/iPhone17-1_18.2_22C152_Restore](https://github.com/EthanArbuckle/iPhone17-1_18.2_22C152_Restore)
- Status bar provider selection: [andyleenz/pixel3-ios ios16-red-status-bar.md](https://github.com/andyleenz/pixel3-ios/blob/main/docs/ios16-red-status-bar.md) (third-party, iOS 16.7)
- Tweaks: listed in section 1.
- Dopamine: [opa334/Dopamine](https://github.com/opa334/Dopamine) (`systemhook/src/common/common.c`,
  `launchdhook/src/jbserver/jbdomain_watchdog.c`, `DOJailbreaker.m`)
- Theos: [theos.dev installation (macOS)](https://theos.dev/docs/installation-macos),
  [rootless](https://theos.dev/docs/rootless), [arm64e deployment](https://theos.dev/docs/arm64e-deployment)

Raw copies (headers, decompiles, tweak sources) were kept outside the repository during research
and are **not** committed. Some are proprietary-derived, and several upstreams are unlicensed.
