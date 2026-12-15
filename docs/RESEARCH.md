# Research findings (M0, M1a runs 1–2)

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
> below, the item points to it. The clean baseline (run 2) is analysed in **§7** and is
> authoritative where it differs. The M1b implementation plan is **§8**.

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
  read from disassembly (L2, with DynamicPeninsula). **Settled by run 2 (§7.3, §7.4, L3)**: the
  compared value is `SBFEffectiveArtworkSubtype()`.
- HYPOTHESIS: `SBSEnableJindo`/`SBEnableJindo` are feature-flag checks
  (`os_feature_enabled(SpringBoard, Jindo)`) rather than hardware checks. **Run 1 (§6.2)**: this is
  supported for `SBSEnableJindo`. **Settled by run 2 (§7.3)**: L3 for both functions, and the flag
  is on in SpringBoard (L4 inference).
- HYPOTHESIS: there is no separate "has Dynamic Island" MobileGestalt key; everything derives
  from ArtworkDeviceSubType. **Run 1 (§6.2)**: both caching gate blocks read only
  `ArtworkTraits` → `ArtworkDeviceSubType` (L3 in run 2, §7.3).
- HYPOTHESIS: because the gates cache their result, hooks must be installed in the tweak
  constructor, before SpringBoard's first call. ElleKit loads tweaks before `UIApplicationMain`,
  so this should hold. **Refined by §6.8**: this applies only to a hook that changes a cached value
  (the global fallback). A call-site-scoped entry hook only has to precede the first
  aperture-creator call. Run 2 (§7.6, F4) shows the creators run before `didFinishLaunching`, so the
  M1b hooks go in `%ctor` (§8.2).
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

  **Run 2 (§7.5, L3)** confirms these values on 16.4.1 and how they combine.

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
  DynamicPeninsula). Run 2 (§7.3) explains `_artworkSubtype = 0`: UIKitCore returns a constant 0. M1b
  does not change `UISDisplayContext` (§7.7). The effect after a hook is an M1b check.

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

> [!NOTE]
> Run 2 (§7) found the same instruction words for every function dumped here (§7.2) and settles
> the hypotheses and open items of §6.2–§6.6. Where they differ, §7 is authoritative.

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

Superseded by §7.9 (run 2).

| ROADMAP M1a question | Answer from run 1 | Status |
| --- | --- | --- |
| Which gate creates `SBSystemApertureController`? | Stub S (subtype ∈ {2556, 2796}) inside `-initWithWindowScene:` and the two creators. Among the dumped methods, only the pill provider needs `SBEnableJindo`. | Shape read (L2); stub identity, the creator and the pill-provider path are open |
| Do gates cache? | `SBFEffectiveArtworkSubtype` and `SBSIsSystemApertureAvailable` use `dispatch_once`. `SBUIIsSystemApertureEnabled` does not. A hook that changes a cached value must be in place before the first call; a call-site-scoped entry hook only before the first aperture-creator call (§6.8). | Read from disassembly (L2); L3 after run 2 |
| Layout selectors and encodings | Present, with encodings. The constants are not dumped. | Partly |
| Notch rect and corner radius | `{{114.333, 0}, {161.333, 33.667}}`, 47.33 pt | Confirmed (L4) |
| Clean hook fingerprints | Not available from a run with DynamicPeninsula | Open, needs run 2 |

### 6.7 Run 2: probe 0.0.3 (specification; ran 2026-12-10, results in §7)

The owner approved preparing probe 0.0.3 after reviewing run 1. The specification below is kept as
approved. What 0.0.3 actually does, item by item, is in §6.7.1. Installing it and running it still need
the owner's approval for that action (DEVICE_TESTING.md §7.1).

Run 2 is needed. The reasons:

- ROADMAP M1a step 3 requires fingerprints from a clean baseline.
- `SBEnableJindo`'s `[HOOKED?]` flag is unresolved.
- Stub S, the feature-flag stub and the SBUI stubs are unresolved.
- The live Jindo feature-flag value is unknown.
- The aperture creator and the pill-provider path, a possible crash path, are unknown.
- The layout constants are missing.

Probe 0.0.3 stays read-only, with no new calls into gate code. Items 1–3 and 5–8 are mandatory,
because M1b depends on each of them. Item 4 is optional corroboration.

**Budget.** The aim is to keep the report inside the 250 ms `sectionsMs` policy
(DEVICE_TESTING.md §8.2). Run 1 used 96 ms. Every new optional section checks a monotonic clock and
stops itself before 200 ms of total run time (as implemented: the scan stops at 160 ms and the
other optional work at 180 ms, §6.7.1). Item 7 runs last. The budget is cooperative, not a hard
cap: work between two clock checks still finishes. The values are in §6.7.1.

**Output policy.** As in DEVICE_TESTING.md §4.1, nothing prints absolute addresses of code inside
an image.
- Stub matches print the matched symbol name, such as ``-> SpringBoardFoundation`SBFEffectiveArtworkSubtype``.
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
   - These readings hold only if the once-predicate reads `-1 (once: done)` in the same report. Any
     other predicate value means the block has not run, and `sub` says nothing.
   - With the predicate done, a `sub` of **2532** means the Jindo flag call returned true inside
     SpringBoard. **0** means the flag call returned false, or the MobileGestalt lookup inside the
     block produced nothing. The second case is ruled out only by SpringBoard's own cached subtype:
     `SBFEffectiveArtworkSubtype`'s once-cached value (its load annotation in the same report, 2532
     expected) shows that the MobileGestalt answer was available in SpringBoard. The probe's own,
     later `MGCopyAnswer` read does not show that. This is the primary flag evidence.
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

Run 2 itself follows DEVICE_TESTING.md §7 option B (step-by-step procedure in §7.1), with one
correction found in run 1:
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

#### 6.7.1 What probe 0.0.3 implements

Status: built and verified on the Mac (`scripts/verify-package.sh`, `scripts/test-decode-rules.sh`)
and run once on the device (run 2). Each item names the report lines it produces. What they settle is
in §7.

| Item | Implementation | Report lines |
| --- | --- | --- |
| 1 Stubs | `DNPDecodeStub` (DNPDecodeRules.h) decodes ADRP+LDR+BR\*, ADRP+ADD+LDR+BR\*, ADRP+ADD+BR\* (no LDR), LDR (literal)+BR\* and one `b` hop. Every unique out-of-image branch target in a dump is logged once with its four raw words and `inSharedCache=` from `_dyld_get_shared_cache_range` (declared by hand: exported by libdyld, prototype from dyld's `dyld_priv.h`). Resolved targets are compared with `dlsym` pointers for `SBEnableJindo`, `SBSEnableJindo`, `SBSIsSystemApertureAvailable`, `SBUIIsSystemApertureEnabled`, `SBFEffectiveArtworkSubtype` and `_os_feature_enabled_impl` (lookups only, none is called). `__objc_stubs` targets of any image are decoded to `objc_msgSend$<sel>` (`DNPDecodeObjcStub`). An entry that does not decode logs up to eight raw words once, named by image and offset. Each branch target is described once per run, and `dladdr` results are memoized per address (`DNPDladdr`, misses included), so repeated targets cost no further `dladdr`. `[HOOKED?]` accepts a prologue branch only into an Apple image, or through a shared-cache stub that resolves into one. | `[stub] 0x… inSharedCache= shape= words: … -> … [= name]`, `-> objc_msgSend$…`, `[objc-stub] … undecoded, words:`, `known <name>:` |
| 2 FP constants | `ldr s`/`ldr d` after ADRP(+ADD) print the loaded float or double. | `+0x… ldr s [...] = …` |
| 3 Cached gate values | The tracker keeps x19–x28 across calls and annotates ADRP-based 64-bit and byte loads and stores with the current value (`#-1 (once: done)` for a done predicate). A separate fallback reads the SBS predicate, cached result and `sub` statics at addresses computed from the instruction words, **only** if ten checks against run 1's words pass (six exact words, plus the destination register of four ADRPs; outer +0x0c…+0x20, block +0x3c…+0x94), and only if both copies of the result-byte address agree. `[reach]` checks that `SBEnableJindo`'s whole ±128 MiB `b` window lies inside the shared cache (C5-3). | `[gate-state] … predicate= cachedResult= sub= flagInference=`, `[reach] …` |
| 4 Flag files | Reads `/System/Library/FeatureFlags/Domain/SpringBoard.plist` (regular file, at most 1 MiB) and prints keys that mention Jindo, aperture or island. Lists `/var/preferences/FeatureFlags` and its `Domain/` (at most 64 entries) and reads entries whose name contains `springboard`. File reads only. | `[flags] …` |
| 5 Creator and pill path | 12 more method dumps, for the creator, configure, curtain, scene-creator and layout methods of items 5 and 6. The instruction cap is 512, and a dump that reaches it prints `truncated`. | `[found] -SpringBoard.systemApertureControllerForMainDisplay …` etc. |
| 6 Layout | Dumps of `minimumScreenEdgeInsets`, `_inertSize`, `+sharedInstanceForEmbeddedDisplay` and `-[UIScreen _artworkSubtype]`. | as item 5 |
| 7 Call-site scan | `DNPScan.m`: SpringBoard `__TEXT,__text` in 64 KiB chunks. A sorted table of image `__text` ranges replaces `dladdr` in the loop, and a memo (16384 slots) resolves each unique out-of-text target once. The image's own `__text` and `__objc_stubs` are skipped. Categories: one per known function, `subtype-compare` (a `bl` followed within three instructions by `cmp w0`/`cmp x0` or `movz` with 2532/2556/2622/2796/2868, which catches stub S whatever its address) and `classref` (slots of the three classes in `__DATA_CONST`/`__DATA`/`__AUTH_CONST`/`__AUTH`/`__DATA_DIRTY`, `__objc_classrefs`). `_os_feature_enabled_impl` sites are kept only if the feature name in x1 mentions Jindo, aperture or island. At most 48 sites per category and 256 in total; drops are counted and reported as `sitesDropped=`. SpringBoardUIServices is scanned after a complete SpringBoard scan if 160 ms have not passed. The IMP table uses the item-7 class set from SpringBoard and SpringBoardUIServices (Swift-mangled names skipped, at most 600 classes). Attribution: exact `dli_saddr` match, else a non-redacted `dli_sname`, else `(unattributed)`. Site tokens come from the scanned image's load address, without `dladdr`. | `[scan] starting at … ms`, `[found] site_<image>_<offset> (<category>) in <attribution>`, `words -0x010:` (9 words, site in the middle), `[scan] … sitesDropped= sitesNotAttributed=`, `[scan] … scanComplete= elapsedMs=` |
| 8 Image list | `DynamicPenUIKit.dylib` is tagged `[RELEVANT]`. The other image named in §6.5 is still not tagged. | `[RELEVANT] …` |

Additions beyond the specification:
- **Load order** (`DNPLoadOrder.m`, guard evidence for §6.9). The constructor records the image
  count and whether a DynamicPeninsula image is loaded. At `didFinishLaunching` the probe records the
  same, plus `connectedScenes.count` and the number of `SBSystemApertureWindow`s in those scenes (public
  getters and `-isKindOfClass:` only). Both records are taken only if none of `probe.disabled`,
  `probe.done` and `probe.inprogress` exists (`stat` only), so the kill switch, the one-shot marker
  and the crash sentinel cover them too. The report then checks every TweakInject image against
  ElleKit's expected order (§6.9).
  Lines: `[load] constructor:`, `[load] didFinishLaunching: … connectedScenes= apertureWindows=`,
  `[load] summary: … consistentWithByteOrder= inconsistent= adjacentInversions=`.
- **Summary.** `scanComplete=`, `sitesDropped=`, `truncatedDumps=` and `reportTruncated=` (4 MiB cap)
  next to `completed=` and `sectionsMs=`. `scanComplete=1` means the planned code was covered;
  the site list is exhaustive only if `sitesDropped=0` as well.

**Budget (cooperative).** `CLOCK_UPTIME_RAW` from the start of the run. The SpringBoard and
SpringBoardUIServices scans check the clock before every 64 KiB chunk and every 4096 words, and stop at
the first check past 160 ms. Past 180 ms the flag files stop (checked before each file), the IMP table
stops (per class, `impTableComplete=0`) and attribution stops (per site): the remaining sites print
token, category and words only, without `dladdr` or stub resolution, and are counted as
`sitesNotAttributed=`. The mandatory sections are never cut off. The gate dumps (512-instruction cap,
41 functions) are their largest cost; the `dladdr` memo and the per-target description memo bound
that cost by the number of unique addresses, not branch lines. Every stop is checked between work
items, so a stop can come late by the length of one item. The run-2 `[time]` lines and
`[scan] starting at` are the measurement. Nothing was measured on the device before run 2. Every
stop prints its reason; a scan stop gives `scanComplete=0`, and run 2 then counts as incomplete for
item 7.

**Safety, as in 0.0.2.** No hooks, no setters, no `dlopen`, no calls into gate code or
`_os_feature_enabled_impl`. All code reads use `vm_read_overwrite`, which returns an error instead of
faulting on unmapped memory. `verify-package.sh` checks the imports.

**Deferred P3 findings from the analysis council (round 5):** C5-3 and G2 are fixed in code (whole-window
`[reach]`, predicate check before `flagInference`). C5-4 and G2 are fixed in item 3's text, G3 in the
output policy above. C5-1, C5-2 and G1 are handled in §6.8.

**Deferred P3 findings from the probe 0.0.3 council (round 2), not fixed in 0.0.3:** the classref
search's 256 KiB `__objc_classrefs` read cap and 16-slot match cap drop silently (not expected to be
reached: the three classes give at most three matching slots per section, and SpringBoard's classrefs
section is expected to be far below 256 KiB, though run 1 did not measure it), and the IMP table
copies both images' class names before its first clock check (a few ms past 180 ms at worst). Both are
to be fixed in the next probe change, if there is one.

### 6.8 M1b architecture (draft; superseded by §8)

Kept for the record. §8 replaces it, using the run-2 results (§7).

Run 1 is enough to choose the shape of M1b. It is not enough to start writing hooks, because the
hook targets need L3 identities and clean fingerprints, and the pill-provider path is open. Proposal:

- **Package.** `tweak/` package `com.aimeeaidanu.dynamicnotch`, SpringBoard only, ElleKit.
- **Hook timing.** A call-site-scoped entry hook intercepts calls, not the cached value, so it only
  has to be in place before the first aperture-creator call. Only a global subtype override (the
  fallback below) has to precede SpringBoard's first gate call, because of the `dispatch_once` cache
  (§6.2). Hooks are installed in `%ctor`, and only after the whole guard has passed. No later
  installation point is verified (§6.9, option 1).
- **Guard layer.** As in ROADMAP M1b, it runs completely in `%ctor` **before any hook is installed**.
  If any check fails, nothing is installed and the reason is logged once.
  - Exact target, kill switch, crash counter.
  - Never coexist with DynamicPeninsula. No hook may be installed in a SpringBoard where
    DynamicPeninsula is, or may become, active.
    - The earlier draft installed pass-through hooks alongside DynamicPeninsula, as a deviation for
      the owner to accept. **The owner has not approved it, and it is withdrawn.**
    - The replacement is §6.9's load-order guard. The tweak's dylib sorts after both
      DynamicPeninsula images, so by the time its `%ctor` runs they are already loaded if they are
      injected at all. The `%ctor` refuses if either is loaded, or if its load-order self-check fails.
    - DynamicPeninsula's files staying in the injection directory is **not** a refusal reason. A
      Choicy exclusion leaves them on disk, and AGENTS.md rule 2 forbids removing them. They are
      only logged.
    - A DynamicPeninsula image loaded later, after `%ctor`, is §6.9's residual risk. A
      `_dyld_register_func_for_add_image` callback, registered only after the guard passes, then
      forces the latch to no if it has not been decided yet (see **Pill provider**). After the latch
      it can only log.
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
  - **Decide once, then commit (latch).** All checks run once, before any 2556 is returned: the
    kill switch, a DynamicPeninsula image loaded since `%ctor` (§6.9 residual), hook integrity and
    the flag-side condition below. The result is latched. The latch is decided at whichever comes
    first: the first scoped stub S call, or entry to the pill `init` hook (C5-1). The pill's
    `SBSEnableJindo` call (+0x20) comes before its stub S call (+0x2c), so the pill path can reach
    the flag side before any stub S site has run.
    - If the latch says no, every site returns 2532 for this SpringBoard lifetime (stock, no
      island), and the `SBSEnableJindo` hook passes through.
    - If it says yes, every scoped site, the pill's included, returns 2556 from then on and never
      falls back on its own. At the pill site 2532 would itself trigger the assertion, so a later
      fallback is never safe.
    - After the commit point, a failure on the flag side (a hook installed later that
      short-circuits `SBSEnableJindo`, or a DynamicPeninsula image loaded later) cannot be made
      safe. Detection therefore belongs before the commit point, and the crash counter is the
      backstop. A late DynamicPeninsula load after the latch is only logged.
  - **Pill stub S site without `x30` (C5-2).** On entry, the pill `init` hook also arms a second
    thread-local one-shot token. The first stub S call on that thread inside the init consumes it
    and returns 2556 if the latch says yes, whatever `x30` is. The `x30` match at +0x2c is kept
    only as a cross-check that is logged. So after the commit, a chained hook that changes `x30`
    cannot send the pill to the assertion. Run 2's pill dump must show that stub S is not called
    between the init's entry and +0x2c by anything other than the pill itself. Otherwise this
    design changes.
  - **Flag on natively (preferred).** If run 2's item 3 shows the flag call returning true, M1b
    hooks nothing on the flag side, and the pill's stub S call is scoped in by the token above. At
    the latch, M1b calls `SBEnableJindo()` once and stays stock if it returns false. That is
    allowed only after run 2 resolves `SBEnableJindo → SBSEnableJindo → _os_feature_enabled_impl`;
    only then is `SBEnableJindo()` known to be a side-effect-free feature-flag read.
  - **Flag off.** Scope the flag through ObjC, not `x30`:
    - `MSHookMessageEx` on `-[SBSystemApertureStatusBarPillElementProvider init]` sets a
      thread-local one-shot token on entry and clears it on exit.
    - A hook on `SBSEnableJindo` (20 bytes) returns true only if the latch says yes **and** it
      consumes that token on the calling thread (C5-1). Run 1 shows that `bl SBEnableJindo` at +0x20 is the init's first call (no `bl` in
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

### 6.9 DynamicPeninsula guard investigation (M1b; no hooks approved)

**Requirement (owner, run-2 approval).** Hooks are not approved while DynamicPeninsula may be active,
not even pass-through ones. The guard must decide before any hook exists. The investigation covers a
deferred installation point, a mutually exclusive injection configuration and other ways to guard
before any hook. Nothing here is implemented. M1b starts only after its own review gate.

**Findings.**
- **F1 (L2, source reading).** ElleKit's injector (`injector/injector.c` on `main`, lines 236–305,
  [evelyneee/ellekit](https://github.com/evelyneee/ellekit)) lists the TweakInject directory with
  `scandir`, sorted by reverse `strcoll`. It then walks the list with `while (n--)`, so it `dlopen`s
  tweaks in ascending order, one at a time. Each image's constructors run inside its `dlopen`,
  before the next tweak is opened. Caveats:
  - The installed ElleKit version was not identified, and `main` may differ from it.
  - `strcoll` equals byte order only in the C locale. A process starts in the C locale until it
    calls `setlocale`, and the injector runs before `main`, so byte order is expected (unverified on
    the device).
  - Images whose filter plist sets `IsTweakManager` (lines 262–278) are not opened at their own
    position. Each is remembered and opened just before the next injected non-manager tweak, and
    re-opened (a no-op) before every later one. That keeps them in ascending order among loaded
    images; a manager that sorts after every injected non-manager tweak is never opened.
  - Images that a tweak loads itself (dependencies, later `dlopen`s) do not follow this order.
- **F2 (L4 order observed, L2 interpretation; run 1).** Run 1 lists 33 TweakInject images. Two
  file names start with ASCII spaces and sort first in byte order.
  - 32 of them follow ascending byte order.
  - The exception is one tweak's main image. It appears right after a sibling image of the same
    tweak and before four siblings that sort ahead of it. This fits a dependency load: dyld lists a
    dependency right after the image that needs it, and the loop's later `dlopen` of it does nothing.
  - `DynamicNotchProbe.dylib` comes directly before `DynamicPenUIKit.dylib` and
    `DynamicPeninsula.dylib`, at their sorted positions, and more TweakInject images follow them. So
    both DynamicPeninsula images were loaded inside the injector loop, not by a later `dlopen`.
- **F3 (run 2 result in §7.6: byte order confirmed, the one inconsistency and one inversion
  explained).** 0.0.3's load-order section (§6.7.1) tests F1 on the installed ElleKit. It
  checks that TweakInject images sorting before the probe were loaded before the probe's constructor
  and those sorting after it were not. It also lists adjacent inversions, which are expected to be
  explained by dependencies as in F2.
- **F4 (run 2 result in §7.6: one scene connected at `didFinishLaunching`, so option 1 is too late).**
  `connectedScenes`/`apertureWindows` at `didFinishLaunching` show whether the
  main scene, and with it the aperture, already exists at that point.

**Option 1: a deferred installation point before aperture init. Not verified, and not proposed.**
- `UIApplicationDidFinishLaunchingNotification`: if F4 shows a connected scene or an aperture window,
  this is after the creator call sites and too late. That outcome is expected, but there is no evidence
  yet.
- A main-queue block queued in `%ctor`, or any later notification: their order relative to the main
  scene's connection is unverified.
- Option 3 makes such a point unnecessary. Its `%ctor` already runs after DynamicPeninsula's injection
  and still before `main`.

**Option 2: a mutually exclusive injection configuration.**
- **Choicy exclusion** of both DynamicPeninsula images from SpringBoard. The owner controls this
  setting. It is the configuration run 2 uses, and the configuration in which M1b may activate. We
  cannot enforce it, but option 3's image check makes it mandatory: with the exclusion not in effect,
  the tweak refuses. Choicy's mechanism was not studied. Run 2 shows whether the exclusion takes effect
  (`peninsulaImages=0` at the constructor and at launch).
- **dpkg `Conflicts:`/`Breaks:`** on DynamicPeninsula's package. It is enforced at install time, but:
  - the package identifier is unknown and is not guessed (the owner can read it in Sileo);
  - it forbids the installed-but-excluded state the owner uses, so it would force removing
    DynamicPeninsula, which is the owner's decision (AGENTS.md rule 2);
  - it says nothing about what is loaded at runtime.

  It is not recommended as the guard. The owner may add it later.
- **ElleKit filter plists** cannot express "not together with another tweak". Not available.

**Option 3: guard before any hook, through load order (recommended for M1b).**
- Name the M1b dylib so that it sorts after both DynamicPeninsula images in byte order and
  case-insensitively, so the order holds under either comparison. The larger image differs per
  comparison, so both bounds are needed: `strcmp(name, "DynamicPeninsula.dylib") > 0` (`'U'` < `'i'`
  in bytes) and `strcasecmp(name, "DynamicPenUIKit.dylib") > 0` (`'i'` < `'u'` ignoring case).
  The exact name is an M1b decision. With F1, its `%ctor` runs after both DynamicPeninsula images
  have been opened, if they are injected at all.
- In `%ctor`, before any hook and after the exact-target, kill-switch and crash-counter checks,
  refuse in any of these cases:
  1. An image whose file name starts with `DynamicPen` is loaded.
  2. No TweakInject image that sorts before ours is loaded. This rules out a reverse-order loader that
     opened us first.
  3. A TweakInject image that sorts after ours is loaded, unless the image list shows it was loaded
     as the dependency of an earlier image. If that cannot be decided, refuse. Refusing is always the
     safe direction (stock behavior, logged once). A tweak manager (F1) loads just before the next
     injected non-manager tweak, which keeps the ascending order, so it needs no exemption. Any
     order this rule does not explain is refused with a log line.
- DynamicPeninsula's files on disk without its images loaded (Choicy) are logged, not refused.
- **Residual risk.** A DynamicPeninsula image could be opened after our `%ctor`, for example by a
  later `dlopen`. F2 shows that this did not happen in run 1's configuration. No in-process check can
  rule it out beforehand. The add-image callback (§6.8) forces the latch to no before the commit and
  can only log after it. Our hooks would then exist alongside DynamicPeninsula. That residual is for
  the owner to accept or reject at the M1a gate (§8.7).
- **Run 2 (§7.6):** the other non-Apple image noted in §6.5 still loads with both DynamicPeninsula
  images excluded. The proposed decision (log, do not refuse) is for the owner at the M1a gate.
- **Evidence still needed:** the M1b supervised test of the refusal with DynamicPeninsula enabled
  (ROADMAP M1b acceptance).

## 7. M1a run 2: clean baseline (probe 0.0.3)

The raw report stays in `diagnostics/` (gitignored) and is not committed. Its sha256 is
`24d28d05ef4101b62ab509420339d07581a654403112cb766f1a07350ee78c42` (3969 lines). Probe 0.0.3 was built
from `65a7d7b`. The owner installed it, ran it once under DEVICE_TESTING.md §7.1 with both
DynamicPeninsula images excluded from SpringBoard (Choicy), and uninstalled it afterwards. Evidence levels
are as in §6 (DEVICE_TESTING.md §8.1). "L3" below means: a clean run, the instruction words written
here or in the private report, every callee resolved by the probe and, for C functions, an agreeing
caller.

### 7.1 Validity, timing and cleanliness

- **CONFIRMED (L4)**: the run completed. Summary line: `completed=1 systemApertureWindowPresent=0
  sectionsMs=146 scanComplete=1 sitesDropped=0 truncatedDumps=1 reportTruncated=0`, report dated
  `2026-12-10 02:45:14 UTC`.
  - The one truncated dump is `SBCreateSystemApertureMagiciansView` (512 instructions). No decision
    below depends on it.
  - The scan covered every byte (`bytesScanned=8484776/8484776`, `failedChunks=0`), the IMP table
    is complete (`impTableComplete=1`, 136 classes, 2812 methods) and every site was assigned to its
    containing function (`sitesNotAttributed=0`). This is a different sense from §7.7's "unattributed
    function", which means the function is not a method of any class in the IMP table.
- **CONFIRMED (L4)**: timing, per `[time]` lines (cumulative in parentheses): environment 1.9 ms (2),
  gate symbols 79.4 ms (81), manifest 1.4 ms (83), focus dumps 5.8 ms (89), aperture class names
  17.3 ms (106), live state 1.1 ms (107), load order 0.2 ms (107), flag files 0.9 ms (108), call-site
  scan 37.9 ms (146). The scan started at 108 ms. SpringBoard's 7792 KiB `__text` took 27 ms and
  SpringBoardUIServices' 493 KiB took 2 ms. 146 ms is inside probe 0.0.3's 160 ms scan and 180 ms
  optional stops (§6.7.1) and the
  250 ms policy. Run 1 took 96 ms with fewer sections.
- **CONFIRMED (L4)**: clean baseline.
  - `[load] constructor: imageCount=1124 peninsulaImages=0` and `[load] didFinishLaunching:
    imageCount=1245 peninsulaImages=0`. Neither `DynamicPeninsula.dylib` nor `DynamicPenUIKit.dylib`
    appears in the image list.
  - The report contains no `[FOREIGN]`, `[HOOKED?]` or `[EXCEPTION]` line.
  - The non-Apple image noted in §6.5 (named only in the private report) **is still loaded**. §7.6
    covers what that means for the guard.
- **CONFIRMED (L4)**: the device identity and `ArtworkTraits.ArtworkDeviceSubType = 2532` match run 1.
  The report counts 60 non-system images (`1246 images total, 60 not Apple`: 59 `[image]` lines plus the
  probe's `[RELEVANT]` line) against run 1's 63 (`1249 total, 63 not Apple`: 61 `[image]` plus two
  `[RELEVANT]`, the probe and `DynamicPeninsula.dylib`). Three images that run 1 loaded are absent:
  `DynamicPeninsula.dylib`, `DynamicPenUIKit.dylib` and one non-TweakInject library (presumably pulled
  in by an excluded image; not attributed). Run 2 lists 30 TweakInject images other than the probe. The manifest again finds 51 of 51 classes and 54 of 56 selectors (the same two missing,
  §6.1).

### 7.2 Run 1 compared with run 2

- **CONFIRMED (L4)**: all 29 functions dumped in both runs have **identical** instruction words.
  Among them: `SBFEffectiveArtworkSubtype`, `SBEnableJindo`, `SBSEnableJindo`,
  `SBSIsSystemApertureAvailable`, `SBUIIsSystemApertureEnabled`, the SBF/SBS/SBH once-blocks,
  `-[SBSystemApertureController initWithWindowScene:]`, its window and window-scene creators, the
  pill provider's `init`, the layout-metrics methods, `+[UISDisplayContext
  sb_embeddedDisplayDefaultContext]` and `sb_thisDeviceDisplayShape`. Run 1's 160-instruction dumps of
  `-createHighLevelSystemApertureWindowWithWindowScene:` and `SBCreateSystemApertureMagiciansView`
  are exact prefixes of run 2's 201 and 512.
- So DynamicPeninsula did not patch any of these bodies in run 1. Every run-1 L2 reading of them
  stands. Run 1's live-state values (screen, exclusion rect, 16 windows and no aperture window,
  `_activitySystemApertureElementObserver` nil) are also the same in run 2: the native aperture is
  off on this device with or without DynamicPeninsula.

### 7.3 Gates: stubs, caching and the feature flag

| Function | 16.4.1 behavior (resolved) | Cached | Level |
| --- | --- | --- | --- |
| `SBEnableJindo` (SpringBoard) | One instruction, `b` (word `1598a677`) to shared-cache stub `0x201f76b10`, which resolves to `SBSEnableJindo`. `[reach] inSharedCache=1 bWindowInsideCache=1` | no | L3 |
| `SBSEnableJindo` (SBS) | `x0 = "SpringBoard"`, `x1 = "Jindo"`, tail `b` to stub `0x1c5649b00` = `_os_feature_enabled_impl`. Words `b00000e0 911b5000 b0000101 9118e821 145abe07` | no | L3 |
| `SBSIsSystemApertureAvailable` (SBS) | `dispatch_once`, then the cached byte. Block: `if (_os_feature_enabled_impl("SpringBoard","Jindo")) { sub = [MGCopyAnswer(ArtworkTraits)["ArtworkDeviceSubType"] intValue]; byte = (sub == 2556 \|\| sub == 2796); }` (the `strb` at +0x94 is inside the flag test: `cbz w0` at +0x28 skips to +0x98; MGCopyAnswer, CFDictionaryGetValue, `intValue` all resolved) | **yes** | L3 |
| `SBUIIsSystemApertureEnabled` (SBUI) | In SpringBoard: `sub = SBFEffectiveArtworkSubtype()` (bl at +0x50); if 2796 or 2556, tail-call `SBSEnableJindo` (+0x80), else return 0. Elsewhere: tail-call `SBSIsSystemApertureAvailable` (+0xa0) | **no** | L3 |
| `SBFEffectiveArtworkSubtype` (SBF) | 17 instructions: `dispatch_once` (predicate `gAllocatedBytes+0x348`), return the cached value at `+0x340` as a 64-bit integer (`ldr x0`; every caller compares all of `x0`). The 37-instruction block stores `[MGCopyAnswer(ArtworkTraits)["ArtworkDeviceSubType"] intValue]` | **yes** | L3 |
| Stub S (`0x201f76300`, SpringBoard) | Resolves to `SBFEffectiveArtworkSubtype` | n/a | L3 |
| `-[UIScreen _artworkSubtype]` (UIKitCore) | `mov x0, #0; ret` | n/a | L3 |

- **CONFIRMED (L3)**: run 1's `[HOOKED?]` on `SBEnableJindo` was a false positive (§6.2 hypothesis
  settled): `SBEnableJindo() { return SBSEnableJindo(); }` through a shared-cache stub, whose whole
  ±128 MiB `b` window lies inside the shared cache.
- **CONFIRMED (L4)**: cached values at probe time. `SBFEffectiveArtworkSubtype`: predicate `#-1 (once:
  done)`, value **2532**. `SBSIsSystemApertureAvailable`: `[gate-state] predicate=#-1 (once: done)
  cachedResult=#0 sub=#2532 flagInference=true`. So `SBSIsSystemApertureAvailable()` is **NO** in
  SpringBoard (§6.2 hypothesis settled).
- **CONFIRMED (L4 inference)**: the **Jindo feature flag is on** in SpringBoard. The block stores
  `sub` only after `_os_feature_enabled_impl("SpringBoard","Jindo")` returned non-zero, and `sub` is
  2532. Caveat (council C1, round 3): this assumes `sub` started at 0 (a zero-initialized static, as
  the code shape implies). The initial value itself is not shown.
- **Corroboration (L4, files only)**: `/System/Library/FeatureFlags/Domain/SpringBoard.plist` sets
  `Jindo` and `JindoSim` to `DevelopmentPhase = FeatureComplete`. `/var/preferences/FeatureFlags` does
  not exist, so no local override applies. Flag precedence is not modeled, so this only supports the
  inference above.
- **Explained (L3)**: `UIScreen._artworkSubtype = 0` (§6.4 open item) is a hard-coded 0 in UIKitCore
  on this firmware, not a value something changed.
- Consequence: `SBEnableJindo()`, `SBSEnableJindo()` and therefore the pill provider's flag test are
  **already true** natively. Only the artwork subtype keeps the native aperture off. M1b needs no
  flag-side hook (§8).

### 7.4 Creator and pill-provider path

All L3: clean dumps, every callee named by the probe's stub and `objc_msgSend$` decoding.

1. `-[SBEmbeddedDisplayWindowSceneDelegate _configureForConnectingWindowScene:windowSceneContext:]`,
   while the main window scene connects:
   - +0x244…+0x260: classref `SBSystemApertureController`, `objc_alloc`, `initWithWindowScene:`,
     `setSystemApertureController:`. This is the only `SBSystemApertureController` classref in
     SpringBoard (§7.7).
   - +0x2a0 `createHighLevelWindowSceneWithDisplayConfiguration:`, +0x2ac
     `createSuperHighLevelCurtainWindowSceneWithDisplayConfiguration:`, +0x2b8
     `_completeStartupAfterMainSceneConnect:`, then `SBRecordingIndicatorManager`
     `initWithWindowScene:` (+0x2e0…+0x2fc).
2. `-[SBSystemApertureController initWithWindowScene:]` builds its state, then at +0x1d8 returns
   `self` only if `SBFEffectiveArtworkSubtype()` is 2796 or 2556; otherwise nil. With nil, every later
   message to the controller is a no-op, which is today's stock behavior.
3. Each creator tests `SBFEffectiveArtworkSubtype()` first: window scene +0x20, curtain window scene
   +0x20, aperture window +0x2c, curtain window +0x28. The window-scene creator creates the scene
   "SystemAperture" at level **10000002** (`ldr s` at +0x54).
4. `-createHighLevelSystemApertureWindowWithWindowScene:` builds the "Jindo Window" and then calls
   `_configureBacklightEnvironmentSceneProviderIfNecessary` (+0x1ac), `_configureNoticeManagerIfNecessary`
   (+0x1b4) and `_configureLegacyStatusBarPillElementProviderIfNecessary` (+0x1bc). It also contains
   two `NSAssertionHandler` paths ("Can't create second system aperture window.", "Arbiter is
   unexpectedly nil for System Aperture"). **HYPOTHESIS**: native code reaches them only on internal
   errors. The second fires at +0x160 (`cbz x22`) when `traitsArbiter` of the aperture window scene
   (the `_BSSafeCast` to `SBSystemApertureWindowScene`, read at +0x140…+0x150) is nil, before
   `acquireParticipantWithRole:delegate:` at +0x170; how that `traitsArbiter` is
   created was not traced, so a subtype test on that path that stays on 2532 cannot be ruled out
   (§8.7 risk 9). `-createSuperHighLevelCurtainWithWindowScene:` has a third one of the same kind at
   +0x144 ("Can't create second curtain window.").
5. `_configureLegacyStatusBarPillElementProviderIfNecessary`: `if (SBSEnableJindo())` (+0x14) →
   `objc_alloc_init(SBSystemApertureStatusBarPillElementProvider)` (+0x20/+0x24), `addObserver:`,
   `activateWithRegistrar:`.
6. `-[SBSystemApertureStatusBarPillElementProvider init]`: its first call is `bl SBEnableJindo` at +0x20,
   then `bl S` at **+0x28** (return address +0x2c; §6.8 wrote "+0x2c"), compared with 2556 and 2796.
   If either test fails it calls `NSAssertionHandler` ("Nope. …"). Nothing else is called between entry
   and +0x28. On success it observes `SBNowLocatingAppsDidChange` and `SBNowRecordingAppDidChange`.
7. `_configureNoticeManagerIfNecessary` creates `SBSystemAperturePresentableManager`
   (`initWithElementRegistrar:`) and installs it as `bannerManager.presentableInterceptor`.
8. `-[SpringBoard systemApertureControllerForMainDisplay]` only looks up
   `windowSceneManager.connectedWindowScenes`, the first `isMainDisplayWindowScene`, and its
   `systemApertureController`. It creates nothing.

So the pill provider is reached exactly through the aperture-window flow (§6.3 hypothesis settled).
Once the window creator's subtype test passes, the flag test passes natively and the pill `init` runs.
Its own subtype test at +0x28 must then also pass, or SpringBoard asserts. This is the only **traced**
crash path along the creation path in the scanned images (item 4's assertions are a hypothesis), and
the enable layer covers it (§8.4). It shows
the pattern to fear: a site that keeps 2532 while the aperture runs. Untraced sites of that kind
(tier B and two excluded sites, §8.7 risk 9), unscanned images and later runtime paths (§8.7 risk 6)
are residual risks.

### 7.5 Layout constants

All L3 (`SBUISystemApertureLayoutMetrics`, SpringBoardUIServices; constants printed by the probe):

| Method | 16.4.1 body |
| --- | --- |
| `-sensorRegionSize` | `{ _deviceNativeScreenSizeIsLargePhone ? 125.333 : 125, 36.667 }` (`fcsel`) |
| `-_minimumScreenEdgeInset` | `return 11.333;` (3 instructions) |
| `-minimumScreenEdgeInsets` | all four edges = `[self _minimumScreenEdgeInset]` (`fmov d1/d2/d3, d0`) |
| `-interSensorRegionInWindowSpace` | `{ x = large ? 232 : 213.333, y = [self _minimumScreenEdgeInset], w = 9, h = 36.667 }` |
| `-_inertSize` | `b objc_msgSend$sensorRegionSize` (one instruction) |
| `+sharedInstanceForEmbeddedDisplay` | `dispatch_once` singleton; the outer method is L3. Its `dispatch_once` block (at most 14 instructions: the gap before the next method) is a stack block that the probe does not dump, but the complete SBUI scan finds no direct call to a known gate in it |

- `-[SBSystemApertureViewController minimumSensorRegionFrame]`: `_layoutMetrics.sensorRegionSize`,
  `SBRectWithSize`, `UIRectCenteredXInRectScale(view.bounds, displayScale)`, with y from
  `minimumScreenEdgeInsets.top` (+0xe8, §6.4 hypothesis settled).
- `-[SBSystemApertureController defaultIslandFrameInCoordinateSpace:]` is
  `minimumSensorRegionFrame` converted with `convertRect:toCoordinateSpace:`.
- Consequences for M1b: hook `-minimumScreenEdgeInsets` and change only `.top`. Never hook the scalar
  `-_minimumScreenEdgeInset`, which also feeds the leading/trailing/bottom edges and the inter-sensor
  y. `-_inertSize` follows `-sensorRegionSize` without its own hook. The singleton has no gate, so
  the geometry hooks are reachable.
- The run-1 screen values are unchanged (§6.4): 390 × 844 pt @3x, `_exclusionArea`
  `{{114.333, 0}, {161.333, 33.667}}`, `_displayCornerRadius` 47.33, `_peripheryInsets` `{32, 0, 32, 0}`.

### 7.6 DynamicPeninsula guard validation (§6.9)

- **F3 (L4 order, L2 interpretation).** `[load] summary: tweakInjectImages=31 consistentWithByteOrder=29
  inconsistent=1 adjacentInversions=1`.
  - **Collation is byte order.** A lowercase file name that sorts after every uppercase one in byte
    order loads last; names starting with ASCII spaces load first. Under `strcasecmp` or a locale
    collation the lowercase name would not be last. F1's C-locale expectation holds on the device (L4).
  - **The one inversion** is a dependency load, as in F2. One tweak's main image, whose name sorts
    after its sibling images, was loaded early, directly after a sibling that links it, followed by
    non-TweakInject libraries. The remaining siblings then loaded in their byte-order slots, and the
    pairwise check flagged the first of them as an inversion against the early image.
  - **The one inconsistency is an index artifact (L2 inference).** The check compares each image's
    index in the list walked at report time (about 5 s after launch) with the image count recorded at
    the constructor (1124). One image sorting after the probe is listed at index 1123, as if it had been
    loaded before the constructor. But the probe itself, the newest image when its constructor ran
    (index 1123), is now at 1122, so one earlier image was unloaded in between and every later index
    shifted down by one. The image listed directly after the flagged one is its non-TweakInject
    dependency, now at 1124. Both fit "loaded **after** the constructor (at 1124 and 1125), shifted
    down by one", which is the byte order, not a real out-of-order load. The M1b guard checks the live
    image list in its own constructor, so this artifact cannot affect it.
- **F4 (L4).** `didFinishLaunching: connectedScenes=1 apertureWindows=0 msAfterConstructor=2299`.
  The main scene is already connected at `didFinishLaunching`, so the creator calls of §7.4 have
  already run by then. Option 1 (deferred installation at that point) is too late, as expected.
  Hooks go in `%ctor`.
- **Dylib name.** M1b uses **`zDynamicNotch.dylib`**. `strcmp` against `DynamicPeninsula.dylib` and
  `strcasecmp` against `DynamicPenUIKit.dylib` are both > 0 (`'z'` > `'D'`/`'d'`), so it sorts after
  both images under either comparison and loads after them under the observed byte order. It also
  sorts after every name whose first byte is below `'z'`, which includes the lowercase name that loads
  last in run 2. Loading late is intended: our `S` hook is then installed last and is the outermost,
  so `x30` is the real caller (§8.4).
- **Choicy exclusion works (L4).** `peninsulaImages=0` at both points. Option 2's configuration takes
  effect.
- **The other image from §6.5 stays loaded** with both DynamicPeninsula images excluded. In this
  clean baseline no gate body, creator, layout method or consumer was patched or swizzled (§7.1, §7.2,
  no `[FOREIGN]`/`[HOOKED?]`). Proposed decision: the guard does **not** refuse on that image and does
  not detect it by name (the source names no third-party tweak). This is an owner decision at the gate
  (§8.7).
- **Open, unchanged:** the residual risk of a DynamicPeninsula image being opened after our `%ctor`
  (§6.9). The add-image callback and the latch (§8.4) are the mitigation.

### 7.7 Call sites of the gates

Counts (SpringBoard and SpringBoardUIServices, `sitesDropped=0`): `SBEnableJindo` 32,
`SBSEnableJindo` 3, `SBSIsSystemApertureAvailable` 1, `SBUIIsSystemApertureEnabled` 12,
`SBFEffectiveArtworkSubtype` 35, `_os_feature_enabled_impl` ("Jindo") 3, `subtype-compare` 30, classref 3.
All `SBFEffectiveArtworkSubtype` sites are `bl` instructions through stub S (SpringBoard) or SBUI's
own stub.

- **Live Activities (L3).** `-[SpringBoard _enableActivities:]` tests `SBEnableJindo()` (+0x94) and
  `SBFEffectiveArtworkSubtype()` (+0x9c, 2796/2556), and then (+0xb4) loads the only
  `SBActivitySystemApertureElementObserver` classref. So the activity observer depends on the subtype
  and the flag, **not** on `SBSIsSystemApertureAvailable` (the §6.8 risk is settled). `SBActivityManager`
  (`_activityStartedWithContentUpdate:` +0x2cc, `_handleActivityAlert:payloadIdentifier:present:` +0x5c)
  and `-[SBSystemApertureSceneElement initWithScene:…]` +0x48 test `SBUIIsSystemApertureEnabled`.
- **Jindo idiom.** Most subtype sites follow `bl SBEnableJindo; cbz; bl S; cmp #2796; b.eq; cmp #2556`,
  or `_os_feature_enabled_impl("SpringBoard","Jindo"); cbz; bl S; cmp #2556; ccmp #2796; cset`.
  These are "is this a Dynamic Island device" tests.
- **Flag-only sites.** `SBSystemApertureViewController` (`initWithWindowScene:`, `viewDidLoad`,
  `viewWillLayoutSubviews`, `viewDidLayoutSubviews`), `_headsetButtonUp:`,
  `-[SBSystemAperturePresentableManager willInterceptPresentable:userInfo:]` and the three test
  recipes' `shouldRegisterTestRecipe` call only `SBEnableJindo`. They already pass natively.
- `SBSIsSystemApertureAvailable` has one caller in these two images, `SBUIIsSystemApertureEnabled`'s
  out-of-SpringBoard branch.

**Classification of the 35 `SBFEffectiveArtworkSubtype` sites** (image offset of the `bl`):

| Class | Sites | Reason |
| --- | --- | --- |
| **Allow, tier A** (10): attributed aperture code | SpringBoard `749360` (controller `init`+0x1d8), `7494cc` (window scene +0x20), `74956c` (curtain window scene +0x20), `749984` (aperture window +0x2c), `749d90` (curtain window +0x28), `4fe9ec` (pill `init`+0x28), `c5834` (`_completeStartupAfterMainSceneConnect:`+0x284c, idiom), `da298` (`_enableActivities:`+0x9c, idiom), `428fc0` (`SBSystemApertureMeshAnimatedWrapperViewController viewDidLoad`+0x4c, idiom); SBUI `6f18c` (`SBUIIsSystemApertureEnabled`+0x50, makes it true in SpringBoard) | Needed to create and run the aperture, its pill and Live Activities. Exception: what `c5834`'s branch does was not traced (9 words only); it is included as an island-phone parity **hypothesis**, because a generic startup step that runs on island phones should run here too. It is the first candidate for removal under the ROADMAP contingency |
| **Stage 2, tier B** (12): unattributed Jindo-idiom functions; **not** in the stage-1 allowlist | SpringBoard `65dac`, `324bc0`, `3b4e80`, `457c0c`, `4ab1d8`, `5d0954`, `6c10d4` (inline idiom); `1afcc8` (small idiom helper), `25815c` (S then `SBEnableJindo`), `14dff0`, `47bfbc` (`_os_feature_enabled_impl` Jindo + S); SBUI `15db8` (same) | Purpose unknown (no symbol). The Jindo-flag precondition does not set them apart: the excluded recording-indicator sites use the same idiom. `1afcc8`, `14dff0` and SBUI `15db8` are boolean helpers whose callers were not enumerated, so their reach is unbounded. **Unverified**: only the 9 words around each site are known. Stage 1 does not allowlist them, so they keep 2532 **while the aperture runs**, a combination stock SpringBoard never reaches; an assertion on that path (the pill `init` pattern) cannot be ruled out. This is a stage-1 risk (§8.7 risk 9). Only `25815c`'s window shows its 2532 path, which branches back (`b.ne` at site + 0x10) to the function's epilogue at site − 0xc, ending in `retab` at site − 4. Promotion needs evidence (§8.8) |
| **Exclude** (13): keep native 2532 | `16d2c` `isRoundCornerPhone` (device-class ranges, no flag), `2072f4` `isRoundCornerPad` (after another call, S compared with the iPad subtypes 2732 and 2388; no flag); `2b1570`, `2b1640`, `2b174c` `UISDisplayContext` (published to every app); `1d9664` `SBRecordingIndicatorManager initWithWindowScene:`, `4f1d78`, `4f1e14`, `4f1e60` `SBRecordingIndicatorViewController` (privacy dots; on an island phone they move into the inter-sensor gap, which is not display on a notch); SBUI `1f0dc` `SBUIProudLockIconView fileNameForCurrentDevice`, `63010` `SBUIProudLockContainerViewControllerConfigurationDefault` (Face ID glyph); `26793c` (fn `267928`), `3c0b14` (fn `3c0ae4`) | Privacy, Face ID UI, app-visible state, or subtype tests without the flag and of unknown purpose. The last two are stage-2 candidates (§8.8) |

Direct callers of S in images the probe did not scan (SpringBoardHome `SBHScreenTypeForCurrentDevice`
= 17, CoverSheet `CSDeviceDetermination`, and others) are not in the allowlist, so S returns 2532 to
them. They can still change indirectly, because site `6f18c` makes `SBUIIsSystemApertureEnabled` true
for every caller in SpringBoard (§8.4).

### 7.8 Deferred P3 findings

| Finding | Disposition |
| --- | --- |
| Analysis council round 5, C5-1 (flag-side latch timing) | Moot: the flag is natively true (§7.3), so M1b hooks nothing on the flag side |
| C5-2 (pill S site without `x30`) | Kept as defense in depth: the pill token (§8.4); run 2 shows nothing calls S between pill entry and +0x28 (§7.4) |
| C5-3, C5-4, G2, G3 | Fixed in 0.0.3 (§6.7.1) |
| Probe council round 2, C2 (silent classref caps) | Moot: 3 slots for 3 classes, and the probe is retired as a device diagnostic |
| Round 2, C3 (IMP-table name copy before the clock check) | Moot: `impTableComplete=1`, scan finished at 146 ms |
| Round 3, C1 (`sub` initial value) | Carried as the caveat in §7.3 |
| Round 3, G1 (`DNPLoadOrder.h` comment) | Fixed: the comment names §6.9/§7.6 and lists every getter `DNPRecordLaunchState` uses |

### 7.9 What run 2 settles for M1a

| ROADMAP M1a question | Answer | Status |
| --- | --- | --- |
| Which gate creates `SBSystemApertureController`? | `SBFEffectiveArtworkSubtype()` ∈ {2556, 2796} at `-initWithWindowScene:`+0x1d8 and in all four creators; the Jindo flag (already on) for the pill provider | **L3** |
| Do gates cache? | `SBFEffectiveArtworkSubtype` and `SBSIsSystemApertureAvailable` (`dispatch_once`); `SBUIIsSystemApertureEnabled`, `SBSEnableJindo`, `SBEnableJindo` do not | **L3** |
| Layout selectors, encodings, constants | §7.5 | **L3** |
| Notch rect and corner radius | `{{114.333, 0}, {161.333, 33.667}}`, 47.33 pt | L4 |
| Clean hook fingerprints | `SBFEffectiveArtworkSubtype` (17 words), `SBSEnableJindo` (5), the 10 stage-1 sites and 12 stage-2 rows, the pill `init` and two layout methods (§8.3) | **L3, clean** |
| Minimal gate set | One call-site-scoped `SBFEffectiveArtworkSubtype` hook, 10 sites in stage 1 (§8) | Decided at the M1a gate |

No new diagnostic run is needed for M1b.

## 8. M1b implementation plan

**Status (M1b): implemented in `tweak/` as stage 1, pending the M1b review gate and the supervised
device test (DEVICE_TESTING.md §11).** The coordinator approved this plan with the decisions recorded
in §8.9, which also holds the implementation evidence. M1b changed four things, each marked "M1b"
below: arming (step 2), the crash-guard record now
comes before the native call (risk 10, §8.2 steps 6–7), the pill token is a global owner slot cleared
in `@finally` (§8.4), and the hooks are plain C (`MSHookFunction` / `MSHookMessageEx`), not Logos.

Supersedes the §6.8 draft. It started only after the M1a review gate,
and its device test needs the owner's approval for each device action. Revised after round 1 of the
M1a-final council: the stage-1 allowlist is tier A only, the crash counter is a launch-rate guard, and
`-interSensorRegionInWindowSpace` is not hooked. Revised after round 2: the crash guard decides and
writes only in step 7 (step 6 since M1b), the add-image callback is registered before the hooks, S's replacement waits
for a `ready` flag, the pill token is consumed unconditionally, and the privacy-dot overlap is an
expected, blocking item (§8.7 risk 8). Revised after round 3: the own-path check uses `realpath`,
the latch is decided on the main thread and includes the notch check, a `DynamicPen*` image seen by
the add-image callback stops installation, and the untraced 2532 paths are a stage-1 risk (§8.7
risk 9). Revised after round 4: the latch is decided only at site `749360` (the controller's `init`),
has a "deciding" state against reentrancy, and changes state only by compare-and-swap, so the
add-image callback and the main thread cannot overwrite each other.

### 8.1 Package

- New Theos subproject `tweak/`, package `com.aimeeaidanu.dynamicnotch`, dylib
  **`zDynamicNotch.dylib`** (§7.6), filter `com.apple.springboard` only, depends on ElleKit
  (`MSHookFunction`, `MSHookMessageEx`). Shared settings from `mk/toolchain.mk`; ARC and
  `-Wall -Wextra -Werror`; no assertions or exceptions.
- M1b: the control file says `Depends: mobilesubstrate, firmware (>= 16.4), firmware (<< 16.5)`.
  ElleKit provides `mobilesubstrate` on Dopamine; the probe packages, which declared the same
  dependency, installed on the device twice. The dylib links `CydiaSubstrate` through `@rpath`, which
  ElleKit's framework satisfies. The hooks are plain C functions installed with `MSHookFunction` and
  `MSHookMessageEx`; no Logos, so the generated code is exactly what `tweak/src/` shows.
  `scripts/verify-tweak-package.sh` checks the package (§8.9).
- C signatures: `long SBFEffectiveArtworkSubtype(void)` (a 64-bit value in `x0`, §7.3; the replacement
  must return `long`, not `int`) and `BOOL SBSEnableJindo(void)`.
- Logging: os_log subsystem `com.aimeeaidanu.dynamicnotch`, one line per decision, no in-image
  addresses, no third-party tweak names.

### 8.2 `%ctor` order (everything before any hook)

Any failed step logs one reason and returns with nothing installed. Steps 1–5 write nothing. M1b
(risk 10): the crash-guard record is now step 6, the first write, and it comes **before** step 7, the
first call into SpringBoard code. Before M1b the record followed the native call, so a crash or hang
inside that call would never have been counted.

1. Exact target: SpringBoard, `iPhone14,7`, build `20E252`, `/var/jb` (the probe's `DNPIsExactTarget`
   logic).
2. Arming (M1b): the kill switch
   `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled` exists, or its `lstat` fails
   with anything but `ENOENT` → stop (a symlink there, even a dangling one, counts as present). Otherwise
   the arm file `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` must exist as a
   regular file (`lstat`, so not a symlink), or stop. An installed, unarmed package therefore does nothing, and unarmed launches are never counted.
3. Crash guard, read-only check. The file `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` holds
   either `tripped` or the wall-clock times (`time(NULL)`, decimal, one per line) of the last one or
   two **attempted** launches (step 6; one after the first such launch, two after that),
   **in the order they were written**. Stop if the file exists but
   is unreadable, not a small regular file (opened with `O_NOFOLLOW | O_NONBLOCK`), malformed, or contains
   `tripped`. Nothing is written here, so a clean refusal in
   steps 4–5 never counts toward the guard. A missing file means no history. Deleting the file clears
   every refusal state (tripped, malformed, unreadable).
4. DynamicPeninsula and load-order guard (§6.9 option 3, validated in §7.6). File names are the last
   path component, compared with `strcmp` (byte order, as observed on the device):
   1. refuse if any loaded image's name starts with `DynamicPen` (`strncasecmp(name, "DynamicPen", 10)`,
      as the probe does); refuse if more than 4096 images are loaded (run 2: about 1124), so the scan
      is bounded without skipping any;
   2. refuse unless our own image is the installed `zDynamicNotch.dylib`: with `dladdr` on a function
      in our dylib, the last path component of `dli_fname` must be exactly `zDynamicNotch.dylib`, and
      `realpath(dli_fname)` and `realpath("/var/jb/usr/lib/TweakInject/zDynamicNotch.dylib")` must
      both succeed and be byte-equal. A literal comparison with the `/var/jb` path would always fail:
      on Dopamine `/var/jb` is a symlink into `/private/preboot/…/procursus` (run 2's environment
      line), and the probe printed `/var/jb` paths only because `DNPRedactPath` rewrites the resolved
      prefix. Rules 3–5 compare against this name, so they are only meaningful if it is really ours.
      A loaded image counts as a TweakInject image when its path contains `/usr/lib/TweakInject/`
      (the probe's `DNPIsTweakInjectImage`, which produced the §7.6 data), never a literal `/var/jb`
      prefix;
   3. refuse if no loaded TweakInject image sorts before `zDynamicNotch.dylib`. This catches a loader
      that opened us before the other tweaks (for example in reverse order), as long as at least one
      other injected tweak sorts before ours (30 in run 2). It does not prove ascending order by
      itself; that is the L4 observation of §7.6, which rules 4 and 5 rely on;
   4. refuse if any loaded TweakInject image sorts after `zDynamicNotch.dylib`. There is no dependency
      exception: an image that sorts after ours but was pulled in early by another image (the §7.6
      case) also refuses;
   5. refuse if any `.dylib` in `/var/jb/usr/lib/TweakInject` sorts after `zDynamicNotch.dylib`, so
      that no injected tweak can install a hook on S after ours. Bounded `readdir` (at most 512
      entries; refuse when the bound is hit, the directory cannot be opened, or a `readdir` call
      fails). `readdir` returns NULL both at the end and on error, so `errno` is cleared before each
      call and a NULL with nonzero `errno` refuses (`load: refusing, TweakInject directory read
      failed`) instead of being taken as the end of a possibly truncated listing. This is deliberately
      conservative: it also refuses for a tweak whose filter excludes SpringBoard. In run 2 none of the
      30 loaded TweakInject images other than the probe sorts after `zDynamicNotch.dylib` (checked
      against the private report); the full on-disk list was not recorded;
   6. do not refuse on `DynamicPen*` files on disk that are not loaded (the Choicy exclusion); log that
      they exist. No other image is detected by name or refused (§7.6; the source names no third-party
      tweak).
5. Resolve and verify (§8.3). Any failure → stop.
6. Crash-guard decision and launch record (M1b: moved ahead of the native call), only after steps 1–5
   passed. Create
   `/var/mobile/Library/Logs/DynamicNotch/` (0755) if missing. A stored time `t` is recent when the
   signed difference `now − t` is at most 600 s, so a time in the future (clock set back) also counts
   as recent; a backwards clock step can therefore trip the guard early, which is the fail-safe
   direction. If two times are stored and both are recent, this would be the third attempted launch within 10 minutes:
   atomically write `tripped` and stop. A tripped guard stays tripped until the owner deletes the file.
   Otherwise atomically write the **later-written** stored time, if any, followed by `now` (write order,
   never the numerically larger value), with data protection class D (`NSFileProtectionNone`) so that the
   file stays readable when SpringBoard starts before the first unlock. If any write fails, stop.
7. Native value: call `SBFEffectiveArtworkSubtype()` once, before any hook (a once-cached,
   side-effect-free MobileGestalt read, §7.3). Require **2532**; otherwise stop (the attempt stays
   counted).
8. Register a `_dyld_register_func_for_add_image` callback. On a `DynamicPen*` image it sets the atomic
   `peninsulaSeen` flag and then moves the latch from "undecided" or "deciding" to "no" by
   compare-and-swap (§8.4); if the latch is already "yes" it only logs. The callback can run on any
   thread that calls `dlopen`. dyld also calls it
   once for every image already loaded; those were checked in step 4. Registering it before any hook
   leaves no window in which an image load goes unchecked.
9. Install the hooks, unless `peninsulaSeen` is already set (a `DynamicPen*` image loaded between
   step 4 and step 8 by another thread); then stop with nothing installed. First the
   Objective-C hooks (§8.4 pill token, §8.5 geometry), then `MSHookFunction(S, …)` last. Each
   Objective-C hook calls, and compares `MSHookMessageEx`'s reported original against, the exact
   implementation pointer fingerprinted in step 5 (never a fresh `method_getImplementation`), so a
   swizzle between steps 5 and 9 is detected. The first mismatch stops installation: no further hook
   is installed and S is not hooked; hooks installed before the mismatch never change a value and
   forward to the verified Apple implementation, so an interposer is bypassed for those methods. Read S's
   first 16 bytes back: they must not equal the §8.3 words (at least one word differs; a one-instruction
   patch changes only the first). Save them for the latch, then publish them with an atomic release
   store of a `ready` flag. While
   `ready` is not set (acquire load), the replacement returns 2532 and does not decide the latch, so a
   thread that reaches S during installation (another tweak's thread, for example) cannot race the
   saved words. The pill `init` cannot run before `ready`: it is reached only after a creator got
   2556, which needs the latch. If the words did not change, log it and never set `ready`; the other
   hooks stay inert, because the latch can only be decided from S's replacement.

### 8.3 Resolution and fingerprints

- Image bases: SpringBoard from `dladdr(dlsym(RTLD_DEFAULT, "SBEnableJindo")).dli_fbase`, SBUI from
  `dladdr(dlsym(RTLD_DEFAULT, "SBUIIsSystemApertureEnabled")).dli_fbase`. `S` from
  `dlsym(RTLD_DEFAULT, "SBFEffectiveArtworkSubtype")`, which must lie in SpringBoardFoundation;
  `SBSEnableJindo` from `dlsym`, which must lie in SpringBoardServices.
- On arm64e, `dlsym` and `method_getImplementation` return signed pointers. Strip them
  (`ptrauth_strip(p, ptrauth_key_asia)`, as `probe/src/DNPCode.m` does) before any range
  check or code read. Calls go only through the original signed pointers.
- Code reads use `vm_read_overwrite` (never fault). All words must match exactly:
  - `SBFEffectiveArtworkSubtype`, 17 words: `d503237f a9bf7bfd 910003fd b025c608 f940cd08 b100051f
    540000a1 b025c608 f940c900 a8c17bfd d65f0fff b025c600 91066000 d028b461 913a2021 940233ef 17fffff7`.
  - `SBSEnableJindo`, 5 words: `b00000e0 911b5000 b0000101 9118e821 145abe07` (§7.3).
  - Each **stage-1** allowlisted site (tier A, table below): 9 words from site − 0x10 to site + 0x10,
    and the `bl` at the site, decoded from its word, must reach a stub that resolves to S (the probe's
    `DNPDecodeStub` shapes). No absolute address is hard-coded: run 2's addresses (for example stub S at
    `0x201f76300`) include the shared-cache slide, which changes on a full reboot. The words themselves
    are PC-relative and do not change.
  - Objective-C hook targets: the IMP must lie in the expected image, its type encoding must match and
    its first words must match the run-2 dump:
    - `-[SBSystemApertureStatusBarPillElementProvider init]`, first 16 words: `d503237f d10103ff
      a90157f6 a9024ff4 a9037bfd 9100c3fd aa0103f4 aa0003f3 940929d4 340000c0 95a1ce45 f127f01f
      54000220 f12bb01f 540001e0 f008f728`; encoding `@16@0:8` (confirmed in run 2's focus class dump,
      L3).
    - `-[SBUISystemApertureLayoutMetrics sensorRegionSize]`, 15 words: `d503237f a9bf7bfd 910003fd
      94794fb4 9401798f 7100001f b0000168 fd43b100 b0000168 fd43b501 1e601c20 b0000168 fd43b901
      a8c17bfd d65f0fff`; encoding `{CGSize=dd}16@0:8`.
    - `-[SBUISystemApertureLayoutMetrics minimumScreenEdgeInsets]`, 9 words: `d503237f a9bf7bfd
      910003fd 94017de9 1e604001 1e604002 1e604003 a8c17bfd d65f0fff`; encoding
      `{NSDirectionalEdgeInsets=dddd}16@0:8`.

Call-site table (`bl` offset; the hook compares the return address with offset + 4). Only tier A is
in the stage-1 allowlist. The stage-2 rows (§7.7 tier B) are recorded so that a later, evidence-based
addition needs no new device run:

| Image | Offset | Stage | Words −0x10…+0x10 |
| --- | --- | --- | --- |
| SpringBoard | `65dac` | 2 | `94293661 1400003a 941b8ce4 34000240 95b43155 f12bb01f 54000060 f127f01f 540001a1` |
| SpringBoard | `c5834` | 1 | `aa1503e2 942a39ce 941a0e42 340002e0 95b2b2b3 f12bb01f 54000060 f127f01f 54000241` |
| SpringBoard | `da298` | 1 | `f8746a60 942a050d 9419bba9 34000560 95b2601a f12bb01f 54000060 f127f01f 540004c1` |
| SpringBoard | `14dff0` | 2 | `90003781 9104b021 95b096c2 340000c0 95b090c4 f127f01f 52815d88 fa481004 1a9f17e0` |
| SpringBoard | `1afcc8` | 2 | `a9bf7bfd 910003fd 9416651d 340000c0 95af098e f127f01f 52815d88 fa481004 1a9f17e0` |
| SpringBoard | `25815c` | 2 | `b4000081 a9417bfd a8c24ff4 d65f0fff 95ac6869 f12bb01f 54000060 f127f01f 54ffff21` |
| SpringBoard | `324bc0` | 2 | `95a93e0c 95a93e07 9410915f 34000220 95a935d0 f12bb01f 54000060 f127f01f 54000181` |
| SpringBoard | `3b4e80` | 2 | `941e6304 95a6fd4b 940e50af 34000280 95a6f520 f12bb01f 54000060 f127f01f 540001e1` |
| SpringBoard | `428fc0` | 1 | `910003e0 95a52ccb 940c805f 34000ba0 95a524d0 f12bb01f 54000060 f127f01f 54000b01` |
| SpringBoard | `457c0c` | 2 | `9404a343 37000260 940bc54c 34000220 95a469bd f12bb01f 54000060 f127f01f 54000181` |
| SpringBoard | `47bfbc` | 2 | `d0001e01 9104b021 95a3decf 340000c0 95a3d8d1 f127f01f 52815d88 fa481004 1a9f07f6` |
| SpringBoard | `4ab1d8` | 2 | `aa1303e0 941a3d85 940a77d9 34000120 95a31c4a f12bb01f 54000060 f127f01f 54000081` |
| SpringBoard | `4fe9ec` | 1 | `aa0103f4 aa0003f3 940929d4 340000c0 95a1ce45 f127f01f 54000220 f12bb01f 540001e0` |
| SpringBoard | `5d0954` | 2 | `14000002 2f00e408 9405e1fa 34000260 959e866b f12bb01f 54000060 f127f01f 540001c1` |
| SpringBoard | `6c10d4` | 2 | `f100091f 540009a2 9402201a 34000a00 959ac48b f12bb01f 54000060 f127f01f 54000961` |
| SpringBoard | `749360` | 1 | `aa1503e0 9598abb7 910163e0 9598abb5 9598a3e8 f12bb01f 52813f88 fa481004 9a9f0288` |
| SpringBoard | `7494cc` | 1 | `910083fd aa0003f3 9598ac07 f90007e0 9598a38d f12bb01f 54000060 f127f01f 54000261` |
| SpringBoard | `74956c` | 1 | `910083fd aa0003f3 9598abdf f90007e0 9598a365 f12bb01f 54000060 f127f01f 54000261` |
| SpringBoard | `749984` | 1 | `aa0103f5 aa0003f3 9598aad9 f90007e0 9598a25f f12bb01f 54000060 f127f01f 54001221` |
| SpringBoard | `749d90` | 1 | `aa0103f4 aa0003f3 9598a9d6 f90007e0 9598a15c f12bb01f 54000060 f127f01f 54000701` |
| SBUI | `15db8` | 2 | `900003a1 913bd021 947a66f4 340000c0 947a65c6 f127f01f 52815d88 fa481004 1a9f17e0` |
| SBUI | `6f18c` | 1 | `aa0003f5 947902ec 947902e3 340001d5 947900d1 f12bb01f 54000060 f127f01f 54000221` |

### 8.4 Enable layer: one call-site-scoped hook

- `MSHookFunction(S, replacement, NULL)`. The replacement **never calls the original**: it returns the
  saved native 2532 or 2556. Passing `NULL` for the original pointer (the Substrate API allows it)
  avoids building an unused trampoline, which would have to relocate the `adrp` at S+0xc. Whether
  ElleKit then skips the trampoline is still hypothesis H2 (§8.9): no ElleKit source or binary was
  inspected for M1b. It does not matter for correctness, because the trampoline would never run;
  the step-9 read-back confirms on the device that the patch was installed. Never calling the original
  rules out reentrancy through S itself; reentrancy through the latch decision, which runs Objective-C
  code, is handled by the latch's "deciding" state (below).
- Decision per call:
  1. `ra = ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address)`.
  2. Consume the calling thread's pill token (below) **unconditionally**, before the `ra`
     test: `had_token = consume_pill_token(); matched = is_stage1(ra);`. A short-circuit
     `is_stage1(ra) || consume_pill_token()` would leave the token set at the pill's own call (which
     matches `4fe9ec` + 4) and hand it to a later, unallowlisted S call on that thread.
  3. If `matched || had_token` (the 10 tier-A rows of §8.3, or the token), consult the latch: on
     "yes" return **2556**; on "no", "undecided" or "deciding" return 2532, except that the decision
     itself is made at site `749360` (below). When `had_token` is set, log whether `ra` was
     `4fe9ec` + 4 (the cross-check below).
  4. Every other caller gets 2532.
- **Latch.** One atomic with four states: undecided, deciding, yes, no (sequentially consistent loads
  and compare-and-swaps; a plain store is never used).
  - **Trigger.** It is decided at site `749360` (`-[SBSystemApertureController
    initWithWindowScene:]` +0x1d8), on the main thread (`pthread_main_np()`), after `ready` is set
    (§8.2 step 9). In the traced flow this is the first aperture site: the controller is created at
    `_configureForConnectingWindowScene:…` +0x244…+0x260, before the creators, the pill and
    `_completeStartupAfterMainSceneConnect:` (§7.4), and the main window scene is connecting, so
    `UIScreen` is expected to be set up (hypothesis, §8.5). Every other allowlisted call before that (on
    any thread, including `6f18c`) gets 2532 without deciding and is logged once per site with its
    offset and thread; this is the stock answer, since no aperture exists yet (residual risk §8.7
    risk 5). If `749360` is reached off the main thread, it gets 2532, nothing is decided, and that is
    logged.
  - **Tentative trigger (0.1.1, §8.10).** Site `da298` (`-[SpringBoard _enableActivities:]` +0x9c),
    if reached on the main thread while the latch is undecided, runs the same decision but stores only
    "yes": if a check fails, the latch goes back from deciding to undecided (compare-and-swap) and
    `749360` decides later exactly as above. Off the main thread `da298` gets 2532, as before.
  - **Decision.** Compare-and-swap undecided → deciding; if that fails, answer from the current state
    (a reentrant call during the decision sees "deciding" and gets 2532, logged once as a native answer
    with latch deciding). Then evaluate,
    in order: the tweak is still armed (kill switch absent, arm file present; M1b); S's entry words still equal the words read back in §8.2
    step 9; the notch check passes (§8.5); `SBSEnableJindo()` returns true (a side-effect-free flag
    read, L3 chain §7.3, fingerprinted in §8.3); and, last, `peninsulaSeen` is clear. Finally
    compare-and-swap deciding → yes (all passed) or deciding → no. If that swap fails, the add-image
    callback has already stored "no" (§8.2 step 8), and "no" stands. The callback's own swap retries
    while the latch reads undecided or deciding (needed since 0.1.1, where a tentative decision can
    move deciding back to undecided), so it always ends in "yes" or "no". So a `DynamicPen*` load
    during the decision always wins, and neither side can overwrite the other.
  - "No" holds for this SpringBoard lifetime: every site gets 2532, which is stock behavior. After
    "yes" no site falls back, because a later 2532 at the pill site would itself assert (§7.4).
- **Pill token (defense in depth, C5-2).** `MSHookMessageEx` on
  `-[SBSystemApertureStatusBarPillElementProvider init]` arms a one-shot token for the calling thread,
  calls the original, and clears the token when it returns. The first S call on that thread consumes it. Run 2
  shows that the pill's own call at +0x28 is the first S call after entry (§7.4). So even if another
  hook chained in front of ours changed `x30`, the pill gets the same answer as its creator and cannot
  assert. The `x30` match at `4fe9ec` + 4 is logged as a cross-check.
  M1b implementation, which replaces the earlier "thread-local token" and "Logos `%hook`" wording:
  - The token is one global atomic owner slot: 0 when free, otherwise the arming thread's `pthread_t`.
    Arming is a compare-and-swap from 0; only the owning thread can consume it (compare-and-swap from
    its own identity back to 0). Another thread's S call never sees it. A nested or concurrent pill
    `init` while the slot is held gets no token (logged once); its creator's answer still holds. The
    token is armed only after `ready`.
  - The clear runs in `@finally`. The earlier note ("nothing in SpringBoard catches it, so no
    `@finally` is needed") rested on an unverified assumption about SpringBoard's exception handling.
    If a caller further up did catch an exception from the original, the token would stay armed and
    the next S call on that thread, from any caller, would get the latch's answer. `@finally` costs
    nothing on the normal path.
  - ARC: the replacement is a plain C function with `ns_consumed` on the receiver and
    `ns_returns_retained`, and the saved original is typed the same way. The compiled code (§8.9)
    retains the receiver, calls the original with `blraaz`, and releases once, which is balanced.
    Without `-fobjc-arc-exceptions`, an exception unwinding through the replacement can leak the
    receiver but never over-releases it. A leak on a path that was already exceptional is acceptable;
    the flag was not added because it would change code generation for the whole dylib.
- **Why `x30` is the real caller.** `zDynamicNotch.dylib` sorts after every installed TweakInject
  image and loads after them (§7.6); the guard refuses otherwise (§8.2 step 4). So our patch on S is
  the last one installed during injection, and the outermost. Every S site is a `bl` through a stub
  that branches without linking, so `x30` is site + 4.
- **Reach of site `6f18c` (process-wide).** Allowing SBUI `6f18c` makes `SBUIIsSystemApertureEnabled()`
  return true in SpringBoard (it then tail-calls `SBSEnableJindo`, natively true) for **every** caller,
  not only aperture code. An island phone behaves the same way, and the site is required: Live
  Activities and the aperture's scene elements test this function. Its 12 scanned callers:
  - attributed: `-[SBActivityManager _activityStartedWithContentUpdate:]` (`25b980`),
    `-[SBActivityManager _handleActivityAlert:payloadIdentifier:present:]` (`25c08c`),
    `-[SBSystemApertureSceneElement initWithScene:…]` (`697c9c`), SBUI
    `-[SBUISystemApertureElementUnassociatedContext _logErrorForSelectorIfNeeded:]` (`516fc`), SBUI
    `-[SBUISystemApertureElementPresentationSession activateWithElementProvider:]` (`66b68`);
  - unattributed: SpringBoard functions `60348` (tail call at `60454`), `2f80f4`, `498390`, `6d3abc`,
    `70701c` (two sites) and SBUI function `63858`, which lies after
    `SBUIProudLockContainerViewControllerConfigurationDefault` and whose purpose is unknown.

  Callers in images the probe did not scan (for example CoverSheet) are affected too. This is a
  residual risk (§8.7) with its own test items (§8.8).
- **Not hooked**: `SBEnableJindo`, `SBSEnableJindo` (natively true), `SBSIsSystemApertureAvailable`,
  `SBUIIsSystemApertureEnabled` itself (true in SpringBoard through site `6f18c`, above), MobileGestalt,
  `sb_thisDeviceDisplayShape`/exclusion area, `UISDisplayContext`, the status-bar providers, the
  recording indicator and Face ID classes. Apps keep the notch status bar and stock 2532 behavior.

### 8.5 Geometry layer

`MSHookMessageEx` on two `SBUISystemApertureLayoutMetrics` methods (never inline patches). Each
replacement calls the original first and returns it unchanged unless the latch says "yes". Because the
notch check is a condition of "yes", the island never runs with island-phone geometry: if the notch
cannot be confirmed, the whole tweak stays stock.

- **Notch check**, evaluated on the main thread while the latch is decided at site `749360`, or
  first at `da298` in 0.1.1 (§8.4; a failure there leaves the latch undecided and `749360` evaluates
  it again):
  `UIScreen.mainScreen` must respond to `_exclusionArea`, the result must be a
  `UISDisplaySingleRectShape` (`isKindOfClass:`) that responds to `rect`, and the rect must equal
  `N = {{343/3, 0}, {484/3, 101/3}}` (114.333, 0, 161.333, 33.667) within 0.01 pt. These are the
  getters the probe read (`probe/src/DNPLiveState.m`). Any failure at `749360`, including nil or an
  unexpected class, decides the latch "no" (logged once). That the exclusion area is already
  available when the controller's `init` reaches site `749360` during scene connection was a
  hypothesis (the probe read it at `didFinishLaunching`); device test 1 supports it by inference,
  because the 0.1.0 island ran and only `749360` could store "yes" then (§8.10). If it is not
  available, the result is a stock launch with a log line, not a half-enabled island.

| Method | Replacement value | Evidence |
| --- | --- | --- |
| `-sensorRegionSize` | `N.size` exactly (`{484/3, 101/3}`) | §7.5; `_inertSize` follows |
| `-minimumScreenEdgeInsets` | `.top = 0`; leading, trailing and bottom keep the original 11.333 | §7.5 |

Expected idle island: `minimumSensorRegionFrame` = width 161.333 centered in a 390 pt view (x 114.333),
y 0, height 33.667, which is exactly `N`.

`-interSensorRegionInWindowSpace` is **not hooked** in stage 1. Its consumers are not identified, so any
replacement value would be a hypothesis. The device test checks whether its native value
`{213.333, 11.333, 9, 36.667}` shows up as an artifact (§8.8). Its 25 words, for a later stage:
`d503237f 6dbd23e9 a9014ff4 a9027bfd 910083fd aa0003f3 94794fa2 9401797d 7100001f b0000168 fd43bd00
d2e80da8 9e670101 1e601c28 aa1303e0 94017dc5 1e604001 b0000168 fd43b903 1e645002 1e604100 a9427bfd
a9414ff4 6cc323e9 d65f0fff`; encoding `{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8`.

### 8.6 Failure behavior

- Before the latch: any failed check means stock behavior (2532 everywhere, original geometry). This
  includes the notch check: an unexpected exclusion area decides the latch "no", never an island with
  island-phone geometry (§8.5).
- After "yes": nothing falls back. The crash guard (§8.2 steps 3 and 6) and the kill switch are the
  backstop.
- No assertion, exception or `abort` anywhere; every unexpected value is logged once and answered
  with the stock value.

### 8.7 Residual risks (owner decisions at the M1a gate)

1. A `DynamicPen*` image opened after our `%ctor` (§6.9). Mitigated before the latch, log-only after.
2. A hook on S installed after ours, outside the injector (for example a later `dlopen`). If it
   chains with a different `x30`: before the latch, the decision's entry-word check sees the new patch
   and decides "no" (stock); after "yes", allowlisted sites reached later (`428fc0`, every
   `SBUIIsSystemApertureEnabled` caller through `6f18c`) get 2532 while the aperture runs (the risk-9
   combination), and the pill keeps 2556 through the token. If it short-circuits after the latch, the
   pill could get 2532 and assert. Nothing in run 2's configuration does this; the crash guard is the
   backstop.
3. The other image noted in §7.6 is not refused.
4. Out-of-process clients still see `SBSIsSystemApertureAvailable() == NO` (their own once-cache). The
   island's elements come from SpringBoard, so this is expected to be harmless, but it is unverified.
   Device test 1 (no timer activity) keeps it open as hypothesis B (§8.10).
5. `SBUIIsSystemApertureEnabled()` becomes true for every caller in SpringBoard (§8.4), including seven
   unattributed callers and callers in unscanned images. "Keeps 2532" holds only for direct callers
   of S. Before the latch is decided (from `ready` at the end of `%ctor` to site `749360`, up to about
   2 s in run 2's timing), the allowlisted sites, `6f18c` included, answer 2532, and after "yes" they
   answer 2556. Neither stock SpringBoard nor an island phone flips this answer within one process; a
   caller that caches the early NO would disagree with the running aperture. Each such pre-latch call
   is logged once per site (§8.4), so the device test shows whether it happens.
   `-[SpringBoard _enableActivities:]` is such a caller (one-shot observer creation at `da298`); since
   0.1.1 that site may decide the latch tentatively (§8.10).
6. Unscanned images and later runtime paths. The scan covered SpringBoard and SBUI, and the trace
   covered the creation path. Code in other images still gets 2532 from S (and NO from
   `SBSIsSystemApertureAvailable`) while the aperture runs, and later events (a Live Activity starting,
   expansion, banner interception) were not traced. If one of them asserts, the crash can come long
   after launch. The crash guard trips only on three attempted launches within 10 minutes; a slower loop
   needs the kill switch, whose use is part of the M1b test procedure.
7. Three deliberate resprings within 10 minutes also trip the crash guard. Recovery: delete
   `tweak.launches`, which clears every refusal state.
8. **Privacy dots under an expanded island (expected, owner decision).** By the plan's own geometry an
   expanded island spans x 11.333…378.667 from y 0 in the "SystemAperture" scene (level 10000002,
   §7.4). The classic camera and microphone dots are drawn by `SBRecordingIndicatorWindow` (window
   level 1125, run 2 live state) in the right ear of the status bar, and their sites stay on 2532
   (§7.7). So the expanded island **will** cover them (L2 inference: the cross-scene ordering is not
   measured); a compact island may too. This breaks AGENTS.md hard rule 4 and blocks M1b acceptance.
   Owner decision now: (a) accept it as a known M1b failure that must be fixed before acceptance, with
   the fix designed from device evidence; or (b) name a mitigation to try in the M1b build, for
   example ordering the indicator above the aperture or moving the dots while the island is expanded.
   Either option is a new, separately reviewed hook on privacy classes, which §8.4 currently excludes.
   Recommendation: (a), so that no privacy-class hook ships before the overlap is seen on the device.
   The same geometry predicts that a compact island (the notch's 161.333 pt plus its leading and
   trailing views, in the scene above the status bar, whose ears keep their split layout) covers part
   of the status-bar time and battery; ROADMAP's "no clipped content" item and §8.8 check it.
   **Owner decision (M1b): option (a).** The overlap is an accepted, unresolved development defect
   for controlled testing only, not acceptable product behavior. No speculative privacy-class hook
   ships. Before normal use or M1b acceptance, the camera and microphone indicators must be visible
   and correct in every presentation state, and the time and battery legible wherever a stock
   iPhone 14 Pro shows them (an expanded island covers them natively). If the first supervised
   test shows hidden indicators, the experiment stops immediately, the tweak is disabled, and a
   correction is designed and reviewed separately. The indicator checks run before the soak
   (DEVICE_TESTING.md §11.6 standing rule and stage 3, §11.7).
9. **Untraced 2532 paths in stage 1 (owner decision).** Stage 1 leaves 14 scanned subtype sites on
   2532 whose behavior was not traced: the 12 tier-B sites and the excluded `26793c` and `3c0b14`
   (§7.7). They keep 2532 **while the aperture runs**, which stock SpringBoard never does. The inline
   idioms' 2532 path is not in the 9-word windows (in the pill `init`, the same path was the
   assertion); the boolean helpers (`1afcc8`, `14dff0`, SBUI `15db8`) return false to callers that
   were not enumerated, and `47bfbc` keeps its result in a register for code that is not shown. Only
   `25815c`'s 2532 path is visible, and it returns. If one of them asserts when reached from live
   aperture code, SpringBoard crashes in stage 1, possibly long after launch. Backstop: the crash
   guard for fast loops, the kill switch for slow ones (risk 6). Owner decision now: (a) accept this
   for the first M1b device test; a crash log then identifies the function by offset, and promoting
   that site (below) is the fix; or (b) approve one more bounded, read-only probe run that dumps these
   14 functions before M1b. Recommendation: (a), given the priority on a working implementation and
   that no current evidence points at a specific site. **Owner decision (M1b): option (a).** No new
   probe run and no IPSW download; the device test's soak item covers it.

   **Promotion rule** (stage 2, any site): trace the function's identity and callers and its **2556**
   branch (what enabling the site does) before adding it; for a helper, also its callers. A crash traced
   to a site's 2532 path is evidence for promoting it, after that trace.
10. **The native call ran before the crash guard counted a launch (resolved in M1b).** `%ctor` calls
    S once, which may run its once-block (`MGCopyAnswer`, `-intValue`) inside the dyld initializer.
    Neither probe run called a gate, so this is unobserved. In the plan as reviewed at M1a the call
    came before the guard's write, so a crash or hang there would never have been counted, and
    recovery would have been a reboot. **Resolution:** the persistent attempt record moved ahead of
    the call (§8.2 step 6, then step 7). Tradeoffs, accepted:
    - Counting now starts at the first operation that can crash SpringBoard. Steps 1–5 only read
      files, `sysctl`, the dyld image list, symbols and code words (`vm_read_overwrite`, which does
      not fault), so a refusal there still never counts.
    - A step-7 refusal (S ≠ 2532) counts as an attempt. It is a deterministic stock launch, so the
      worst case is a trip after three such launches, which only keeps the tweak off.
    - The guard's meaning changes from "hooked launch" to "attempted launch". Unarmed launches never
      count (step 2 comes first).
    - The record is written atomically (temporary file and rename) without `fsync`. It survives a
      SpringBoard crash or hang, because the data is in the kernel's buffer cache. A kernel panic in
      the same second could lose it; that case is out of scope (a panic reboots the phone stock).
    No separate sentinel file was added: the existing record already is one.

### 8.8 Device test items (supervised, after the M1b gate)

- **Blocking**: an expanded island (scene level 10000002) is expected to cover the classic privacy dots
  (`SBRecordingIndicatorWindow`, level 1125, kept on 2532; §8.7 risk 8). Check with camera and
  microphone in use, in the compact and expanded states. M1b is not accepted while they are hidden.
- A duplicate legacy status-bar pill or lock glyph.
- Face ID unlock, the lock glyph on the lock screen and CoverSheet, and the home-screen and
  lock-screen layouts, with `SBUIIsSystemApertureEnabled` true (§8.4, risk 5).
- Whether the unhooked `interSensorRegionInWindowSpace` produces a visible artifact (§8.5).
- A compact island against the status-bar time and battery in the ears (expected overlap, §8.7
  risk 8).
- Visual corner radius of the idle and compact island against the notch (M2 polish), and whether the
  compact and expanded island's vertical position follows the hooked metrics (ARCHITECTURE.md
  hypothesis).
- Stage 2, each only with evidence (for example a missing island behavior, or a crash traced to a
  site's 2532 path) and after the §8.7 promotion rule (identity, callers, 2556 branch): the 12 tier-B
  sites, `26793c`, `3c0b14`, callers in unscanned images, and a hook on
  `interSensorRegionInWindowSpace`.
- A Live Activity, an expansion and a banner each exercised for several minutes, watching for a
  SpringBoard crash that a stage-1 site on 2532 would cause (§8.7 risk 9).
- ElleKit's patch of a shared-cache function whose first four instructions include an `adrp`: the
  trampoline is never executed, but confirm the patch installs and S's entry words change (§8.2 step 9).
- The crash guard and the kill switch, each exercised once, including recovery from a tripped guard
  and a guard file that survives a respring before the first unlock (DEVICE_TESTING §11.6 stage 6,
  optional step).
- First hooked launch: the step-7 log line appears (§8.7 risk 10), the latch is decided at `749360`
  with the notch check passing (§8.5), and the pre-latch log lists every allowlisted call made before
  it (§8.7 risk 5).

The owner procedure for these items is DEVICE_TESTING.md §11.

### 8.9 M1b implementation record

**Coordinator decisions at the M1a gate** (binding for stage 1): tier A only; tier B, `26793c` and
`3c0b14` excluded until evidence supports promotion (§8.7 promotion rule); `SBSEnableJindo` stays
native; atomic latch, fingerprints and pill token kept; measured notch geometry;
`interSensorRegionInWindowSpace` not hooked; recording indicator, ProudLock, MobileGestalt and
`UISDisplayContext` stock; `zDynamicNotch.dylib` and the load-order guard approved; DynamicPeninsula
refused before activation, with the late-load risk accepted for supervised testing only and no live
unhooking; the other non-Apple image not refused by name; the process-wide
`SBUIIsSystemApertureEnabled` effect accepted with regression checks; `c5834` provisional, and the
first removal candidate if startup misbehaves; risks 8 and 9 option (a); risk 10 resolved by moving
the record (§8.7); disabled by default until armed.

**Module map** (`tweak/src/`):

| File | Role |
| --- | --- |
| `DNTTweak.m` | Constructor: the §8.2 order, one log line per refusal. |
| `DNTRules.h` | Pure C decisions: arming, guard parse/decide/serialize, latch, token, site index, answer table, notch tolerance, load-order names, the TweakInject directory scan (read errors refuse). Compiled by the host test. |
| `DNTFingerprints.h` | Pure C tables: S and `SBSEnableJindo` words, the 10 tier-A sites, the three method fingerprints. Compiled by the host test. |
| `DNTEnvironment.m` | Exact target and arming. |
| `DNTCrashGuard.m` | Guard file read (step 3) and record (step 6). |
| `DNTLoadOrder.m` | Step 4. |
| `DNTResolve.m` | Step 5 (§8.3). |
| `DNTEnable.m` | S replacement, latch, pill token, add-image callback, hook installation. |
| `DNTGeometry.m` | The two metric hooks and the notch check. |
| `DNTLog.m` | os_log handle. |
| `DNTTrace.m` | 0.1.2 diagnostic only (§8.11): one-time caller trace and activity-observer state dumps. Changes no answer. |
| `DNTMemory.m` | Shared (0.1.3): `DNTRead`, `DNTStrip`, `DNTCodeMatches`, `DNTResolveStub`. |
| `clockangel/DNCTweak.m`, `clockangel/DNCRules.h` | The ClockAngel dylib (§8.14): identity, resolution, the one `SBUIIsSystemApertureEnabled` hook, its own guard file. It also compiles `DNTLog`, `DNTEnvironment`, `DNTCrashGuard` and `DNTMemory`. |

**Code-generation evidence** (disassembly of the linked `zDynamicNotch.dylib`, `otool -tvV`; Confirmed,
for the M1b build):

- `DNTSubtypeReplacement` has its own `pacibsp` prologue, which signs the incoming `x30`; it then saves
  that signed value (`mov x19, x30`) and strips it with `xpaci`. The strip is required: `x30` arrives
  as a plain return address (ElleKit's entry branch skips S's own `pacibsp`), and the replacement's
  prologue signature is what `xpaci` removes before the site comparison. It returns with `mov w0, #2532` or `#2556`; writing `w0`
  zero-extends into `x0`, so the `long` return is correct. The token compare-and-swap (`casal`) comes
  before the acquire load of `ready` (`ldaprb`), as §8.4 requires.
- `DNTPillInitReplacement`: `objc_retain_x20`, `blraaz` to the original, `objc_release_x20`; balanced.
- S is 17 words and its only backward branch (word 16) targets word 7, so nothing branches into the
  first 16 bytes; an entry patch of up to four instructions is safe.
- The linked image calls the `MSHookFunction` stub once and the `MSHookMessageEx` stub twice (the pill
  hook and the shared getter-hook helper used for both metrics).

**Hypotheses still open:** H2 (ElleKit builds no trampoline when the original pointer is `NULL`;
irrelevant to correctness, §8.4); the exclusion area is available at site `749360` (§8.5; supported
by inference from device test 1, §8.10) and, if it runs first, at `da298`; that the
pill's call is the first S call on its thread after `init` entry holds outside the traced flow
(§7.4). The device test decides them.

**Host tests** (Mac, no device):

- `scripts/test-tweak-rules.sh` compiles `DNTRules.h` and `DNTFingerprints.h` with the host compiler
  and checks the arming truth table, guard parsing, recency, decisions and serialization (including
  a record/record/trip round trip), latch transitions (including the tentative `da298` decision:
  only `749360` and `da298` can decide) and the token, the site index and the
  answer rule (not ready is 2532 for every input, then named cases; tier B and the untraced sites get
  2532), the notch tolerance, the load-order names, the TweakInject directory scan (end of directory,
  read errors at the first entry, mid-listing and in place of the end, and the 512-entry bound),
  the 0.1.2 caller trace (key encoding, the slot set including full and duplicate cases, the Apple
  image-path rule, and that `kDNTEnabledWords` ends where the `6f18c` window starts),
  and the fingerprint tables against run 2: all three S stubs decode to one target, both
  `SBSEnableJindo` stubs agree and differ from S, every tier-A `bl` reaches its image's S stub from
  the derived image bases, and each window's word 5 compares with 2556 or 2796.
- `scripts/test-decode-rules.sh` (the probe's stub decoder, shared with the tweak).
- `scripts/verify-tweak-package.sh` checks the `.deb`: package fields, exact payload, filter,
  rootless paths, arm64e and minimum OS, install name and rpath, the substrate link, that the hooking
  imports are exactly `MSHookFunction` and `MSHookMessageEx` with the expected call counts, banned
  imports, and that the excluded scopes (`interSensorRegion`, MobileGestalt, recording indicator,
  ProudLock, `UISDisplayContext`) do not appear. `scripts/verify-package.sh` stays the probe's strict
  read-only check and rejects the tweak.

### 8.10 Device test 1: missing timer activity (0.1.1 correction)

**Owner-reported results (0.1.0, first supervised test).** Install and arming worked; two intentional
armed resprings worked; no unexpected respring and no SpringBoard crash report. Sleep Focus animated
the island, and tapping the notch gave a haptic and expanded it. Starting a timer produced **no**
visible activity in the island. Privacy indicators and Now Playing were not reached. Console.app was
not captured, so the §11.4 log lines from that launch are not available. Two `appleh13camerad`
analytics reports exist; **hypothesis**: unrelated, because the tweak's filter injects only into
SpringBoard and nothing in it talks to the camera daemon.

**Confirmed from existing evidence (L3, run 2 dumps and §7.7):**

1. `-[SpringBoard _enableActivities:]` is the only code that creates the activity observer (the only
   `SBActivitySystemApertureElementObserver` classref, `da2b0`). Decoded words (the `da290`, `da298`
   and `da2b0` windows): an ivar store and a message to it (+0x84…+0x90, selector not decoded),
   `bl SBEnableJindo` (+0x94), `cbz w0` (+0x98, to +0x144), `bl S` (+0x9c), `cmp #2796; b.eq` (to
   +0xb0), `cmp #2556; b.ne` (to +0x144), then the classref and `objc_alloc_init` (+0xb4, +0xb8;
   stub `0x201f78190`). The observer is created once, only if S answers
   2796 or 2556 **at that moment**; nothing else re-runs the test. Stock run 2 shows the ivar nil.
2. `SBUIIsSystemApertureEnabled` has no cache (§7.3), so `SBActivityManager`'s per-activity tests
   (`25b980`, `25c08c`) follow the latch after "yes"; they are not a cached decision.
3. Up to 0.1.0 the latch was decided only at `749360`, and every allowlisted call before it,
   `da298` included, got 2532 (§8.4).
4. The SpringBoard-internal aperture works (latch "yes": the Focus element and tap-to-expand ran),
   which rules out a stock launch.

**Not established (the ordering):** whether `_enableActivities:` runs before or after
`-[SBSystemApertureController initWithWindowScene:]`. Its caller is not in any run-2 dump, and the
main scene was already connected when the probe ran at `didFinishLaunching` (`connectedScenes=1`), so
both orders are consistent with the data. No new probe run or IPSW was used (risk 9 decision).

**Hypotheses for the missing activity, in order of evidence:**

- **A (leading).** `_enableActivities:` runs before `749360`, receives 2532 at `da298`, skips the
  observer for this SpringBoard lifetime, and Live Activities never reach the island while
  SpringBoard's own elements do. It matches every observation and §8.7 risk 5 predicted this kind
  of cached early NO. It is not proven, because the order is unknown.
- **B.** Out-of-process clients still see `SBSIsSystemApertureAvailable() == NO` (§8.7 risk 4) and
  withhold island content. Fixing it would need injection outside SpringBoard, which is out of
  scope. (Correction in §8.11: a dumped client-side gate of this kind does exist, SBUI `66b68`.)

**Correction (0.1.1), smallest change that removes A without new reach:** `da298` may also decide the
latch, **tentatively**. On the main thread with the latch undecided, it runs the same checks as
`749360` (armed, S entry words, notch, `SBSEnableJindo`, no `DynamicPen*`). If all pass it stores
"yes" and answers 2556, so the observer is created. If any check fails it returns the latch to
"undecided" (compare-and-swap; an add-image "no" still wins, because the callback retries its swap,
§8.4), answers 2532 and logs once, and
`749360` decides exactly as before. Consequences:

- If `_enableActivities:` runs after `749360`, nothing changes (the latch is already "yes").
- If it runs before and the checks pass, "yes" is stored earlier. The allowlisted sites reached
  between `da298` and `749360` (for example SBUI `6f18c`) then get 2556 earlier, as on an iPhone 14
  Pro; no new site is allowlisted and tier B stays excluded.
- If it runs before and a check fails (for example the exclusion area is not ready yet, §8.5), the
  launch behaves as 0.1.0 did.
- Off the main thread `da298` keeps the native answer (logged once), as before.

A one-time `subtype: first island answer at …` line per allowlisted site was added, so the next
supervised test shows from Console.app alone which branch ran (a `da298` decision line, a `da298`
island line after `749360`, or neither). If the timer is still missing although `da298` decided
"yes" or was answered after "yes", hypothesis A is refuted, and B or an untraced tier-B site is next; a further change needs new
evidence and a separate review.

### 8.11 Device test 2: timer still missing (0.1.2 diagnostic build)

**Owner-reported results (0.1.1, 2026-12-13).** SpringBoard resprang normally; Personal Focus showed
in the native island on the second respring; the Clock timer still did not appear. Console.app
showed the conflict guard, fingerprints, hook installation, geometry and pill-token lines. The lines
the owner quoted:

```
16:20:25.409338  subtype: native answer at SBUI+0x6f18c (latch undecided, main thread)
16:20:25.454396  geometry: sensorRegionSize 125.000 x 36.667 -> notch
16:20:25.456213  subtype: pill token consumed at SB+0x4fe9ec (expected)
16:20:28.438461  subtype: first island answer at SB+0xda298
```

The capture may be incomplete (the latch line was not quoted), so only what these lines imply is used.

**Confirmed:**

1. **Hypothesis A is refuted for this launch.** `first island answer` is logged only when the latch
   already reads "yes", so `-[SpringBoard _enableActivities:]` ran about 3 s after the latch was decided
   (the geometry line needs "yes") and got 2556 at `da298`. A `da298` decision would log `latch:
   decided … at SB+0xda298` instead; none was quoted.
2. **The observer branch was taken (L3).** After `bl S` at +0x9c the code compares with 2796 (`b.eq`
   to +0xb0) and 2556 (`b.ne` to +0x144); +0xb0/+0xb4 load the `SBActivitySystemApertureElementObserver`
   classref and +0xb8 calls `objc_alloc_init`. So with 2556 the observer is allocated. What follows
   (+0xbc: `adrp`, `ldrsw` of an ivar offset, `ldr` of the old value) is the start of the store; how
   the observer is registered with `SBActivityManager` or the aperture is **not dumped**. Passing
   `da298` therefore does not prove registration.
3. **One `SBUIIsSystemApertureEnabled` call ran before the latch** on the main thread, about 45 ms
   before the geometry line, and got NO. Its caller is not known (the 0.1.0/0.1.1 log names only the
   S site, `6f18c`).
4. **The 12 scanned callers of `SBUIIsSystemApertureEnabled` do not cache the result in their visible
   windows (L3, 9 words each).** Each one branches on `w0` at once (`tbnz`/`tbz`/`cbz`, `csel` into a
   register, `eor` into a register); none stores it. Whether a register value is stored later, and what
   callers in unscanned images do, is unknown.
5. **A client-side gate exists (L3).** `-[SBUISystemApertureElementPresentationSession
   activateWithElementProvider:]` +0x28 calls `SBUIIsSystemApertureEnabled` and `tbz w0, #0` skips
   0x90 bytes ahead when it is NO (what it skips is not dumped). `SBUIIsSystemApertureEnabled`
   compares the main bundle identifier with `com.apple.springboard` (+0x1c…+0x3c) and, in any other
   process, tail-calls `SBSIsSystemApertureAvailable` (+0xa0), which is cached from MobileGestalt
   (2532 → NO, §7.3). So in every process except SpringBoard this API refuses to activate.
   `-[SBSystemApertureSceneElement initWithScene:statusBarStyleOverridesSuppresser:readyForPresentationHandler:]`
   (`697c9c`, SpringBoard) also tests it. **Inference from class names only** (run-2 class list):
   ActivityUIServices in SpringBoard has `ActivitySystemApertureSceneHandle`, and
   `SBSSystemApertureSceneCreationRequestServer` exists, so island content from other processes
   probably arrives as hosted scenes.

**Not determinable from existing data:** whether `SBActivityManager` receives the timer at all
(`_activityStartedWithContentUpdate:`), whether the observer is registered, which process supplies
the timer's island content, and which client-side checks it makes.

**Hypotheses, in order of evidence:**

- **B (now leading).** The timer's island content comes from another process (the Clock app or an
  activity renderer) that tests `SBUIIsSystemApertureEnabled`/`SBSIsSystemApertureAvailable`, gets NO,
  and never presents or never reports its scene ready. Consistent with: SpringBoard-internal
  elements (Focus) work; the activity observer exists. Supported by the client-side gate (5). If
  confirmed, the fix needs injection outside SpringBoard: an owner decision, not part of stage 1.
- **C.** The observer is created but not registered, or registration needs something that is still
  on 2532 (an unlisted or tier-B site in `SBActivityManager` or the observer). Tier-B `25815c`
  (function `258104`) lies just before `SBActivityManager`'s methods (`25b980`, `25c08c`), so it is
  the first tier-B site to watch; no evidence ties it to activities yet.
- **D.** An early caller cached the pre-latch NO (3). Not supported by any scanned caller (4).

**0.1.2: narrowly scoped logging, no behavior change.** No new hook, no new allowlisted site, no
change to any answer, the latch, the guards or the geometry. `DNTTrace.m` adds, all logged once:

- **`SBUIIsSystemApertureEnabled` callers.** At site `6f18c` (x30 already matched), the return
  address one frame up is the caller of `SBUIIsSystemApertureEnabled`. This is read only if the
  function's first 16 words (+0x00…+0x3c, `kDNTEnabledWords`) matched at startup: with the `6f18c`
  window they cover everything up to the S call. The frame record is built at +0x0c/+0x10
  (`stp x29, x30, [sp, #0x20]; add x29, sp, #0x20`), and the code from +0x14 to +0x50 contains only
  `adrp`/`ldr x0`/`mov`/`add x2` and `bl` (disassembled: no write to `x29`; `cbz w21` at +0x4c skips the
  S call). Both frame records (ours, then the caller's) must be 16-byte aligned and lie wholly inside
  the thread's stack (`pthread_get_stackaddr_np`/`pthread_get_stacksize_np`, no wrap-around), the
  caller's strictly above ours, and both are read with `vm_read_overwrite` (`DNTRead`), so a bad
  pointer is refused or fails the read instead of faulting; the stripped return address must be
  non-zero and 4-byte aligned. Any failure skips the line. A fingerprint
  mismatch turns the trace off and changes nothing else. One line per caller and answer:
  `trace: SBUIIsSystemApertureEnabled island (YES)|native (NO) for call at <image>+0x… (latch …, … thread)`.
  A tail call (SB `60454`) shows up as the call to the function that tail-called it.
- **Unlisted S callers.** `trace: S native for unlisted call at <image>+0x… (…)`, once per call
  address: tier-B and excluded sites, and S callers in unscanned images, with timestamps.
- **Observer state.** After the first island answer at `da298` (whether by a decision there or after
  "yes"), and 1 s after the first island answer to `-[SBActivityManager _activityStartedWithContentUpdate:]`
  (`25b980`; scheduled before, and independently of, the trace table), the main queue logs whether
  `SpringBoard._activitySystemApertureElementObserver` is set. That ivar's name and type are the only
  verified object state (run 2) and are checked before `object_getIvar` reads it. The first time it is
  set, the observer class's own ivar names and type encodings are logged once, as class metadata only
  (no instance reads), so that a later build could check registration against verified ivars. The only
  messages are `+sharedApplication` and `isKindOfClass:`.
  **Limitation:** this shows that the observer was created and stored, and that it still exists when
  the first activity starts. It does **not** show registration with `SBActivityManager` or the
  aperture. The only registration evidence is indirect: a `25b980` line (the manager handles an
  activity) followed or not by a `697c9c` line (a scene element is created).

Bounds and privacy: at most 64 trace entries (then one `all 64 entries used` line); `dladdr` once
per new entry; offsets are image-relative; Apple images are named, any other image is logged as
`a non-system image` (DNTLog.h rule). Compiled code (`otool -tvV` of the linked dylib): the stack
bounds and alignment checks, then `DNTRead(x29, 8)`, the caller-record checks, `DNTRead(record, 16)`,
`xpaci` on the saved x30; no direct load through either frame pointer.

**How the next test decides (DEVICE_TESTING.md §11.10):**

| Evidence at the timer start | Reading | Next step |
| --- | --- | --- |
| Observer nil after `_enableActivities:` | Creation or store failed despite 2556 | SpringBoard-side, new evidence from the log |
| No `25b980` line when the timer starts | `SBActivityManager` never hears of the timer | B: the client side withholds it, or the timer is not an `SBActivity`; Console lines of other processes decide |
| `25b980` YES, then `697c9c` YES, still no island | A scene element exists; the remote scene is not ready or not shown | B: client-side gate (5) |
| `25b980` YES, observer set, no `697c9c` | The observer probably does not act on the activity (registration not directly observable) | C: SpringBoard-side; candidate unlisted S lines from the same moment; the logged observer ivar layout for a verified check |
| An unlisted S line at the timer start (for example `SB+0x25815c`) | A tier-B candidate, with evidence | Promotion per §8.7, separately reviewed |
| A pre-latch `native (NO)` caller with a later stored result | D | Targeted fix at that caller |

### 8.12 Retest 3 (0.1.2): where the timer stops

**Tweak log (owner's Console capture and the archive, respring 16:55:40, timer started about 16:56:00):**
latch "yes" at `749360` (40.757). `_enableActivities:` ran at 43.327 and got 2556 at `da298`; the
observer was set at 44.025 and again 1 s after the activity started. At 16:56:00.994
`-[SBSystemApertureSceneElement initWithScene:…]` (`697c9c`) and at .996
`-[SBActivityManager _activityStartedWithContentUpdate:]` (`25b980`) both got YES. Pre-latch NO
callers were `7070e8`, `707150` and `498438`. The scanned windows show that none of them stores the
result (§8.11 item 4).

**Observer class layout (logged, metadata only):** `_sceneHandleByActivityIdentifier`,
`_elementAssertionByActivityIdentifier`, `_elementByActivityIdentifier`,
`_prominenceAssertionByActivityIdentifier`, `_activeItemByActivityIdentifier`,
`_contentPayloadIDsByActivityIdentifier` (all `NSMutableDictionary`), `_pendingItems`
(`NSMutableArray`), `_activeWidgetActivitiesWithSceneHandles` (`NSMutableSet`), `_pendingAlerts`
(`NSMutableOrderedSet`), `_alertingAssertionsByActivityIdentifier` (`NSMapTable`),
`_preparingElementForPendingAlert` (`B`). So the observer keeps one hosted scene handle and one
element per activity.

**Apple logs (archive incomplete):** the owner's `log collect` archive has no `Info.plist`, which
means the collection was interrupted. Read with a stand-in plist, Apple message bodies do not decode
(`compose failure [shared UUID]`), but processes, categories, levels and times do. Observed, in
order:

- `mobiletimerd` → ActivityKit → `liveactivitiesd` → SpringBoard `activitykit:outputClient` (00.990).
- SpringBoard `activityuiservices:scene`, then FrontBoard scene creation, then `697c9c` and `25b980`.
- 15 `activityuiservices:viewController` lines, **two of them errors at 01.009**.
- chronod (`chrono:*` categories) is silent from 00.981 to 03.010. It is active from 03.010 (about
  when the app left the foreground; a real island hides an activity while its app is frontmost) and
  logs `UIKit:SceneConfiguration`, `chrono:timelineLiveView` and `placeholder.store` errors at
  04.9–05.1.
- From 00.99 to 05 there are no `SystemAperture:Element`/`ElementViewControlling` lines. They do
  appear at 44.030 when an element is added. Only `SystemApertureController`, `Manager` and
  `Mediation` lines appear (03.16, 07.05).

**Reading (hypotheses, ranked):**

- **B′ (leading).** The element is created and its scene requested, but the hosted content never
  becomes ready or valid. The content comes from chronod (out of process; there
  `SBUIIsSystemApertureEnabled` → `SBSIsSystemApertureAvailable` = NO, §8.11 item 5), or SpringBoard's
  own ActivityUIServices refuses it (the two errors at 01.009).
- **E (new, in SpringBoard).** `SBSIsSystemApertureAvailable()` is still cached **NO in SpringBoard**:
  the tweak never changes it (§8.4 "Not hooked"), and on an island phone it is YES. Run 2 scanned its
  callers only in SpringBoard and SBUI (one caller). Callers in other SpringBoard-loaded frameworks
  (ActivityUIServices, SystemApertureUI, ChronoKit) are unknown. A direct call there would refuse
  island content while `SBUIIsSystemApertureEnabled` says yes.
- **C′.** Tier-B `25815c` (function `258104`) ran at 43.316, 11 ms before `_enableActivities:`'s own
  `SpringBoard:Activity` lines and `da298` (43.327), and it lies next to `SBActivityManager`'s
  methods. Its 2532 path returns at once. Its island path (verified words) calls `SBEnableJindo`
  (natively true), loads a **classref** at `SB+0x123e8548` (inside SpringBoard's classref range,
  beside the observer's at `+0x123e6908`) and sends that class one message through the stub at
  `SB+0xaad3e0`. Neither the class nor the selector is known. This is timing and placement evidence
  only.

**Decision: no functional change in this round.** The only in-scope candidates do not meet the bar:

- Promoting `25815c` would fail the §8.7 promotion rule, because its 2556 branch is only partly traced.
- Hooking `SBSIsSystemApertureAvailable` would be a new hook on a cached function with process-wide
  reach, and no caller in SpringBoard is known.
- Injecting into chronod is out of scope.

The decisive data is the text of the errors at 01.009 (SpringBoard) and 04.9–05.1 (chronod). A
complete archive provides it without a new build (DEVICE_TESTING.md §11.10, "If the archive is
incomplete"). Errors are persisted, so a re-collect of the same window can still recover them.

**Superseded in part by §8.13:** the complete archive shows that the island host is ClockAngel, not
chronod, and that the 01.009 errors belong to the Lock Screen list-item scene.

### 8.13 Retest 3, complete archive: the island host is ClockAngel, not chronod

The owner re-collected the archive (`diagnostics/test3b`, gitignored, personal data). It has an
`Info.plist`, and every message decodes with `/usr/bin/log show --archive … --info --debug`. This
section corrects §8.12: its chronod attribution and its reading of the 01.009 errors were wrong.

**Confirmed (decoded log text, timer started 16:56:00.97 with the Clock app in the foreground):**

1. **SpringBoard does its part up to the scene's client settings.**
   - `SpringBoard:Activity` logs "started, creating system aperture element" (00.979).
   - `activityuiservices:scene` logs "System Aperture scene created" (00.990).
   - FrontBoard registers `com.apple.ActivityUIServices.SystemAperture:activity:<id>` in the
     existing process `osservice<com.apple.ClockAngel>` (00.995), sends Logical Activate and
     scene create (00.998).
   - SpringBoard then logs "Scene did receive new client settings" four times (01.006–01.014).
2. **The host is ClockAngel.**
   - ClockAngel logs "Scene will connect called with role: ActivitySceneSessionRoleSystemAperture",
     "got Jindo flag!" and "Jindo Aperture controller viewDidLoad" (01.005–01.006), and loads the
     timer's CA package.
   - Its `SBUISystemApertureElementSource` logs "received scene settings update"
     (`sceneLayoutMode = inactive`, `obstructedArea = {{-81, 0}, {161.33, 33.67}}`, the notch
     geometry, 01.014).
   - The Logical Activate action completes at 01.027, and the island scene goes to activity mode
     "suspended", assertion "None".
3. **The element is never registered with the aperture.**
   - The Focus element (16:55:44.030) logged "Asked to register element", "Created assertion" and
     "Elements ordered by promotion: (element)".
   - For the timer there is no registration line at all. "Elements ordered by promotion: (null)"
     is logged at 03.183 and 07.096, after the Clock app left the foreground. That
     foreground suppression (`associatedBundleIdentifiersToSuppressInSystemAperture: com.apple.mobiletimer`)
     is the native behavior and only applies while the app is frontmost.
   - The island scene in SpringBoard never logs "scene content state changed: ready".
   - ClockAngel's only `windowBecameVisible` and foreground lines follow the list-item connect
     (item 4). Those lines carry no scene identifier, so this attribution comes from their order.
4. **The same activity's Lock Screen list-item scene works in the same process.**
   ClockAngel connects it (`ActivitySceneSessionRoleListItem`), its window becomes visible and key,
   and the scene goes foreground (01.017–01.030). So ClockAngel, ActivityKit and SpringBoard's
   ActivityUIServices hosting work. Only the aperture role stalls.
5. **The errors are unrelated.**
   - SpringBoard's two 01.009 errors ("Snapshot failed so backgrounding scene without updated
     snapshot") belong to the list-item scene (`…0x8563a0a00`), not the island scene
     (`…0x282ecd900`).
   - ClockAngel's only errors are UIKit "no configuration named Default Configuration" fallbacks
     for both roles. They are benign because the list-item role works with the same fallback.
   - chronod's errors from 04.9 on are a third-party Home Screen widget (`WidgetSceneConfiguration`,
     `placeholder.store` reload failures). chronod takes no part in the timer.

**Does `SBSIsSystemApertureAvailable` = NO inside SpringBoard block presentation? Not established, and
the evidence points away from it:**

- In SpringBoard and SBUI its only caller is `SBUIIsSystemApertureEnabled`'s out-of-SpringBoard
  branch (§7, L3), which SpringBoard never takes.
- SpringBoard's ActivityUIServices does create the System Aperture scene and does accept its
  client settings. A SpringBoard-side refusal would be expected to stop at or before scene creation
  and would usually log something. It does neither.
- Callers in other SpringBoard-loaded frameworks are still unscanned (hypothesis E stays open but
  unsupported).

So the §8.12 condition for an in-SpringBoard correction is not met. No SpringBoard change is made.

**Leading hypothesis B″ (inference, not proven).** ClockAngel's aperture client never publishes a
ready element. Supporting evidence:

- In ClockAngel, `SBUIIsSystemApertureEnabled()` returns `SBSIsSystemApertureAvailable()` (L3,
  §8.11 item 5), cached NO from the unmodified MobileGestalt subtype 2532 (L2 state in SpringBoard,
  same code in every process).
- SBUI's client-side gate (`-[SBUISystemApertureElementPresentationSession
  activateWithElementProvider:]` +0x28, `tbz` skipping 0x90 bytes) then refuses.
- This matches every observation: the scene connects, settings flow in both directions, but no
  element becomes ready, so SpringBoard's `readyForPresentationHandler` never fires and the scene
  is suspended.

What is **not** known:

- whether ClockAngel's path goes through `activateWithElementProvider:` (or through SBUI function
  `63858`, or calls `SBSIsSystemApertureAvailable` directly from ActivityUIServices or ClockAngel
  code, none of which were scanned);
- what the 0x90 skipped bytes do.

**Tier B.** `25815c` (§8.12 C′) is not promoted: nothing in the decoded logs ties it to the
missing registration, and its 2556 branch is still only partly traced.

**Next step: owner decision on a cross-process proposal (not implemented).** It is in the PR
description and below. The §8.12 instruction for chronod applies to ClockAngel, the actual host.

#### Proposal (for approval): ClockAngel-only client gate

- **Scope.** A second dylib in `tweak/` (for example `zDynamicNotchClient.dylib`), injected only into
  `com.apple.ClockAngel` through its own filter plist. The SpringBoard dylib, its filter and its
  behavior stay unchanged.
  - No other process: not the Clock app, not chronod, not `liveactivitiesd`.
  - No MobileGestalt change.
  - Third-party Live Activities and other Apple renderers stay out of scope until this one is proven.
- **Guards** (same fail-safe rules as the SpringBoard dylib):
  - exact target (`DNPIsExactTarget` successor);
  - main bundle identifier equals `com.apple.ClockAngel`;
  - SBUI image found;
  - `SBUIIsSystemApertureEnabled`'s first 16 words equal `kDNTEnabledWords`. SBUI is in the dyld
    shared cache, so these are the bytes already verified in SpringBoard.
  - On any mismatch: no hook, one log line.
- **One hook, the narrowest one consistent with the evidence:** `SBUIIsSystemApertureEnabled` in
  ClockAngel returns `SBSEnableJindo()`, which is natively true. That is what the function returns in
  SpringBoard on an island phone, and what its out-of-process branch returns on one
  (`SBSIsSystemApertureAvailable` = YES).
  - `SBSIsSystemApertureAvailable` and its once-cache are not touched.
  - Each distinct caller is logged once, with the same image attribution as `DNTTrace`. The first
    run then also shows which ClockAngel path asks.
- **Reach and risk.**
  - Every caller of `SBUIIsSystemApertureEnabled` inside ClockAngel gets YES. ClockAngel is the
    Clock activity renderer, and YES is its behavior on an island phone.
  - ClockAngel does not touch Face ID, privacy indicators, the status bar or emergency calls.
  - A ClockAngel fault is confined to an `osservice` that SpringBoard relaunches on demand, not to
    SpringBoard.
- **Success and failure criteria.**
  - Success: the timer registers ("Asked to register element" for the activity) and shows compact
    and expanded in the island after leaving the Clock app.
  - Failure: no registration, and the caller log shows whether ClockAngel asked at all. If it never
    asked, hypothesis B″ is refuted, the hook is removed, and the next candidate is a direct
    `SBSIsSystemApertureAvailable` call in ClockAngel or ActivityUIServices. That candidate gets a
    separate proposal; it is not folded into this one.
- **Review.** One independent reviewer, since this is a new runtime hook. Install, respring and the
  device test need the owner's explicit approval.

### 8.14 0.1.3: the ClockAngel dylib (approved §8.13 proposal)

The coordinator approved the §8.13 proposal for 0.1.3. The SpringBoard dylib's behavior is unchanged:
the same sites, answers, latch, guards and geometry. Its code changed only by refactoring:

- `DNTRead`, `DNTStrip`, `DNTCodeMatches` and `DNTResolveStub` moved verbatim into `DNTMemory.m`. The
  one exception: the `DNTCodeMatches` buffer grew from 17 to 64 words, to hold the 46-word ClockAngel
  fingerprint. Every SpringBoard count is at most 17.
- The crash guard takes its file path as a parameter. SpringBoard passes the same `tweak.launches`.
- `DNTIsExactTarget` is split into a SpringBoard process check plus `DNTIsExactDevice`.
- `DNTReadArmingErrors` also returns the two `lstat` errnos.
- The log category is `tweak` in SpringBoard and `clockangel` in ClockAngel.

**Package.** It ships two dylibs, each with its own filter:

- `zDynamicNotch.dylib`: `Bundles = (com.apple.springboard)`.
- `zDynamicNotch-ClockAngel.dylib`: `Bundles = (com.apple.ClockAngel)`.

`-` sorts before `.`, so the new file sorts just before `zDynamicNotch.dylib`. The SpringBoard load-order
rules (§7.6, rules 3–5) therefore never count it as sorting after ours (host test).

`verify-tweak-package.sh` enforces:

- exactly these four payload files and the two exact filters;
- per dylib, the hooking imports:
  - SpringBoard: `MSHookFunction` ×1 and `MSHookMessageEx` ×2, as before;
  - ClockAngel: `MSHookFunction` ×1 only, with no Objective-C hook;
- the shared ban on mutating imports;
- per-dylib scope strings, present and absent. The ClockAngel dylib contains no
  `SBFEffectiveArtworkSubtype`, MobileGestalt, geometry, pill or privacy-indicator names.

**ClockAngel `%ctor`** (`src/clockangel/DNCTweak.m`). Every refusal logs one reason and leaves
ClockAngel stock.

1. **Identity.**
   - The main bundle identifier is `com.apple.ClockAngel`, and `CFBundleExecutable` is `ClockAngel`.
   - The realpath of `_NSGetExecutablePath` equals the realpath of the bundle's `executablePath`.
   - That path is `/Applications/ClockAngel.app/ClockAngel`, or `…/ClockAngel.app/ClockAngel` under
     `/System/Library/`. It is never under `/var` and never contains a relative component.
   - The exact location is **not yet confirmed**: no device listing has it. It is logged at start
     (`start: process com.apple.ClockAngel, executable …`), and the first test records it here.
2. `DNTIsExactDevice`: iPhone14,7, iOS 16.4.1, build 20E252, `/var/jb`.
3. **Arming.** The same arm file and kill switch as SpringBoard. When the component is inert, both
   errnos are logged: ENOENT is the normal absence; EPERM would mean ClockAngel's sandbox hides the
   files, and then it stays inert.
4. **Guard check**, read-only, on its own file: `clockangel.launches`.
5. **Load rules.** No `DynamicPen*` image is loaded, and our image is the installed file.
6. **Resolution.** `dladdr` must name exactly
   `/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices` for
   `SBUIIsSystemApertureEnabled`, and `…/SpringBoardServices.framework/SpringBoardServices` for
   `SBSIsSystemApertureAvailable` and `SBSEnableJindo`. Then:
   - `SBUIIsSystemApertureEnabled`'s **whole function** (46 run-2 words) must match;
   - `SBSIsSystemApertureAvailable` (17 words) and `SBSEnableJindo` (5 words) must match;
   - the B at +0x80 must reach `SBSEnableJindo`, and the B at +0xa0 must reach
     `SBSIsSystemApertureAvailable`, both through their stubs.

   The host test ties the 46 words to the SpringBoard tables (`kDNTEnabledWords`, the `6f18c` window)
   and to the run-2 stub addresses. It also checks the control flow: +0x4c `cbz w21` → +0x84 (not
   SpringBoard) → epilogue → +0xa0 tail call.
7. **Guard record.** The attempt is recorded before the first native call.
8. **`SBSEnableJindo()` must be YES** (natively true), or the component refuses. `SBSEnableJindo` is
   called, never hooked.
9. **Add-image callback.** A `DynamicPen*` image loaded later makes every later call answer natively.
10. **The hook.** `MSHookFunction(SBUIIsSystemApertureEnabled, replacement, NULL)`. The entry must
    have changed, then `ready` is set.

**Replacement.**

- It never calls the original. Outside SpringBoard the verified function returns exactly
  `SBSIsSystemApertureAvailable()`, so the replacement calls that for the **original result**.
- It answers `original || SBSEnableJindo()` (`DNCEnabledAnswer`). Before `ready`, or once a
  `DynamicPen*` image has loaded, it answers `original`.
- `SBSIsSystemApertureAvailable` and its once-cache stay native.
- Each distinct caller and answer is logged once (32 slots), with the original and the answer:
  `enabled: SBUIIsSystemApertureEnabled original NO, answer YES, for call at <image>+0x…`.
  - `x30` is the caller for a BL through a stub. For a caller's own tail call, it is that caller's
    caller.
  - The image name is `ClockAngel`, an Apple image, or "a non-system image".

**Crash guard: independent, and tolerant of on-demand relaunches.**

- ClockAngel is an `osservice`: it is launched on demand (it was already running before the
  16:55:40 respring and was reused by the new SpringBoard, §8.13), suspended, and jetsammed.
  SpringBoard's rule ("three launches within ten minutes") would trip on normal relaunches.
- So the ClockAngel guard counts only **unconfirmed** launches (but see §8.16: an idle ClockAngel is
  suspended before the confirmation fires):
  - each armed launch records its time, through the same parse, decide and serialize rules as
    SpringBoard's;
  - 30 s after `ready` (`DNCStableSeconds`, on a utility queue), the file is removed
    (`guard: launch confirmed stable; record cleared`);
  - a launch that dies earlier, a crash on presentation, stays counted;
  - three consecutive unconfirmed launches within ten minutes write `tripped`, and ClockAngel stays
    stock until the file is deleted.
- Limits:
  - A crash that comes later than 30 s after launch (for example on expanding) is not counted. Each
    one only restarts ClockAngel, not SpringBoard. The kill switch stops it at the next ClockAngel
    launch.
  - A ClockAngel that is suspended and jetsammed within its first 30 s also counts. Three in a row
    within ten minutes is not expected.
- SpringBoard's `tweak.launches` is not read or written by ClockAngel, and the reverse holds too.

**Restarts.** A respring does **not** restart ClockAngel (§8.13: the same pid 8833 before and after
the respring). The install, kill-switch, rollback and recovery steps in DEVICE_TESTING.md §11.11
therefore end ClockAngel explicitly (`killall ClockAngel` with no timer running) and check that the
pid changed, or that a fresh `clockangel` log line appeared.

**Known risks:**

- ClockAngel may be sandboxed. Then the arming files read as EPERM and the component stays inert,
  or the guard file cannot be written and it refuses. Either way it is logged and stock.
- If `DynamicPenUIKit.dylib` loads into ClockAngel, the component refuses. That is the same rule as
  in SpringBoard; any Choicy change for ClockAngel is the owner's decision.
- If ClockAngel never calls `SBUIIsSystemApertureEnabled`, no `enabled:` line appears and hypothesis
  B″ is refuted (§8.13 failure criterion).

### 8.15 Device test 4 (0.1.3) and 0.1.4: shared state under the jailbreak root

**Device test 4 (owner, Console, 2026-12-13):**

- Both dylibs and filters were installed. After an explicit ClockAngel restart:
  - `17:59:07.322 start: process com.apple.ClockAngel, executable /Applications/ClockAngel.app/ClockAngel`
  - `17:59:07.324 start: inert, not armed (no arm file) (kill switch errno 2, arm file errno 1)`
- **Confirmed:**
  - injection into ClockAngel works;
  - the identity checks pass. The executable path is `/Applications/ClockAngel.app/ClockAngel`,
    which closes the §8.14 open item.
- **Confirmed:** ClockAngel's sandbox denies `lstat` on the existing arm file
  `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` (EPERM). The absent kill switch
  in the same folder gave ENOENT, so a denial does not hide absence there. The kill-switch rule
  (anything but ENOENT counts as present) therefore stays fail-closed for that path.

**Mechanism (Dopamine source, read 2026-12-13; verified on the 2.x branch and at the 2.0 ref):**

- `systemwide_process_checkin` (`BaseBin/launchdhook/src/jbserver/jbdomain_systemwide.c`) issues
  sandbox extensions to every process that checks in. Nothing in the issuance code checks the
  process's identity, sandbox profile or entitlements.
- systemhook (`BaseBin/systemhook/src/main.c`, `consume_tokenized_sandbox_extensions`) consumes them
  in every injected process, and again after each `sandbox_apply`.
- 2.x:
  - `com.apple.app-sandbox.read` and `com.apple.sandbox.executable` on `JBROOT_PATH("")`;
  - `com.apple.app-sandbox.read-write` on `JBROOT_PATH("/var/mobile")`
    (comment: "Make /var/jb/var/mobile writable").
- 2.0: only the read and executable extensions on the jailbreak root.
- So every injected process, sandboxed ClockAngel included, can read `/var/jb`. On 2.x it can also
  write `/var/jb/var/mobile`. This is the jailbreak's own supported mechanism. Tweak loading itself
  depends on it, and ClockAngel loaded our dylib from `/var/jb/usr/lib/TweakInject`.

**0.1.4 (smallest correction):** move the shared state into that storage. Nothing is added to
ClockAngel's sandbox, no guard is removed, and nothing is forced on.

- **Arm file (both components):**
  `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed`. It only has to be
  read. The pre-0.1.4 arm file no longer arms. The package check requires its exact path string to
  be absent from both dylibs.
- **Kill switch (both components):**
  `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled`. The pre-0.1.4 path is
  still honored with the same fail-closed rule (`DNTArmingDecideShared`, host-tested). A kill switch
  at either path disables both components, each at its next process launch.
- **ClockAngel guard:** `/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches`, inside the
  read-write extension. `DNTCrashGuardRecordAttempt` now creates the guard file's own directory (one
  level, from the path) instead of a fixed constant. SpringBoard's path, and so its directory, are
  unchanged.
- **Logging:** when inert, ClockAngel logs all three `lstat` errnos.

Unchanged:

- the capability hook, identity, fingerprints, load rules and guard semantics;
- every SpringBoard hook, the latch and the geometry. SpringBoard reads the arm file and kill switch
  at the new paths (plus the legacy kill switch); its guard file is unchanged.

**Residual risks:**

- On a Dopamine release without the read-write extension (2.0), the ClockAngel guard cannot be
  written. ClockAngel then refuses (logged) and stays stock. Fail-safe.
- `/var/jb/var/mobile/Library/Preferences` must exist. It is the standard rootless preferences folder.
- On Dopamine 2.x, `/var/jb/var/mobile` is writable by every injected process, including sandboxed
  App Store apps. Such a process could create the arm file (it takes effect at the next respring),
  delete the new kill switch, or reset `clockangel.launches`. The impact is low on a personal device,
  and the pre-0.1.4 kill switch path is still protected by the normal sandbox.

### 8.16 Device test 5 (0.1.4): both components never active together

**Archive.** `diagnostics/test5/test5.logarchive` (gitignored, personal data) is complete: it has
`Info.plist`, and every message decodes. It covers 18:22:00–18:28:40.

**Crashes: none.**
- No crash report was written (no ReportCrash or OSAnalytics crash type).
- The only reports are five jetsam events (`per-process-limit`) of the Notes Spotlight extension, at
  18:22:09, :10, :19, :21 and 18:27:32. They are memory-limit kills of an unrelated process. They also
  happen before the 18:22:17 SpringBoard launch, so they do not follow from it.
- ClockAngel 11730 ended at 18:26:30 by `SIGTERM | sent by killall`: the owner's restart.
- SpringBoard launches with the tweak: 18:22:17 (pid 11747), 18:23:45 (11766) and 18:27:33 (11790).
  The first two decided the latch "yes" normally. Each is preceded by the usual Spotlight exit at
  respring.
- The third launch logged `guard: tripped now (third attempted launch within 10 minutes); stock
  launch`. This is the intended behavior for three deliberate resprings in 5 min 16 s (DEVICE_TESTING
  §11.5).

**Why the island test did not happen.** The two components were never active at the same time.
- 18:22:40 and 18:24:39: SpringBoard was armed. It created the element (`697c9c`, `25b980` YES), and
  ClockAngel connected the System Aperture role ("got Jindo flag!", the notch `obstructedArea`). But
  the ClockAngel process was 11730, which predates the archive and logged no `clockangel` line. Its
  scene connections caused no `enabled:` line, so its hook was not active (most likely it was
  launched before 0.1.4 was installed or armed). As in retest 3, no element registered.
- 18:27:38: ClockAngel 11799 was armed and hooked, but SpringBoard 11790 was stock (tripped).
  SpringBoard requested no System Aperture scene, only the Lock Screen list-item role (18:27:38.616
  and 18:27:45.744).

**ClockAngel capability call (confirmed, log):**
`18:27:38.627 enabled: SBUIIsSystemApertureEnabled original NO, answer YES, for call at
SpringBoardUIServices+0x6386c (main thread)`.
- It ran 72 ms after `ready`, in the same millisecond as the list-item scene's
  `sceneWillEnterForeground`. So it is on the Lock Screen list-item path, not the aperture path. No
  other caller was logged until the archive ends, and in particular not
  `activateWithElementProvider:` (`66b68`).
- `6386c` is the bl in SBUI function `63858`, a run-2 scanned caller (§8.11). Its words, decoded
  (offline, run 2):
  - `stp`/`stp`/`add x29` frame;
  - `mov x19, x0`, then `bl SBUIIsSystemApertureEnabled`;
  - `cbz w0, +0x14`, which skips when NO;
  - `mov x0, x19`, then `bl SBUI+0xc9f00`;
  - `bl` to a shared-cache stub.
- `SBUI+0xc9f00` lies in SBUI's `objc_msgSend$…` selector-stub range, alongside `0xbf080`
  `bundleIdentifier`, `0xc2b40` `isEqualToString:` and `0xc3500` `mainBundle`.
- **Inference:** `63858(obj)` sends one message to its argument only when the aperture is enabled,
  then retains or claims the result. The selector is not known offline.
- The list-item scene behaved normally with the YES: foreground and active, its window visible at
  18:27:56. Its only error is the known benign UIKit "Default Configuration" fallback.
- The answer path itself is confirmed on device: the original is NO from
  `SBSIsSystemApertureAvailable`, and the answer is YES from `SBSEnableJindo`.

**Defect found: the ClockAngel guard confirmation comes too late (P2, not corrected in this round).**
- runningboard suspended ClockAngel 11799 at 18:27:59.688, 21.1 s after `ready`. It briefly resumed
  at 18:28:00.239, then was suspended again at 18:28:00.354. So the 30 s confirmation
  (`DNCStableSeconds`) had not fired when the archive ends, and `clockangel.launches` still holds this
  launch.
- An idle ClockAngel that is suspended, then ended (by jetsam or `killall`), stays counted. So normal
  relaunches **can** add up. Three such launches within ten minutes trip the ClockAngel guard. That
  is fail-safe (ClockAngel stays stock), but it contradicts the §8.14 claim.
- Correction candidates, for a later reviewed build:
  - a confirmation delay well below the observed ~21 s;
  - confirming after the first hooked call plus a short delay.
- Until then, the retest procedure (DEVICE_TESTING §11.13) works around it: it deletes the file and
  restarts ClockAngel only once.

### 8.17 Device test 6 (0.1.4): the native timer appears in the notch

**Result (confirmed, device and log).** With both components armed together, the native Clock timer
Live Activity registered with System Aperture and was shown in the notch.
- It switched between compact and expanded (`custom`) 16 times, by user gesture, using native
  animations.
- **0.1.4 is the functional baseline.** Its activation architecture is fixed: one SpringBoard
  call-site hook, the geometry layer, and one ClockAngel capability hook. No further capability hook is
  planned.

**Archive.** `diagnostics/test6/test6.logarchive` (gitignored) is complete: it has `Info.plist`, every
message decodes, and it covers 18:39:00–18:42:26.
- It ends with the timer still running (end date 18:45:40).
- So Lock Screen, cancel, privacy indicators, kill switch and rollback are **not** in this archive.

**Sequence:**

| Time | Process | Event |
| --- | --- | --- |
| 18:39:12 | SpringBoard 11790 | The previous launch, stock (tripped), ended by the respring. |
| 18:39:14.288 | SpringBoard 11880 | `guard: attempt recorded (1 …)`, then hooks ready. |
| 18:39:15.023 | SpringBoard 11880 | `latch: decided yes at SB+0x749360`; geometry 125 × 36.667 → notch, top inset 11.333 → 0. |
| 18:39:20.287 | SpringBoard | A native element (the Focus indicator notice) registered and was removed at 18:39:26 (view 166 × 35). |
| 18:40:19 | ClockAngel 11799 | Ended by `killall`: the single planned restart. |
| 18:40:41.172 | ClockAngel 11904 | Launched on demand for the timer: identity, `load: ok`, `resolve: ok`, `guard: attempt recorded (1 …)`, ready at .176. |
| 18:40:41.221 | SpringBoard | `Activity started, creating system aperture element`; the System Aperture scene is created for `osservice<com.apple.ClockAngel>:11904`. |
| 18:40:41.227 / .228 | SpringBoard | `SBUIIsSystemApertureEnabled island (YES)` at `SB+0x697c9c`, `SB+0x25b980`. |
| 18:40:41.235–.237 | ClockAngel | `Scene will connect … SystemAperture`, `got Jindo flag!`. |
| 18:40:41.244 | ClockAngel | `enabled: … original NO, answer YES, for call at SpringBoardUIServices+0x6386c`: the only caller logged. |
| 18:40:41.252 | SpringBoard | **`Asked to register element: … elementIdentifier: systemApertureElementIdentifierTimer; clientIdentifier: com.apple.ClockAngel`**, view controller added, `System aperture element is created and activate successfully`. |
| 18:40:41.261 | SpringBoard | Preferred layout mode `compact` (client); `Elements ordered by promotion`. |
| 18:40:45.662 | ClockAngel | `transitioned to compact view` (after the Clock app left the foreground; while it is frontmost, SpringBoard suppresses the element for `com.apple.mobiletimer`, as stock). |
| 18:40:48.291 → 18:41:59.654 | SpringBoard / ClockAngel | 16 `custom` (reason `user`) and `compact` (reason `client`) assertions, each matched by ClockAngel `transitioned to custom/compact view`. |
| 18:41:12.668 | ClockAngel | `guard: launch confirmed stable; record cleared`, 31.5 s after ready. |

**Why test 6 worked where retest 3 did not.** The decisive difference is the ClockAngel answer at
`6386c`.
- In retest 3, an unhooked ClockAngel connected the System Aperture scene, but SpringBoard never got
  a registration.
- Here, the hooked ClockAngel answered YES at `6386c` 8 ms before the registration.
- **Inference (not traced):** `63858` is on the element-source path that publishes the element to
  SpringBoard. In test 5, the same call came from the list-item path only because SpringBoard was stock
  and asked for no aperture scene.

**Crashes and errors.**
- There are no crash reports and no SpringBoard or ClockAngel exits other than the deliberate respring
  (SIGTERM, 18:39:12) and `killall` (18:40:19).
- New error lines around the timer start: SpringBoard `activityuiservices` `Snapshot failed` (×2) and
  CoreGraphics `invalid context` at 18:40:41.2, and `CGAffineTransformInvert: singular matrix` at
  18:40:55. **Not yet classified**: compare against a stock island log before calling them
  ours.

**Auto Layout conflicts (for geometry refinement, M2).** All 172 conflicts are classified:
- **ClockAngel (4), ours to refine.** They come from the expanded timer layout inside
  `SBUISystemApertureSecureWindow` (367.333 × 440.8). The layout is two `SBUISystemApertureButton`s:
  16 pt leading, 10 pt gap, equal width, `width == height`, 17 pt top and bottom, and the second
  button's trailing edge `<=` the leading edge of the `SBUISystemApertureObstructedAreaLayoutGuide`,
  whose width is **161.333** (our notch geometry).
  - 18:40:48.327 / .333 (first expansion): the content height is 82.133, so the buttons are 48.133
    pt, and the row needs 16 + 48.133 + 10 + 48.133 = 122.27 pt. Only (367.333 − 161.333) / 2 =
    **103.0 pt** is left of the obstructed area. UIKit breaks `width == height`, then the
    trailing-`<=` constraint.
  - 18:40:53.121 / .122 (collapse): the content height is 33.8, under the 17 + 17 margins. UIKit
    breaks a `bottom == … − 17` constraint. This is an animation transient.
  - No later expansion logged a conflict.
  - **Inference:** on an island device, a 125 pt guide leaves about 121–123 pt, which fits the
    row. So the expanded layout loses about 18 pt per side to the wider notch.
- **SpringBoard (168), not ours.** They are all from Control Center module views, at 18:39:1x–4x,
  before any activity:
  - 160 width conflicts (`width == 55` against `_UITemporaryLayoutWidth == 0`) in a Control Center
    module that is not part of DynamicNotch;
  - 8 in Apple's hearing Control Center module (`HACC…`).
  - The same 55-pt conflict appears 32 times in the **stock** launch 11790 before the respring, so it
    predates our hooks.
- **Refinement direction (M2, not approved).**
  - Candidates: an expanded-mode obstructed-area width that keeps the buttons clear of the notch, or a
    per-mode `sensorRegionSize`.
  - Constraint: any change must keep privacy indicators and the notch cut-out covered.
  - This needs its own evidence (screenshots of the expanded timer next to the notch) and a review.

**ClockAngel guard.** It confirmed here because the active element kept ClockAngel running for more than
30 s. The §8.16 defect stands for idle launches. That correction is part of the M1b close-out
(ROADMAP).

### 8.18 0.1.5: ClockAngel crash-guard correction (implemented)

**Problem (§8.16).** The 30 s confirmation ran on a utility queue.
- ClockAngel is suspended before 30 s in normal use (test 5: first at +13.5 s; test 6: first at
  +1.17 s, below). If it is then ended while suspended, by jetsam or `killall`, before it resumes after
  the deadline, its record is never cleared.
- So normal relaunches added up toward a trip.

**What the guard can actually protect** (evidence from tests 5 and 6, all confirmed in the logs):
- The hooked work finishes within 0.12 s of `ready`: the first `enabled:` call at +0.07 s, then scene
  connection and `Asked to register element` (test 6, +0.08 s).
- Normal suspension comes early (runningboardd and FrontBoard `Setting process task state`, confirmed):
  - **test 6:** first at **+1.17 s** (18:40:42.342, jetsam priority 0) while the Clock app was
    frontmost. It resumed at +4.30 s, when the island had to render the compact view; it was suspended
    again at +4.42 s and resumed 53 ms later.
  - **test 5:** first at +13.5 s (18:27:52.088). The 21.1 s in §8.16 was a later suspension.
  - (An earlier draft of this section cited 4.4 s as the earliest. That was wrong; the reviewer
    caught it.)
- A suspended process is not crashing. The guard's failure mode was only "suspended, then ended
  before the deadline".
- Later crashes cannot be tied to one launch by any timer: for example on an expansion, which in
  test 6 came 7 s after `ready` and then repeatedly up to 78 s. With 30 s, such a crash counted only
  by chance, while it cost false trips on idle relaunches.

**Options evaluated:**

| Option | Startup crash loop | Later repeated crash | Normal relaunches | Verdict |
| --- | --- | --- | --- | --- |
| Keep 30 s | yes | only within 30 s | false trips (test 5) | rejected |
| Shorten to 3 s only | yes | **no** | no false trips | rejected: loses later-crash protection |
| Detect suspension | | | | not possible without hooks or unverified notifications |
| Signal handlers | | | | rejected: interferes with crash reporting |
| **3 s on the main queue + launch-rate tier** | yes (3 in 10 min) | yes (3 launches in 2 min) | no false trips unless restarted 3× in 2 min | **chosen** |

**Implementation (0.1.5):**
- **Tier 1** keeps `clockangel.launches` and its rule (third unconfirmed launch within 10 minutes).
  - The confirmation now runs on the **main queue**, `DNCStableSeconds` = 3 after `ready`.
  - 3 s is 25 times the hooked-work time. It is **not** below every suspension: when ClockAngel is
    suspended earlier (test 6, +1.17 s), the timer fires at the first resume after 3 s, because the
    deadline keeps running while suspended. That is acceptable, because a suspended process cannot
    crash. In test 6 that resume came at +4.30 s, as soon as the island needed the compact view, and
    any presentation (island, Lock Screen) needs a resume.
  - Shortening further (for example 0.5–1 s) was rejected. The margin to the +1.17 s suspension would
    rest on one sample, and the startup coverage would shrink.
  - On the main queue, a hung main thread never confirms.
- **Tier 2** is the new `/var/jb/var/mobile/Library/DynamicNotch/clockangel.rate`. It uses the same
  file format and two-time rule, with `DNCRateWindowSeconds` = 120, and records every armed launch.
  - Nothing clears it; old times age out of the window.
  - **Hypothesis (not observed):** a crash after confirmation makes SpringBoard relaunch ClockAngel on
    demand for the still-active activity, so a repeating crash reaches three launches within 2
    minutes. If RunningBoard spaces crash relaunches further apart than 2 minutes, tier 2 does not
    trip (residual risk below).
  - Normal use relaunches ClockAngel only after it was ended, minutes apart (tests 5 and 6: one
    launch per test).
- Both tiers are checked read-only at step 4 and recorded at step 7, before the first native call.
- A tier-2 refusal adds one line naming `clockangel.rate`. A trip keeps ClockAngel stock until the
  file is deleted, as before.
- **Shared code:**
  - `DNTGuardDecideWithin`, `DNTGuardIsRecentWithin`, `DNTCrashGuardCheckWithin` and
    `DNTCrashGuardRecordAttemptWithin` take the window.
  - The old names are wrappers with `DNTGuardWindowSeconds`, so SpringBoard calls the same rule with
    the same 10 minutes.
  - The host test checks that `DNTGuardDecide` and `DNTGuardDecideWithin(600)` agree on every
    case.
  - SpringBoard's rendered log text is unchanged: the window is printed as "10 minutes".
- **Unchanged:** SpringBoard behavior, both hooks, the geometry, the arming, the package scope, and
  the verifier's hook counts. The verifier now also requires the `clockangel.rate` path in the
  ClockAngel dylib only, so the 0.1.4 package fails it.

**Residual risks (hypotheses):**
- **Killed before the first resume after 3 s** (jetsam at priority 0, or `killall`): that launch's
  tier-1 record stays. Three such launches within 10 minutes trip tier 1 falsely, which is fail-safe
  (stock timer). This is the §8.16 defect narrowed from "suspended within 30 s" to "never resumed
  after 3 s".
- Crash relaunches spaced more than 2 minutes apart, or repeating less than three times in 2
  minutes, are not caught by tier 2.
- A tier-2 trip happens after tier 1 has recorded that launch. After recovery, delete both files
  (DEVICE_TESTING §11.15).
- A crash between 3 s and the next suspension that repeats less often than three times in 2 minutes
  is not caught. It would also not disturb SpringBoard: ClockAngel is a separate process, and the
  kill switch remains.
- Repeated jetsam kills of a suspended ClockAngel under heavy memory pressure, relaunched three
  times within 2 minutes, would trip tier 2. That is fail-safe: the timer returns to stock.
- Owner testing: at most two ClockAngel restarts within 2 minutes (DEVICE_TESTING §11.15).

**Baseline preserved:**
- tag `m1b-0.1.4-baseline` at `a7d3f58`;
- the release `.deb` (SHA-256 `634b3173…6652e25`), copied read-only to the gitignored
  `diagnostics/release/baseline-0.1.4/` with `SHA256SUMS`.

### 8.19 Now Playing: investigation (no code change)

**Observation (owner, 0.1.4 and 0.1.5).** The native timer works. Playback in a third-party music app shows no Now
Playing element in the island. No archive so far covers media playback: tests 3b, 5 and 6 all log
SpringBoard's MediaControls as `Not Playing`. So the cause has not been observed on
device yet.

**1. The element and its parts.**

| Item | Evidence | Level |
| --- | --- | --- |
| SBUI exports `SBUISystemApertureElementIdentifierNowPlaying` (and `…ScreenMirroring`, `…Call`, `…TurnByTurn`, `…VoiceMemos`, `…AirDrop`, `…Hotspot`, `…LiveListen`, `…Stewie`, `…Timer`, `…LiveActivity`, `…Lock`, `…Focus`) | SDK TBD (iOS 16.4 contents) | confirmed |
| The island's Now Playing views are in **MediaControls**: `MRUActivityNowPlayingViewController`, `MRUActivityNowPlayingView`, `…HeaderView`, `MRUActivityArtworkView`, `MRUActivityAccessoryView`, and the mirroring pair `MRUActivityMirroringView(Controller)`. `MRUActivityMirroringViewController` has the SBUI element property `associatedScenePersistenceIdentifier` | MediaControls TBD | confirmed |
| MediaControls exports no `SystemAperture` symbol, and **SpringBoard exports no Now Playing or media element or provider class**. Its aperture element classes are the scene element, the provided-content element, the pill, charging and the recording indicator | SpringBoard and MediaControls TBDs | confirmed |
| `com.apple.MediaRemoteUI` (MediaRemoteUI, SDK 16.4) is an installed system app | SpringBoard app library, test 6 log | confirmed (device) |
| MediaRemoteUI never ran in tests 3b, 5 and 6 (no lines from the process) | archives | confirmed |

**2. Owner process and capability check (inference, not proven).** SpringBoard has no class that wraps
the MediaControls views as an element. So the Now Playing element is most likely published from
outside SpringBoard, through SBUI's client side (`SBUISystemApertureElementSource`,
`SBUISystemApertureElementPresentationSession`). The likely host is `MediaRemoteUI`; on-device evidence
for that is pending (§11.16). Every client-side path known so far asks `SBUIIsSystemApertureEnabled`:
- `activateWithElementProvider:` (`66b68`);
- SBUI `63858` (`6386c`), which ClockAngel uses.

Outside SpringBoard that function returns the cached `SBSIsSystemApertureAvailable()`, and that is NO
on subtype 2532. This is confirmed in ClockAngel (`original NO`, §8.16, §8.17), and the code is the
same shared-cache code in every process. That is exactly the timer's original failure (§8.13 B″). If
this holds, **all** media apps are affected, not only that app. The island's Now Playing element is
system-wide and fed by MediaRemote now-playing info, which that app publishes (the Lock Screen and
Control Center players show it). This last point is a hypothesis until §11.16 compares Music with
that app.

**3. Existing disassembly reused (no new research).**
- None of the 35 scanned subtype sites, 12 `SBUIIsSystemApertureEnabled` sites or 32 `SBEnableJindo`
  sites is attributed to media code. MediaControls, MediaRemote and MediaRemoteUI were never scanned.
- The excluded `26793c` and `3c0b14` and the 12 tier-B sites stay unattributed. Test 6 hit 8 tier-B
  sites at startup, with no visible effect (`65dac`, `14dff0`, `1afcc8`, `25815c`, `3b4e80`, `457c0c`,
  `4ab1d8`, `6c10d4`). None is tied to media.
- Test 6 trace: SpringBoard callers `498438`, `7070e8` and `707150` got `SBUIIsSystemApertureEnabled`
  NO with the latch undecided, before the aperture controller existed (the stock answer by design,
  §8.4). From the run-2 windows:
  - `7070e8` turns the answer into a negated flag (`eor w24, w0, #1`);
  - `707150` picks a floating-point constant (`fcsel`), so it is layout code;
  - `498438` branches on the answer and its purpose is unknown.
  Whether any of them caches that early NO is **unknown**. None is shown to be media code.
- The 0.1.5 SpringBoard dylib still has the 0.1.2 read-only trace (`DNTTrace`). It logs each new
  unlisted S caller and each `SBUIIsSystemApertureEnabled` caller once, with image and offset. So a
  playback test on the installed 0.1.5 shows whether SpringBoard, CoverSheet or MediaControls asks a
  gate when playback starts. Test 6 used 27 of the 32 trace entries, so 5 remain for new callers.

**4. Other integrations that would share the check (prediction from item 2, untested).**
- Elements published from SpringBoard pass. Confirmed: the Focus notice (`SBNoticePresentableElement`,
  test 6). Expected: lock/Face ID, charging and ringer.
- Elements published from another process would fail as the timer did, unless that host is hooked:
  - third-party Live Activities: each one's renderer, as ClockAngel is for Clock (§8.13);
  - screen mirroring (MediaControls, the same presumed host as Now Playing);
  - calls (ConversationKit exports `CNKSystemApertureElementLayoutUpdater` and references SBUI's
    element API);
  - Voice Memos, Maps turn-by-turn, AirDrop and Hotspot (host unknown).
- PassKit exports its own `PKSystemApertureIsAvailable`, a separate gate that has not been examined.

**5. Proposal for 0.1.6: none yet** (superseded by §8.20: test 7 found case (a)). The evidence does not identify the process or the call. Under the
rules ("Do not assume another process needs injection"), no hook is proposed until §11.16 shows one of
the following cases, which runs on the installed 0.1.5 with no new build:

| Case | Next step |
| --- | --- |
| **(a)** MediaRemoteUI (or another process) starts on playback, connects an aperture scene or element source, and SpringBoard logs no `Asked to register element` for Now Playing | Same failure as the timer. Candidate: the ClockAngel pattern scoped to that one process, with an identical hook, guards and kill switch. It needs a separate written proposal and one reviewer. A shared host with screen mirroring is an advantage |
| **(b)** No other process takes part, and the SpringBoard trace shows a new caller at playback | An in-SpringBoard allowlist candidate. It needs its own disassembly evidence before promotion (§8.8) |
| **(c)** Music works and the third-party app does not | App-specific; no tweak change |
| **(d)** Registration happens but nothing shows | A presentation or geometry problem. M2 scope |

### 8.20 Test 7 (0.1.5): Now Playing is a Live Activity hosted by MediaRemoteUI

**Archive.** `diagnostics/test7/test7.logarchive` (gitignored; it contains personal data such as track
titles and nearby device names). It covers 20:25–20:55 and has an `Info.plist`. Two SpringBoard
launches are in it:
- **session 1**, before the respring: the third-party app at 20:26, a Focus change at 20:27;
- **session 2**, after the respring at 20:51:19:
  - Music at 20:52:33;
  - the third-party music app at 20:52:54, then a lock at 20:52:56;
  - the charger plugged in at 20:53:03, while locked;
  - the timer at 20:53:30;
  - Do Not Disturb at 20:53:43.

**Health.**
- No crash and no guard trip. The only process exits are the music apps being closed.
- ClockAngel confirmed at 20:25:40.
- Session 2 used 28 of the 32 trace entries and never logged `entries used`.
- No Auto Layout conflict in MediaRemoteUI.
- The owner did not test the camera and microphone indicators; stage 3 is still open. The status bar
  passed.

**Confirmed (decoded log text).**

1. **Now Playing is an ActivityKit activity whose renderer is `osservice<com.apple.MediaRemoteUI>`.**
   This holds for both apps: three activities, all with IDs ending in `.546`. For each one, in this
   order:
   - SpringBoard logs `Activity started`, then `started, creating system aperture element`.
   - FrontBoard registers `com.apple.ActivityUIServices:activity:<id>` (the Lock Screen list item) and
     `com.apple.ActivityUIServices.SystemAperture:activity:<id>` in MediaRemoteUI.
   - MediaRemoteUI logs `Configuring scene for identifier: <id>, context: MRUIContextNowPlaying` twice,
     once for each scene.
   - MediaRemoteUI's key window moves to the `…SystemAperture:activity…` scene, so the client connected
     the island scene.
2. **The element never registers.** There is no `Asked to register element` for any `.546` activity,
   and no `System aperture element is created and activate successfully`. The activity ends on pause:
   SpringBoard logs `ended`, then `Invalidating system aperture element`.
   - In the same session the timer registers in 41 ms (20:53:30.589 → .630, `clientIdentifier:
     com.apple.ClockAngel`).
   - This is exactly the timer's unhooked state in retest 3 (§8.13).
3. **SpringBoard's side passes.** With no new caller of its own, the Music activity was the first in
   session 2 to reach `25b980` and `697c9c`, and both got island (YES) (20:52:33.78). Playback logged
   no other new SpringBoard, CoverSheet or MediaControls caller.
   - So case (b) of §8.19 is ruled out.
   - Case (c) is ruled out too: Music and the third-party app behave the same.
   - This is **case (a)**.
4. **Lock Screen list item.** The list-item scenes reached `presentationMode: live` and foreground
   content state 2 (Music 20:52:39; the third-party app 20:52:55.9, at the lock), followed by
   `Snapshot success`.
   - SpringBoard's own MediaControls data source logged no new metadata during playback.
   - The owner reported the Lock Screen and Control Center player as failing. The logs show the
     Lock Screen scene live, so this is **unresolved**: either the report refers to the island on those
     screens, or the platter rendered and was not seen. It needs one owner clarification, with a
     screenshot, before it counts as a regression.

**The other items.**

| Item | Evidence | Reading |
| --- | --- | --- |
| Timer compact and expanded | registered, `compact` then `custom` | pass; no regression |
| Timer with music | Now Playing never registers (item 2) | follows from the Now Playing cause; minimal view still untested |
| Do Not Disturb | FocusUI's banner manager only **revoked** presentables (20:27:13, 20:27:15, 20:53:43); it never posted one, so no element was requested. In test 6 the same manager posted one at respring, which SpringBoard intercepted and registered (`SBNoticePresentableElement`) | inconclusive. Hypothesis: a change made in Control Center posts no notice. The path itself works (test 6) |
| Charging | plugged in while locked; CoverSheet logs `Presenting charging UI` (Lift Wake) | inconclusive; retest unlocked |
| Face ID | `SBUIProudLockIconViewState` transitions in SpringBoard: the stock notch lock glyph | **expected by design.** The Face ID UI sites SBUI `1f0dc` and `63010` are deliberately excluded (§7.7, rule 4). An island lock animation is an M2 decision, not an M1b defect |

**Shared cause (item 1 with §8.13 and §8.17).** The timer and Now Playing fail in the same place:
a Live Activity renderer outside SpringBoard connects the island scene but never publishes the
element.
- In ClockAngel, the call that decides this was observed directly: `SBUIIsSystemApertureEnabled`,
  original NO, at SBUI `6386c`, inside the ActivityUIServices scene path. Answering YES made the
  timer register within 8 ms.
- MediaRemoteUI uses the same ActivityUIServices `ActivityScene` and the same shared-cache SBUI. The
  out-of-SpringBoard branch of that function returns the cached `SBSIsSystemApertureAvailable()`,
  NO on subtype 2532, in every process.
- **Inference (strong, not yet observed in MediaRemoteUI):** MediaRemoteUI stops at the same gate.
- It is one mechanism, a per-process capability answer in Live Activity renderers, not a
  per-feature check. Any other renderer would hit it too, for example the third-party Live Activity
  hosts, which are still unidentified.

**What a common fix cannot be:**
- The answer is cached per process from MobileGestalt, so SpringBoard cannot change it for other
  processes.
- A global MobileGestalt answer is forbidden (rule 3).
- Injecting into every UIKit process is out of scope.
- SpringBoard cannot register an element on the client's behalf, because the content comes from the
  client.

So the mechanism-level fix is the existing ClockAngel component, applied to an explicit allowlist of
confirmed Live Activity renderers.

#### Proposal for 0.1.6 (for approval; not implemented)

**One activity-host component instead of per-feature hooks.**

| Area | Proposal |
| --- | --- |
| **Scope** | The existing `zDynamicNotch-ClockAngel.dylib` becomes the activity-host dylib. Its filter lists exactly `com.apple.ClockAngel` and `com.apple.MediaRemoteUI` |
| **Allowlist** | In code, the bundle allowlist and the executable path must match together |
| **SpringBoard** | Dylib, sites, latch and geometry unchanged |
| **Hook** | Unchanged: `SBUIIsSystemApertureEnabled` answers `original \|\| SBSEnableJindo()` |
| **Guards** | Same 16-word fingerprint, same arm file and kill switch. Each process gets its own two-tier guard files, for example `mediaremoteui.launches` and `.rate` (§8.18), so one host's trip never disables the other |
| **Logging** | Each distinct caller is logged once, so the first run shows MediaRemoteUI's gate callers |

**Reach.** MediaRemoteUI also hosts the Lock Screen Now Playing platter and the AirPlay picker. It
probably also hosts screen mirroring: `MRUActivityMirroringViewController` is in the same framework.
- YES is what all of these see on an island phone.
- Risks:
  - the Lock Screen platter may change to its island-phone variant;
  - MediaRemoteUI may have other `SBUIIsSystemApertureEnabled` callers, which the caller log will
    list.
- MediaRemoteUI does not touch Face ID, the privacy indicators or emergency calls. A fault there stays
  inside an `osservice` that is relaunched on demand.

**Success:**
- `Asked to register element … clientIdentifier: com.apple.MediaRemoteUI` within about 50 ms of
  `Activity started`;
- compact and expanded Now Playing in the island;
- the Lock Screen player unchanged;
- the timer unchanged.

**Failure:** no registration.
- If the caller log shows MediaRemoteUI never asked, the inference in this section is refuted, and the
  component change is reverted.
- If it asked and got YES, but still nothing registers, a second check exists; it gets its own
  evidence and proposal.

**Not included:**
- third-party Live Activity hosts, until one is observed: a later run starts one and reads its
  `Registered new scene … osservice<…>` line;
- Face ID, Focus and charging changes;
- any MobileGestalt change.

**Review:** one independent reviewer, since this is a new process for an existing hook. Install,
respring and the device test need the owner's approval.

### 8.21 0.1.6: Live Activity client dylib (implemented)

Development policy changed (AGENTS.md): simpler safeguards, no mandatory review gates. 0.1.6
implements the §8.20 proposal in that form.
- `zDynamicNotch-ClockAngel.dylib` becomes `zDynamicNotch-Client.dylib`. Its filter is exactly
  `com.apple.ClockAngel` and `com.apple.MediaRemoteUI`.
- In code, `kDNCClients` requires the bundle identifier **and** the resolved executable to match:
  - `/Applications/ClockAngel.app/ClockAngel` (logged on device);
  - `/Applications/MediaRemoteUI.app/MediaRemoteUI` (confirmed by the owner).
- The package verifier enforces the filter and both paths.
- Hook and checks unchanged: `SBUIIsSystemApertureEnabled` answers `original || SBSEnableJindo()`,
  after the exact-device check, arming, the DynamicPen* load check, symbol ownership, and the
  46-word and tail-call fingerprints.
- Removed: the client crash guard (both tiers of §8.18), the own-image path check, and the late
  DynamicPen* load callback. The SpringBoard dylib is unchanged, including its crash guard.
- A respring does not restart MediaRemoteUI (test 7: the same pid before and after), so the install
  steps restart both clients (DEVICE_TESTING §11.18).
- Hypothesis to confirm on device: MediaRemoteUI's island scene is blocked at the same gate as
  ClockAngel's (§8.20).
- Checks: rule tests 491 ok; decoder 73 ok; package verifier passes. The 0.1.5 package fails it, as
  it should.

**Device test 8 (owner, 0.1.6): pass.**
- Now Playing in the island for Music and the third-party app, with native artwork, waveform and
  expanded controls.
- The Clock timer works.
- With music and the timer together, the detached secondary island appears.
- The Lock Screen and Control Center media players are normal.

This confirms the §8.20 hypothesis: MediaRemoteUI was blocked at the same client gate as ClockAngel.
0.1.6 is the known-good baseline (tag `m1b-0.1.6-baseline`, `.deb` SHA-256 `b17b8329…f6ed0`).

### 8.22 M2 0.2.0–0.2.1: notch shape and layout diagnostics

**Shape.** The island is drawn by `SBSystemApertureContainerView` (probe run 2): background views
(clipping view, key lines, shadow, black fill, gain map) with a continuous corner radius on every corner,
and the element's content under the `_contentView` ivar. 0.2.0 hooks the container's own
`-layoutSubviews` (`v16@0:8`, IMP in SpringBoard). After the original runs, and only once the latch is
yes, it sets `maskedCorners` on the container and the background layers with a radius (depth ≤ 4, never
inside `_contentView`). While the island touches the top edge and spans the screen centre, only the
bottom corners are rounded, so the top meets the screen edge like the notch. Otherwise, for example the
detached minimal island in the ear, all four corners are rounded. Apple's radius, curve and animations
are kept. The hook is cosmetic: on an encoding, ivar or image mismatch it logs once and installs nothing.

**Diagnostics** (for priorities 2–4): once per SpringBoard launch, the values of the
`SBUISystemApertureLayoutMetrics` getters (`metrics: …`), and the screen frame and radius of the first
24 distinct island sizes (`shape: island …`).

**Device test 9 (owner, 0.2.0): shape unchanged.** The hook ran (`shape: notch corners installed`,
frames logged), but the island looked exactly as before. Cause: the probe's
`SBSystemApertureViewController` ivars `_containerBackgroundParent` and `_containerSubBackgroundParent`
show that each container's background views are re-parented into shared parents, outside the
container's subview tree. The visible black silhouette therefore lives outside the tree 0.2.0 walked.
Logged frames: idle {{114.333, 0}, {161.333, 33.667}} (exactly the notch); compact 214–274 × 33.667 at
y 0; expanded {{11.333, 0}, {367.333, 82}} r 41; bounce overshoot at y −1; and touch-down squish states
inset by 4 pt (y 4, e.g. {{4, 4}, {382, 86.333}}). Metrics: compact 161.333–316.667 × 33.667, expanded
min 367.333 × 84, corner radius 16.833–36.

**0.2.1 correction.** After the original layout, the masked corners are applied to the layer trees
(depth ≤ 5, mask layers included) of the container and of its background ivars wherever they are
parented: `_backgroundGroupingView`, `_subBackgroundGroupingView`, `_blobEnablingBlackFillView`,
`_gainMapView`, `_contentClippingView`, both key-line views and `_shadowView`. The element content
layer is skipped. "Attached" now means top ≤ 5 pt, so the 4 pt squish doesn't flip the corners. A
one-time dump (`shape: <ivar> … in <parent>`, `shape: layer …`: class, size, radius, curve, masked
corners, clipping, mask, shadow path and filters) records how the silhouette is drawn. If 0.2.1 is still
unchanged, that dump shows the remaining mechanism (for example a mask path or a blob filter on the
shared parent).

### 8.23 M2 0.2.2: notch silhouette, compact width cap, stable-launch guard

**Device test 10 (owner, 0.2.1): shape changed.** The layer dump (`diagnostics/test10`) shows:
- `_backgroundGroupingView` (in the shared background parent, root filter `colorInvertDisplayAware`)
  holds the black fill (inset 0.67 pt, clips).
- The sub-background view holds a backdrop, the dark key line (`plusL`, 1.67 pt outside the island),
  the light key line (`CABackdropLayer`, `colorMatrix`), the shadow, and the gain map
  (`CAGainMapLayer`).
- Every rounded layer uses Apple's private corner curve `id0`. 0.2.1 set masked corners 12 (bottom
  only) on all of them. There are no mask layers or shadow paths.

Remaining defects:
- The top could be uncovered: the touch-down squish (y 4) and transforms.
- Square top corners looked abrupt.
- The physical notch showed above the island.
- Long timers covered the status bar.
- The crash guard tripped after three deliberate resprings: records were never cleared.

**0.2.2:**
- **Silhouette.** Three black pieces (`DNTNotchPieceView`, non-interactive) inside
  `_backgroundGroupingView`, below Apple's fill:
  - a bar from 24 pt above the screen edge to 2 pt into the island;
  - two 6 pt concave ears (quarter circles tangent to the screen edge and the island's sides) at the
    screen edge. The 6 pt radius is a HYPOTHESIS for the physical notch's.

  The pieces are subviews with autoresizing (bar flexible width, right ear flexible left margin), so
  they follow Apple's animated resizes. Their frames are set in the same layout pass. A detached
  island's pieces fade to alpha 0.
- **Outlines and shadow.** The key lines and shadow get a band mask that hides everything above the
  ears' lower end, so the outline starts where the ears meet the sides. An Apple mask would never be
  replaced (none was seen).
- **Status bar.** `maximumCompactSize` width is capped at 274 pt, the widest normal compact seen
  (Now Playing). Native is 316.667: 161.333 notch + 2 × 77.667. iOS 18.2 derives
  `maximumLeadingTrailingViewSize` from it (HYPOTHESIS for 16.4.1), so each side gets ≤ 56.333 pt and
  the island stays ≥ 58 pt from the screen edges. A first step only: the notch ears are 114.333 pt
  wide, so any compact content still covers part of the time and the battery.
- **Crash guard.** 30 s after a recorded launch (main queue), the record is cleared. Only quick repeated
  failures trip it now.

### 8.24 M2 0.2.3: three-section sides, timer controls, status bar finding

**Device test 11 (owner, 0.2.2).** The top edge attaches. The sides read as one S-curve: the 6 pt ear,
about 11 pt of straight edge, and Apple's 16.833 pt bottom radius (half the height) run together.

**Sides (0.2.3).** The ear radius is min(6, 0.18 h); the bottom radius is min(Apple's, 0.36 h).

| | h | ear | straight | bottom |
| --- | --- | --- | --- | --- |
| Compact | 33.667 | 6 | 15.5 | 12.1 |
| Expanded | 82 | 6 | 46.5 | 29.5 |

- Every rounded background layer gets the new radius plus its own concentric offset (key lines +1.667,
  fill −0.667, shadow −1).
- The container's own layer keeps Apple's radius as the reference.
- A detached island gets Apple's radii back.
- The ear is a circular arc, tangent to the screen edge and to the side. Apple's `id0` bottom curve is
  tangent to the side. The island height is unchanged.

**Expanded timer controls (0.2.3, ClockAngel).** The two buttons need 122.27 pt left of the 161.333 pt
obstructed-area guide, but only 103 pt is there (§8.17). UIKit broke `width == height` and the guide
constraint, so the buttons crossed into the notch.
- The client hooks `-[SBUISystemApertureButton didMoveToWindow]`.
- On the next main-queue turn it replaces each button's 17 pt top and bottom pins with: centred,
  preferred height `container − 34` (priority 750), at most that (999).
- With Apple's 16 pt leading, 10 pt gap, `width == height` and the guide constraint, Auto Layout
  shrinks the buttons to about 38.5 pt. They end at the notch's left edge, still square, with no broken
  constraints.
- If the exact pins aren't found, nothing changes (logged once).

**Status bar (finding, not fixed).**
- The notch leaves 114.333 pt per ear, and the status bar's time (left) and icons (right) sit in those
  ears.
- Apple's compact side views are about 56 pt (concentric area 33.667 + 2 × 10 insets; Now Playing is
  274 pt wide in total), so any compact island reaches into both ears.
- The detached minimal island sits in the right ear.
- The 0.2.2 cap (274 pt) can't change that, and it limits a long timer's trailing text to 56 pt. 0.2.3
  removes it, so long timers keep their native width.
- Apps draw their own status bars, so SpringBoard can't move their items. A fix needs one of two
  options (owner decision):
  - (a) a small status-bar hook in apps that hides items under the island's current frame;
  - (b) SpringBoard's status-bar data (`SBStatusBarStateAggregator`), disabling covered items for
    every app. That needs a read-only look at the class on 16.4.1 first.

### 8.25 M2 0.2.4: circular timer buttons, silhouette scope, status-bar runtime log

**Device test 12 (owner, 0.2.3).** The three-section silhouette looks better. The expanded timer's pause
and cancel buttons became rounded diamonds.

**Cause (inference from the code; the 0.2.4 log confirms it).** The buttons live in ClockAngel's own
window, which SpringBoard shows as a remote layer, so SpringBoard's shape code (`DNTApplyCorners`)
never reaches them. `DNCControls` shrank them from 48.13 pt to about 38.5 pt, but their round
background kept the radius Apple set for 48 pt, about 24 pt. A radius above half the side, on a
continuous corner curve, draws as a rounded diamond.

**0.2.4:**
- **Buttons.** The ClockAngel hook moved to `-[SBUISystemApertureButton layoutSubviews]`.
  - After Apple's layout, and again on the next main-queue turn, any layer in the button rounded
    beyond half its shorter side is set to exactly half. That is the native ratio, so the button is a
    circle again.
  - The symbol, gestures and highlight stay Apple's.
  - The same turn applies the 0.2.3 constraint fit once.
  - The first fitted frames are logged (`controls: button …`).
- **Silhouette scope.** `DNTApplyCorners` now changes only rounded layers within 6 pt of the island's
  size: fill −1.3, key lines +3.3, shadow −2. Any smaller rounded layer in these trees keeps Apple's
  shape.
- **Status bar, option B, step 1 (read-only).** 20 s after launch, SpringBoard logs:
  - the `*StatusBar*` class names in SpringBoard, UIKitCore, StatusKit(UI) and the SpringBoard
    frameworks;
  - the ivars and methods of the aggregator, publisher, manager, override, server and split
    visual-provider classes (`statusbar: …`).

  No status-bar object is messaged. Constraint for the next step: apps lay out their own status bar
  from a per-device split provider (§4). So SpringBoard can change the status-bar *data* all apps
  receive, but where apps place items is decided in each app. The log shows which native controls
  16.4.1 offers.

### 8.26 M2 0.2.5: fill-aligned silhouette, circular buttons that follow their size, consolidation

**Device test 13 (owner, 0.2.4).**
- The buttons are circles on the first expansion but square after reopening.
- There is a slight indentation where the ear meets the side.
- The newest archive in `diagnostics/` (`test11`) is from 0.2.2, so the 0.2.4 `statusbar:` lines are
  still to be exported.

**Indentation: cause.** The test 11 dump shows Apple's black fill (`_blobEnablingBlackFillView`)
inset 0.667 pt inside the container: 235.7 × 32.3 in a 237 × 33.7 grouping view. The ears and bar were
placed on the container's edge, so each ear ended 0.667 pt outside the visible straight side.
- **0.2.5:** the bar and ears are laid out from the fill's frame in the grouping view. Each ear is a
  quarter circle tangent to the screen edge and to the fill's side.
- The fill's straight side then runs unbroken from the ear to Apple's bottom curve.
- The outline (key lines) and shadow now fade in over one ear radius below the ears (gradient mask),
  instead of starting with a hard edge next to the ear.

**Square buttons: cause.** 0.2.4's clamp only lowered radii. A collapse transient (buttons a few
points tall) lowered the background radius for good, so the next expansion drew squares. 0.2.5:
- the circular layers are recognised once, while the button is a valid size (both sides ≥ 20 pt), by a
  radius of at least 90 % of half the shorter side;
- from then on, on every button layout and again on the next turn, their radius is half their current
  shorter side, in both directions;
- other layers, including the symbol and the press highlight, are untouched;
- each new valid size is logged with the circular-layer count (`controls: button …`), up to 12, to
  check repeated expansions.

**Consolidation.** The layout metrics log, the frame log and the background layer dump are removed
(their data is recorded in §8.22–§8.25). `DNTShape.m` is one module: corners, pieces, band.

**Status bar.** The 0.2.4 runtime log is still in 0.2.5. The design of option B waits for its export.

### 8.27 M2 0.2.6: the physical notch as the geometric reference; status-bar findings

**Device test 14 (owner, 0.2.5; `diagnostics/test14`).** The silhouette and the timer buttons are better.
Over five expansions the buttons logged 38.67 × 38.67 and 38.33 × 38.67, radius 19.33 and 19.17, with 3
circular layers each: circles every time. Remaining: the idle island's bottom corners look sharper than
the physical notch.

**Reference.** Apple's iPhone X notch template (PaintCode, "iPhone X Screen Demystified") is 30 pt tall,
with 6 pt and 20 pt circular radii: 6 pt for the concave top ears and 20 pt for the convex bottom
corners (HYPOTHESIS for that assignment; it matches the owner's observation that the physical bottom
corners are rounder than 12.1 pt). Scaled to this notch's measured height (33.667 pt, §4):
- ear 6.733 pt;
- straight side 4.49 pt;
- bottom 22.444 pt, all circular.

The 0.36 × height rule is gone. The radii no longer depend on the island's size, so the curvature stays
the same as the island grows or shrinks. At idle, a bottom radius at least as round as the physical one
keeps the island inside the cut-out, so the visible shape is the notch itself.

**Why the background is extended.** Core Animation limits a radius to half the layer's height, and the
compact island is 33.667 pt tall (16.833 pt maximum). Apple's continuous `id0` curve also spans about
1.5 × its nominal radius, which is what produced 0.2.2's S-curve. So 0.2.6:
- moves the island-sized background views (fill, gain map, both key lines, shadow) 24 pt above the
  island's top. The frame is computed from the island every layout, in Apple's layout pass, so it
  animates with Apple and never accumulates. This also replaces the separate top bar;
- gives them circular bottom corners of the notch radius plus their concentric offset;
- keeps the ears as before (circular, tangent to the fill's side) and the outline fade-in below them;
- leaves the content clip island-sized (its radius is capped at half its height; content sits well
  inside the corners);
- restores Apple's frames, radii and `id0` curve on a detached island.

**Status bar (0.2.4 runtime log, `diagnostics/test14/statusbar-runtime.txt`).**
- SpringBoard already has a native avoidance mechanism. `SBWindowSceneStatusBarManager` keeps
  per-reason avoidance frames (`setAvoidanceFrame:reason:statusBar:animationSettings:options:`,
  `_applyAvoidanceFrameToStatusBar:…`).
- Only `_UIStatusBarVisualProvider_DynamicSplit` (the island layout) acts on them: `_cutoutWidthConstraint`,
  `_cutoutCenterConstraint`, `avoidanceFrameUpdatedFromFrame:withAnimationSettings:options:`. So on
  island phones the time and icons move aside for the island.
- The notch providers (`_Split`, `_Split1170_Wide`) have a fixed `cutoutLayoutGuide` sized from
  `+notchSize`, and no avoidance code.
- SpringBoard can also hide status-bar parts (`SBStatusBarPartVisibilityAssertion`) and hides items tied
  to visible aperture elements (`SBStatusBarStateAggregator`
  `_systemApertureElementIsVisibleForStatusBarItem:`).
- Each app picks its provider in-process from the display exclusion area (§4).
- **Conclusion:** SpringBoard alone can move items only in its own status bars (Home Screen, Lock
  Screen, Control Center), by making the notch provider there follow the avoidance frame. In apps it can
  only hide parts. Native repositioning inside apps needs app-side code: a small hook in UIKit's notch
  provider that applies the avoidance frame to its cutout guide. That is the owner's decision. The
  runtime logger is removed (its output is saved).

**Device test 15 (owner, 0.2.6): pass.** The notch geometry is visually approved. Music, timer,
expanded controls and simultaneous activities render correctly. 0.2.6 is the M2 visual baseline (tag
`m2-0.2.6-visual-baseline`, `diagnostics/release/baseline-0.2.6/`, SHA-256 `f71d23b0…0035`). The
silhouette is frozen unless a concrete defect is found.

### 8.28 M2 0.2.7: the notch status bar makes room for the compact island (app-side)

**Owner decision (2026-12-14):** an app-side UIKit hook, after §8.27.

**Design.**
- **SpringBoard publishes** the span of every visible island container that lies in the status-bar band
  (top ≤ 47 pt and height ≤ 47 pt, the Split provider's height; an expanded island covers the bar and is
  left out). It runs from the shape hook's layout pass, which does not change the silhouette.
  - The span is the union of min x, max x and max y, in pixels, in the 64-bit state of the Darwin notify
    name `com.aimeeaidanu.dynamicnotch.island` (`DNTIslandRules.h`).
  - Every launch on the target clears the state first. Only an installed shape hook marks it active. A
    stock, killed or tripped SpringBoard therefore leaves apps native.
- **`zDynamicNotch-StatusBar.dylib`** loads into every UIKit process (filter `com.apple.UIKit`) and acts
  only in an `.app` on the exact device with no DynamicPen* image.
  - It hooks (0.2.7; 0.2.8 uses the guide setter, §8.29) `-[_UIStatusBarVisualProvider_Split setupInContainerView:]`, after checking that it is
    Split's own method in UIKitCore, the encoding `@24@0:8@16`, and that `cutoutLayoutGuide` is `@16@0:8`.
  - It skips `DynamicSplit`, which has its own avoidance.
  - Outside SpringBoard it installs only if the state is already active. In SpringBoard, whose state is
    still the previous launch's at that point, it installs only with the arm file.
  - On each state change, the guide's width constraint (and its centre-X constraint, if there is one)
    is set so the cutout covers the span. Apple's margin beyond the notch is kept, and the cutout is
    never narrower than native.
  - The cutout stops 64 pt short of each edge, so the time and the battery keep room (removed in 0.2.8,
    §8.29).
  - Changes animate with a 0.45 s critically damped spring. Apple's regions move the items; nothing is
    hidden or drawn.
- **Hypotheses for device test 16:**
  - the guide has exactly one constant width constraint and at most one centre-X constraint (otherwise
    it logs its constraints once and stays native);
  - Apple's leading and trailing regions are pinned to the guide;
  - the notch is centred (exclusion area 114.333–275.667 of 390, §2).

### 8.29 Device test 16 (0.2.7) and the 0.2.8 correction

**Result (owner):** the status bar still overlaps the compact island; the time and battery are partly
covered. Archive: `diagnostics/test16/test16.logarchive`.

**Findings (log):**
- **SpringBoard published correct spans.** The idle island is 114.33–275.67 (the notch), the compact
  timer 66.00–340.00 (bottom 33.67), and squish and expansion transitions in between. Expanded islands
  were left out ("no compact island").
- **The status-bar hook did not install in SpringBoard:** `notch provider setup or cutout guide not as
  expected`. The test 14 dump lists every method of `_UIStatusBarVisualProvider_Split` (95), and
  `setupInContainerView:` is not one of them (only DynamicSplit's own is). So 0.2.7's "Split's own
  method" check failed correctly. The notch subclass's setup is in a class that was not dumped
  (`FixedSplit`).
- **No app logged anything** (MobileTimer, ClockAngel, MediaRemoteUI, the third-party music app and a
  mail app ran). The only silent exit is "state not active". Cause (inference): SpringBoard cancelled its
  notify registration right after each `notify_set_state`, and notifyd keeps a name's state only while
  someone is registered. With no listener alive, apps read 0.
- **Constraints:** not observed, because the hook never ran.
- **64 pt rule:** it would also have failed. For the 66–340 island it caps the cutout at 326, 14 pt
  short of the island's right edge (over the battery).

**0.2.8:**
- SpringBoard keeps its notify registration for its whole life.
- The hook is on Split's own `setCutoutLayoutGuide:` (`v24@0:8@16`, confirmed in the test 14 dump,
  UIKitCore). The first apply runs on the next main-queue turn, once the constraints are active.
- The guide may be constrained as (A) a constant width with at most one centre-X, or (B) a left/leading
  plus a right/trailing edge. Anything else logs the guide's constraints once and stays native.
- Apple's cutout is computed from the guide's laid-out frame, minus the tweak's own offsets.
- The edge reserve is removed. An edge moves only where the island reaches past Apple's cutout, to the
  island plus Apple's margin (at least 4 pt), and stays on screen. Items that still do not fit sit under
  the island.
- **Diagnostics (once per process):**
  - an `inert` line with the state value in apps;
  - `no notch provider has set its cutout guide`, if the setter is never used (hypothesis: setup
    stores the ivar directly);
  - after the first applied span, the guide constraints and the status bar's view tree (classes, frames,
    alpha). This shows whether Apple's regions follow the guide and what happens when they get narrow.
- **Hypothesis:** the notch provider has no width-based item hiding (DynamicSplit's cutoff tables are its
  own). If the trailing region is too narrow, the 0.2.8 dump decides between native options next.

### 8.30 Device test 17 (0.2.8) and 0.2.9: SpringBoard moves the native regions

**Result (owner):** overlap unchanged in compact music and timer, and the positions did not move.
Archive: `diagnostics/test17/test17.logarchive`.

**Findings (log, confirmed):**
- **No app builds a notch status bar.** Every app that started (MobileTimer, ClockAngel, Spotlight,
  MediaRemoteUI, Sileo and others) logged `ready`, then `island span received, but no notch provider has
  set its cutout guide`. Only SpringBoard's setter fired. So SpringBoard draws the status bar seen over
  apps too, and §8.27's "each app picks its provider in-process" does not describe the visible bar.
  0.2.7's app-side dylib was unnecessary.
- **SpringBoard's cutout guide** (`_UIStatusBarForegroundView`, one notch status bar):
  - `guide.top = foreground.top`; `foreground.trailing = guide.trailing + 114.333`; `guide.width = 161.333`;
    `guide.height = 33.667`.
  - Two layout guides have `bottom = guide.bottom`, and one has `leading = guide.trailing + 6.667`
    (the right region).
  - The left (time) region has no horizontal constraint to the guide. Widening the guide can move only
    the right region, never the time. 0.2.8 rejected this shape (width + one edge) and stayed native.
- **Spans:** correct as in test 16.

**DynamicSplit (§8.27, by inference):** Apple's island layout gets avoidance frames from SpringBoard
and, from them, sets its cutout width and centre constraints. Both regions are pinned to that cutout,
and per-width tables scale or hide items. The notch layout has none of this. So the equivalent here is
to move the notch layout's own regions.

**0.2.9 (SpringBoard only; the app dylib and the notify state are removed):**
- Hooks Split's own `setCutoutLayoutGuide:` in SpringBoard (UIKitCore, `v24@0:8@16`) to collect status
  bars.
- The region guides are those whose `bottom` equals the cutout's bottom; it expects 2, else it logs and
  stays native.
- For each region it moves the constraint on its inner edge (the right/trailing edge of the left
  region, the left/leading edge of the right one), or else its single centre-X. Apple's region layouts
  then place the time and icons. Nothing is drawn, hidden or scaled.
- An inner edge moves only where the island reaches past the notch, then keeps Apple's gap to the notch
  (at least 4 pt) from the island. It never moves inward or past the region's outer edge.
- Every span change animates with a 0.45 s critically damped spring and restores on shrink. Apple's
  native frames are recorded before the first change.
- **Diagnostics (once per SpringBoard launch):** each region's frame, its constraints and the chosen
  constraint; after the first move, the status bar's view tree.
- **Hypothesis:** the notch layout has no width-based item hiding. If the right region is too narrow
  for its icons, the dump shows how Apple's region layout handles it; that decides the next step.

### 8.31 Device test 18 (0.2.9) and 0.2.10: moving the items themselves

**Test 18 (0.2.9):** the status bar moved for the first time, but the time left the screen and the
icons did not move.
- The two guides sharing the cutout's bottom are the time region (width 66.667, centre-X = foreground
  leading + 66) and a full-width guide (width 390, trailing = foreground trailing), most likely Split's
  `_mainRegionsLayoutGuide`. The icons sit in a third guide, the one whose leading = cutout trailing +
  6.667.
- The "inner edge" constraint 0.2.9 found on each was the guide's own content inset (`UILayoutGuide.trailing
  = self.trailing − 5.667`, `UILayoutGuide.leading = self.leading + 25.5`), with the wrong sign: the time
  ended at x −61…−24, and the trailing-aligned icons stayed put.
- The items are direct subviews of `_UIStatusBarForegroundView` (music island): time
  `_UIStatusBarStringView` −61…−24 (moved), cellular 285.3–304.7, network type 312–329, battery
  336.3–363.7.
- Spans arrive in quick steps during one transition (84.33–298.33, then 66–340 within 0.1 s; an idle
  bounce at 111.67–278.33). Each restarted 0.2.9's 0.45 s spring.

**0.2.10 (SpringBoard only, same hook):**
- On every island layout, the foreground's item views (class `_UI…`, not containers, in the main row)
  are measured by their own untransformed frame (`center`, `bounds`) and split by side.
- Each side moves together by the smallest whole-pixel translation that keeps 6 pt from the island,
  never toward it and never closer than 12 pt to the screen edge. Idle (span = notch) gives zero:
  stock positions. Pure rule `DNTPlaceItems`, host-tested.
- If the edge stops them short, right-side items that would still touch the island fade (alpha), and
  the rest move only as far as they need. The time, the battery (`Battery`), the privacy indicator
  (`Sensor`) and pills never fade. Apple's alpha is restored; if Apple changes it meanwhile, Apple's
  value stands. A view whose transform Apple set is left alone.
- **Timing:** inside Apple's animation block the change joins it; otherwise, if the island container
  has a running `bounds`/`position` animation, a copy of it (class, curve, duration, begin time;
  delegate removed) carries the change from the current presentation value; otherwise a 0.35 s spring.
- Expected: music (75–312) time −15.67 pt, cellular fades, network type and battery +6 pt; timer
  (66–340) time −24.67 pt, battery +9.67 pt, cellular and network type fade.
- **Diagnostics:** one line per changed placement (shifts, counts, fades, timing source; 24 max) and a
  view dump after the first move.

### 8.32 Device test 19 (0.2.10) and 0.2.11: composing with Apple's item updates

**Test 19 (0.2.10):** placement worked after a respring, then the time stopped moving, and the idle
island's tap pop moved it.
- `statusbar: an item has Apple's own transform` appeared at the first collapse; from then on the time
  was skipped (`left +0.00 (0 items)`). Apple's `_UIStatusBarDisplayItem` sets its view's `transform`
  and `alpha` from its own state (`-_updateComputedTransform`, `-_updateComputedAlpha`; iOS 16 runtime
  headers). That erased the translation, and the cached record no longer matched, so the time looked
  like Apple's.
- The tap pop is reported as spans 98.33–292 / 95–295 with bottom 37.33–37.67, and the collapse bounce
  as 111.67–278.33 with bottom 34.33. Every compact activity is exactly the notch height (bottom
  33.67).
- Placement never found the island's animation (`by an own 0.35 s spring` throughout).

**0.2.11 (SpringBoard only):**
- **Island state** (`DNTClassifySpan`, host-tested): no island; idle (within 3 pt of the notch, which
  includes the bounce); activity (notch height ± 0.5 pt); transient (anything else, such as the pop).
  A transient layout leaves the status bar as it was.
- **Composition:** a region carries a shift, a display item a fade flag (weak map tables). Hooks on
  `_UIStatusBarDisplayItem`'s own `_updateComputedTransform` and `_updateComputedAlpha` add them
  after Apple computes its value. Apple's value is recomputed each time, so offsets cannot
  accumulate, and a zero shift leaves Apple's value untouched. If Apple did not write (the view still
  holds our last value), Apple's last value is the base.
- **Lifecycle:** placement runs when the island state changes and after Split's own
  `statusBarRegionsUpdated` (coalesced to the next main-queue turn), so new or re-laid-out items are
  placed without an island resize. A new item joins its region's shift as soon as Apple computes its
  transform.
- Items are measured on screen minus the shift applied. Each side's shift is applied to every region
  whose main-row items are on that side. The timing search now also covers the container's subviews.
- All hooked and called methods are checked (own or inherited, encoding, UIKitCore); on any mismatch
  it logs the method and encoding and stays native.

### 8.33 Device test 20 (0.2.11) and 0.2.12: back to view-level placement

**Test 20 (0.2.11): every status-bar item disappeared.**
- At 02:47:09 a placement forced Apple's `_updateComputedTransform` and `_updateComputedAlpha` on
  three items. From 02:47:11 the time was no longer found (`left +0.00 (0 items)`): its alpha was 0.
  After that, one right-side fade flipped on and off every 1.5–2 s, through region updates and our
  forced recomputes.
- **Root cause:** Apple's computed values are not what the views show. Split drives item visibility
  and animations on the views as well, so recomputing from outside Apple's own flow overwrote the live
  rendering state, and the composition hooks then kept it. Calling or hooking these display-item
  methods is dropped; `verify-tweak-package.sh` now fails if their selectors appear.
- The island classification worked: pops and bounces were `transient` or `idle` and left the status
  bar alone.

**0.2.12 (from 0.2.10, SpringBoard only):**
- Same item measurement, placement rule and fades as 0.2.10, on the item views only (`_UI…`
  foreground subviews in the main row). Nothing of Apple's is called.
- **Lifecycle fix (test 19):** what the view shows that is not our own last value is Apple's, and ours
  goes on top of it. A view is never skipped. Idle hands Apple's values back; if Apple wrote since, its
  value stands. Views we never touched are never written.
- Placement reruns when the island state changes (0.2.11 classification) and after Split's own
  `statusBarRegionsUpdated` (coalesced). Measurement ignores transforms, so reruns are idempotent.
- Animation: joins the island's animation block if one is open, else a 0.4 s critically damped
  spring from the current state. The search for the island's animation is removed: tests 19 and 20
  never found one.

### 8.34 Device test 21 (0.2.12, pass) and 0.2.13: Focus beside the time

- Test 21: status-bar placement works with compact music, short and long timers; time and battery
  stay fully visible. 0.2.12 is the status-bar baseline (`m2-0.2.12-statusbar-baseline`).
- Remaining: the Focus icon is half under a long timer. On the notch layout it sits beside the time
  (tests 19–20: two left-side items during timers). 0.2.12 never faded left-side items, so when the
  screen edge stopped the group, Focus stayed under the island.
- 0.2.13: on the left, only the time (the string view) is protected; Focus and other icons there may
  fade like the right side's. The time then moves only as far as it needs. Nothing else changes.

### 8.35 M3: shared activation mechanisms for native island features (0.3.0, investigation)

The island features all go through one of three activation paths. M3 maps each feature to its path
and then opens the path, not the feature.

**A. SpringBoard's own elements** (charging `SBChargingSystemApertureElementProvider`, ringer/silent
mode, Face ID lock glyph, flashlight, alert items through `SBSystemApertureAlertItemPresenter`, …).
They are created by SpringBoard code that asks whether this is an island device, through:
- **the subtype `S` at tier-B sites** (§8.3; Jindo flag + subtype, unattributed). Runtime traces from
  tests 16–20 show eight are hit: `3b4e80`, `4ab1d8`, `14dff0`, `25815c` at startup, `6c10d4`,
  `457c0c` later, and `1afcc8` right after a timer starts. All still get 2532.
- **`SBUIIsSystemApertureEnabled` before the latch decides** (new finding, tests 16–20): SpringBoard
  functions `70701c` (two calls) and `498390` call it once per launch at about +0.4 s after hooks, ~0.4 s
  *before* the latch decides at the aperture controller's init, so they get NO. If they set up
  components once (likely, one call per launch), those components run in non-island mode for the whole
  session. This is a startup-ordering gap of the stage-1 latch, shared by every feature behind them.
- excluded sites (privacy indicators, Face ID glyph `SBUI 1f0dc`/`63010`, `UISDisplayContext`) stay
  excluded unless a feature needs them and evidence shows it is safe.

**B. Out-of-process elements** (calls in InCallService, Maps navigation, AirPods/accessory cards,
Clock timer, Now Playing). A process hosts an element through `SBUISystemApertureElementSource` /
`SBSSystemApertureSceneCreationRequest`; SpringBoard hosts the scene in `SBSystemApertureSceneElement`
(whose init asks `SBUIIsSystemApertureEnabled`, already YES). The client side asks
`SBUIIsSystemApertureEnabled` in its own process (SBUI `63858` / `516fc`), which outside SpringBoard
is exactly `SBSIsSystemApertureAvailable()` (2532: NO). So **one hook per process** activates any
out-of-process feature: the client dylib's, already proven for ClockAngel and MediaRemoteUI. Adding a
feature is adding its process to `kDNCClients` once evidence shows the process asks.

**C. Live Activities** (third-party and Apple ActivityKit): `SBActivityManager` and the activity
element observer in SpringBoard, gated by `_enableActivities:` (`da298`, allowlisted) and
`SBUIIsSystemApertureEnabled` (YES). Third-party activities render from their archived views in
SpringBoard's scene. Expected to work already (hypothesis); test 23 checks it. Apple apps whose
activity UI is a hosted scene (Clock, Now Playing) need path B.

**0.3.0 (diagnostics, no behavior change):**
- **Gate map (SpringBoard, read-only, 35 s after launch, utility queue).** For the 26 unattributed
  gate functions (`kDNTGateFunctions`) and every traced native call, it logs the nearest
  Objective-C method before it (blocks and helpers are emitted after their method: a heuristic) and
  the code that calls it, tail-calls it, forms its address (ADRP+ADD), or forms the address of a
  constant block literal whose invoke it is. Pure rule `DNTCodeRefersTo`, host-tested.
- **Client discovery.** The client dylib's filter adds `com.apple.SpringBoardUIServices`, so it loads
  in every process that loads that framework. Outside the allowlist it only observes: the answer stays
  native and each caller is logged once with the process (Apple bundle or executable name; a third-party
  process is not named). SpringBoard is excluded.
- Next (0.3.1, evidence-based): decide the latch earlier (tentatively at the first main-thread
  `SBUIIsSystemApertureEnabled` call, as `da298` already does) if the map shows `70701c`/`498390` own
  island features; promote tier-B sites that the map attributes to feature elements; add the observed
  feature processes to the client allowlist. Calls and Emergency SOS only after their UI is verified to
  remain usable.

### 8.36 Test 23 (0.3.0) results and 0.3.1

Owner: charging, AirPods, Face ID, flashlight absent; Maps shows only an icon in the notch (not
expandable, no ETA); silent switch, calls and third-party activities not tried; timer and the third-party
music app fine; status-bar items "sometimes disappear after a bit". SpringBoard restarted once
(11:43:01) with no crash report (a clean disconnect; presumably a manual respring).

**Gate map** (every gate function starts exactly at a method's IMP, so the attribution is exact):
- `70701c` = `-[SBProximitySettings setDefaultValues]`, `498390` = `+[SBProximityBacklightPolicyFactory
  createNewProximityBacklightPolicy…]`. The pre-latch NO is the **proximity sensor** set-up, not an island
  feature. This phone's sensor is in the notch, so the stock answer is right: **no earlier latch**.
- Feature gates (Jindo flag + subtype): `14dfcc` = `+[SBLockElementViewProvider deviceSupportsElement]`
  (Face ID lock element, site `14dff0`), SBUI `15d94` = `-[SBUIPasscodeLockViewBase
  _accountingForExternallyShownProudLock]` (`15db8`), `3249fc` = `-[SBRingerControl
  activateRingerHUD:withInitialVolume:fromSource:]` (`324bc0`), `6c1090` = `-[SBStatusBarStateAggregator
  setBatteryChargingState:]` (`6c10d4`).
- Not features (left native): cover-sheet presentation and grabber gestures (`65dac`, `3b4e80`, `4ab1d8`,
  `5d0954`), passcode overlay `viewDidLoad` (`47bfbc`), screen mirroring (`25815c`), switcher zoom from
  the island (`1afcc8`, `457c0c`; native animation, later candidate), hardware-button `Jindo flag`
  functions, `-[SBInCallPresentationSession _createJindoElementIfNeeded]` (asks
  `SBUIIsSystemApertureEnabled`, already YES after the latch).
- No gate was seen for the flashlight.

**Out-of-process callers** (all got NO): `com.apple.Maps` (10 sites; executable under
`/private/var/containers/Bundle/Application/<UUID>/Maps.app/Maps`) and `com.apple.BluetoothUIService` (11
sites, at AirPods connection; it then posted a plain banner). During navigation SpringBoard showed Maps'
`navigationBlue` background activity as its own status-bar pill element (`SystemAperturePills`): the
icon-only island. Maps' own navigation element needs Maps to see YES.

**0.3.1:**
- Sites `14dff0`, SBUI `15db8`, `324bc0`, `6c10d4` join the allowlist (indices 10–13; words from the
  §8.3 table, host-checked to reach S). Post-latch they answer 2556 like tier A.
- `kDNCClients` adds Maps (one `*` path component for the container UUID) and BluetoothUIService
  (`/Applications/BluetoothUIService.app/BluetoothUIService`, hypothesis; observers of Apple bundles now
  log their executable, so a mismatch shows the real path).
- Status bar: unchanged placement. The log caps (40) ran out within four minutes, so the disappearance
  is not in the logs; caps are now 300 and each line names the window and the faded item classes. One
  real gap closed: a status bar off screen when the island went idle kept our fade and shift; now it
  gets Apple's values back at that moment.

### 8.37 Test 24 (0.3.1) results and 0.3.2

Owner: Face ID padlock, Face ID and passcode unlock, silent mode, charging (unlocked and Lock Screen),
Maps turn-by-turn compact and expanded views, timer and the music app all pass. AirPods still show the
plain banner. Status-bar items still disappear after interacting with the island.

- **AirPods:** BluetoothUIService runs from `/System/Library/CoreServices/BluetoothUIService.app/`
  (logged by 0.3.1's observer line), not `/Applications`, so it stayed an observer. 0.3.2 fixes the path.
- **Status bar:** the extended logs show the home-screen status bar (`UIStatusBarWindow`) losing items
  from our item count within ~0.4 s of an activity appearing (time and the faded cellular icon), and
  `0 items` on a side for long stretches, while `SBCoverSheetWindow`, `SBMainSwitcherWindow` and
  `SBStatusBarReusePoolWindow` bars are placed normally. No Apple log line explains it, and the
  settings assertions (alpha 0 for switcher/alert animations) are all removed on time. The placement
  lines cannot show who hid the items. 0.3.2 logs `statusbar state` (read-only): per status bar, on
  every change and 1 s after each island state change, each item's class, alpha, hidden flag, x, our
  transform/fade records, and the lowest ancestor alpha. Not yet a fix (hypothesis: Apple hides item
  views, or the whole bar, on island interaction; or our fade record outlives a view's reuse).

### 8.38 Test 25 (0.3.2) results and 0.3.3

Owner: AirPods connection in the island passes. No disconnection animation, home-screen status bar items
still disappear and do not return after lock/unlock, and the silent switch flipped quickly sometimes
leaves the island stuck.

- **AirPods disconnect:** BluetoothUIService logs nothing and posts nothing when the AirPods go back in the
  case, so there is no event to show (it posts only the connection). Not a gate.
- **Stuck island (silent switch):** Apple's ringer alert (`SBRingerAlertElement`, auto-invalidating
  assertion, 3 s) invalidated at 12:12:19.131 *while a touch on the island was in progress*
  (`setScalingContent: YES … interaction` 18.996 → 19.662). Its view (282 pt wide, 54–336) was never
  removed afterwards, and the next ringer element (12:12:34) never got its timer scheduled. It cleared
  only at the 12:13:10 lock. Apple's aperture manager lost the removal during an interaction; nothing of
  ours is on that path (the shape hook only changes corners). Not fixed; avoid touching the island while
  a ringer alert ends.
- **Status bar:** the 0.3.2 state lines show the real cause. When items "disappear" the status bars
  (`UIStatusBarWindow`, `SBCoverSheetWindow`, the reuse pool) have **no item views at all**
  (`UIStatusBarWindow:; bar alpha 1.00, on screen`), and others hold only part of the set (time only;
  time and Focus; a 1.4× battery and an image). Item views were never faded or shifted away by us; we only
  set transform and alpha and cannot remove views. So Apple empties the status bars (**wrong: test 26
  showed our shift triggers Apple's overflow removal, §8.39**). Hypothesis: on an
  island phone SpringBoard limits each status bar to some *parts* (`enabledPartIdentifiers` /
  `disabledPartIdentifiers`, avoidance frame) around the island, a layout meant for
  `_UIStatusBarVisualProvider_DynamicSplit`; the notch's `Split` provider shows nothing, or keeps it, when
  those part names do not match. 0.3.3 logs each bar's enabled and disabled parts, its avoidance frame and
  any nested item views. It also adds an A/B switch: with
  `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.nostatusbar` present, nothing is
  placed (report only), to confirm the emptying happens without our placement.

### 8.39 Test 26 (0.3.3): the status-bar cause, and 0.3.4

Owner: with placement on, items disappear; with the `nostatusbar` file (placement off), they stay. So
§8.38's "Apple empties the bars on its own" was wrong: Apple removes them **because of our shift**.

- The state lines show the same `_UIStatusBar` going from placed items to an empty foreground within
  4 ms of a placement (12:20:23.531 → 23.535). Parts are not the cause: every bar had all parts enabled
  (only `dateAndTime`/`lock` disabled, as stock), and the avoidance frame just follows the island.
- `_UIStatusBarRegion` has `disableItemFrameBasedOverflow` and `overflowedDisplayItem`; `_UIStatusBar`
  has `_rearrangeOverflowedItems`. A region drops a display item whose view frame leaves the region, and
  a view's frame includes its transform. The time starts at its region's leading edge (x ≈ 26) and the
  battery ends near the trailing edge, so shifting them outward overflows them, and the iterative
  overflow then removes the rest. Placement off never moves a frame, so nothing overflows.
- **0.3.4:** while a bar has items shifted, its regions get `disableItemFrameBasedOverflow = YES` (UIKit's
  own switch; set before the shift is applied). Apple's value is restored once nothing is shifted
  (idle). Placement, fades and animations are unchanged.

### 8.40 M3 stability baseline (0.3.4) and 0.3.5

Test 27 passed: status-bar placement and visibility stable, existing features intact. 0.3.4 is tagged
`m3-0.3.4-stability-baseline` (`c8dd0d7`) and archived in `diagnostics/release/baseline-0.3.4/`
(SHA-256 `78a1b8c6…1b87`). Geometry and the status bar stay as they are unless a concrete defect appears.

**0.3.5:**
- Diagnostics removed: the gate map (its findings are in §8.36), the status-bar state lines (§8.37–§8.39),
  and the 300-line log caps (now 100). The `nostatusbar` A/B switch stays (no cost; it found §8.39).
- Client observers are quiet: nothing is logged in a process until it asks, then its Apple executable
  once and each caller once. The broad SpringBoardUIServices filter stays for one more test, to find the
  processes behind calls and third-party Live Activities (neither was tried yet); it is narrowed to the
  observed processes afterwards.
- Native transition: `1afcc8` (`-[SBFluidSwitcherViewController isJindoEnabled]`) and `457c0c`
  (`-[SBMainSwitcherControllerCoordinator _shouldZoomFromSystemApertureForTransitionContext:]`) are
  allowlisted, so an app opened from an island activity zooms out of the island (and back), as on an
  island phone. Both are hit at runtime after a timer starts (tests 16–25).
- Calls: SpringBoard's `-[SBInCallPresentationSession _createJindoElementIfNeeded]` already sees YES; the
  in-call process is observed. Test 28 makes a short ordinary call first; nothing call-related is enabled
  until it shows the call UI stays usable.
- Stuck silent-mode alert (§8.38, lower priority): Apple's ringer element loses its removal when it
  expires during a touch on the island. Not reproduced since; if it recurs, the next step is to log
  the aperture's pending-removal state around touches. No code change.

### 8.41 Test 28 (0.3.5)

Passed: the app zooms out of the island and back (sites `1afcc8`/`457c0c`), status bar, Now Playing,
other system animations, Maps. Calls were not tried.

Third-party Live Activity, reported as not working. The log shows the native path works, and Apple
suppressed the activity:
- The test app (a floating-clock app) requested activities through ActivityKit, and SpringBoard
  (`SpringBoard:Activity`) logged "started, creating system aperture element". chronod hosts the
  activity's `ActivityUIServices.SystemAperture` scene, which activated normally. SpringBoard shows one
  activity element at a time and queues the others ("added to pending activities").
- The same app kept a Picture-in-Picture window on screen for the whole test. The PiP layer
  publishes `associatedBundleIdentifiersToSuppressInSystemAperture` = that app, and
  `SystemApertureController` invalidated promoted elements for that bundle each time. "Elements ordered
  by promotion" stayed `(null)` until an unrelated AirPods element appeared.
- Our hooks did not take part. No SpringBoard caller was refused, and chronod never asked
  `SBUIIsSystemApertureEnabled`. Hypothesis: with the PiP window closed, the activity shows. Test 29
  checks this. No code change.

### 8.42 0.3.5 owner feedback and 0.3.6

**Third-party Live Activities: deferred (owner, 2026-12-14).** Further third-party apps did not work
reliably. Compatibility is **unverified and deferred** to a later milestone, not known to be unsupported.
The native ActivityKit path (§8.35 C, §8.41) is unchanged. No more investigation in M3.

**Calls.** Owner test (0.3.5, a call to their own number, no log): the island showed a green phone icon
on the left only, with no timer or waveform. Long press did not expand it, and the green call pill stayed
around the status-bar time. That is the call's status-bar style override drawn by SpringBoard's pill
element (`SBSystemApertureStatusBarPillElementProvider`, stage 1), as with Maps' `navigationBlue` before
Maps saw YES (§8.36). The full call element comes from InCallService's scene, and InCallService asked
nothing in the 0.3.5 build (observe-only). 0.3.6 adds InCallService to `kDNCClients`
(`/Applications/InCallService.app/InCallService`) and names it in the client filter, so it loads even
if it does not link SpringBoardUIServices. Hypothesis until test 29: with YES, InCallService publishes
its own compact (timer, waveform) and expanded call views, and SpringBoard stops drawing the pill for it.

**Charging visuals.** The charging alert is `SBPowerAlertElement` in the **compact** layout mode. It
reaches exactly x 40–350 (310 pt) in tests 24–28, and so do Focus notices (`SBNoticePresentableElement`).
No timer or music island ever reached it. Beside the 161.33 pt notch that leaves each side 74.33 pt. The
trailing content ("NN%" + battery) is right-aligned: the screenshot shows "%" starting exactly at the
notch edge (x 275.7). So the digits are drawn under the physical notch, not cut by the label (UILabel
would show "…"). On the 14 Pro the same cap would leave (310 − 125) / 2 = 92.5 pt (hypothesis: the cap is
`maximumCompactSize` or `maximumLeadingTrailingViewSize` of `SBUISystemApertureLayoutMetrics`). The fix
raises that cap by the notch's extra width (36.33 pt), which needs the getter's code fingerprint, and the
probe only listed its signature. So 0.3.6 logs both getters' values and first 20 words once, plus one
subview dump of the first wide island (classes, frames, label text lengths, never text). The hook
follows in 0.3.7.

**Status bar under wide alerts (0.3.6).** The time and the battery never faded, so the 310 pt alert
covered them. They now fade only when the island still touches them (`DNTItemFadeGap`) after the
furthest move the screen edge allows (`DNTFadeWhenCovered`), and come back when it shrinks. With the
measured frames (time ≈ 31–69, battery 336.3–363.7) that means an island starting left of x 53.3 or ending
right of x 347.7. Only the charging and Focus alerts do that. The ringer alert (54–336) and every timer
and music island are unaffected (host tests). The privacy indicator and pills never fade. Placement,
overflow handling and animation are unchanged.

**Stuck silent-mode alert: deferred.** In test 25, after the ringer's auto-invalidating assertion expired
during a touch (`setScalingContent: YES … interaction`), `SystemAperture:Manager` never logged
"Reevaluating promoted elements" again. The next charging element registered, but its timer was never
scheduled, until the lock reset everything. Apple's manager stops reevaluating after an invalidation in
an interaction. Nothing of ours is on that path, and there is no fingerprinted entry point to re-run
it. A fix would mean reaching into SystemAperture's private state machine (disproportionate). Documented,
not fixed. Workaround: lock and unlock.

**Remaining system features (brief):**
- Flashlight: no gate (§8.36), and no island element seen. Not offered by this firmware's island; not
  pursued.
- Screen recording and Personal Hotspot: both are status-bar style overrides, which SpringBoard's pill
  element already draws in the island (the same path as the call pill and Maps' `navigationBlue`).
  Expected to work already; test 29 checks them.
- AirDrop: no process asked during any test (none was tried). The observers stay one more round to see
  which process asks.

**Discovery stays for one round.** The broad SpringBoardUIServices filter remains until test 29 shows
which call and AirDrop processes ask. 0.3.7 then narrows it to the proven clients.

### 8.43 Test 29 (0.3.6)

**Calls work.** With InCallService enabled, Apple's own call element shows: the phone icon and timer on the
left with the waveform on the right (compact), and the expanded view with avatar, timer, number, speaker
and end-call buttons. So InCallService was the missing client (§8.42 hypothesis confirmed). The owner
passed the call status bar, but the compact screenshot (timer at 0:00) still shows the green pill at
x ≈ 12–72 pt, partly under the island (from x ≈ 56.7), possibly mid-transition. Call controls (mute,
keypad) and an incoming call were not tried.

**Expanded call: speaker button under the notch.** In the owner's screenshot the speaker button spans about
x 252–302, y 17–67 pt, so its top-left lies under the notch's right end (x ≤ 275.67, y ≤ 33.67). It shows a
round black bite at about (255, 12) pt, roughly 21 pt in radius. Hypothesis: that is Apple's camera
shadow, drawn at the right end of the sensor region. On the 14 Pro it would sit over the camera. Here it
follows our wider sensor region. The fix needs the view tree of the expanded call. The one-time dump
fired on the charging alert (step 1) instead (confirmed by the log).

**Screen recording and Personal Hotspot work** through SpringBoard's pill element, as expected (§8.42).

**Log archive (test 29).** Default-level lines were recovered with `log collect --start` afterwards.
- The status bar under the charging alert worked: `left -33.33 (1 items, 1 faded), right +14.33 (3 items, 3
  faded)`, then everything returned. So the charging failure is the percentage (still "%").
- Compact limits (0.3.6 log): `maximumCompactSize` 316.667 × 33.667, `maximumLeadingTrailingViewSize`
  77.667 × 33.667, `minimumCompactSize` 161.333 × 33.667, `compactConcentricAreaSize` 33.667²,
  `maximumHorizontalMinimalViewSize` 45 × 33.667, `compactLegibleAreaInsets` 0/10/0/10.
- Decoded from the logged words. `maximumCompactSize` is 18 words, ending in `retab`: width =
  `[self <getter A>]` + a loaded constant, height from a stub B. `maximumLeadingTrailingViewSize` starts
  72 bytes later (its two B calls resolve to the same stub as the maximum's): width = max(0, (`[self <getter
  X>]` − B.width) × 0.5), height B.height. With B = the sensor (161.33): X = 316.67, the maximum.
- Hypothesis: A does not follow the sensor (316.67 = 390 − 2 × 36.67), so the native maximum is also
  316.67 and each side natively gets (316.67 − 125) / 2 = 95.83 pt. With the notch it gets 77.67. The
  charging alert is 310 pt (x 40–350) in every test, which natively would leave 92.5 pt per side. Here it
  leaves 74.33. The screenshot shows "%" right at the notch edge (x 275.7) and no digits in the screenshot
  pixels at all, so the digits are clipped, not just under the notch.
- The 0.3.6 dump of the charging alert listed only the leading side ("Charging", 8 characters, wants 62.3,
  through an `_SAUIPortalView`). The trailing container was missing because the dump skipped empty-frame
  views together with their subviews (fixed in 0.3.7).
- The archive's only AirDrop transfer (10:42:21) was the 0.3.6 package itself, received while 0.3.5 was still
  running (SpringBoard restarted at 10:42:46). `AirDropUI` (`com.apple.Sharing.AirDropUI`) logged
  "ActivityKit activity for AirDrop not supported on this device." It never asked `SBUIIsSystemApertureEnabled`
  through a loaded SpringBoardUIServices (no observer line), so its gate is a different check, still
  unidentified. **AirDrop: deferred** (not required for M3).
- The compact call island spans x 59–328.67. The status bar's left side then has two items (the call pill and
  the time). The time faded later in the call; the pill never fades (`DNTFadeNever`).
- The only other observer was CoreAuthUI (`SpringBoardUIServices+0x6386c`, `+0x516fc`, native NO), which is
  the passcode/Face ID sheet, not island content.

**0.3.7.**
- Charging room: `maximumCompactSize` is fingerprinted (whole function) and returns its native width plus
  (notch width − native sensor width) = 36.33. `maximumLeadingTrailingViewSize` (first 20 words) returns at
  least (maximum − sensor) / 2 = 95.83, whether or not its own call reaches the hooked maximum. Both are
  optional: if either fingerprint differs, both stay native and nothing else changes. Expected: the charging
  alert grows to about 346 pt, and time and battery fade as before.
- Client filter: exactly ClockAngel, MediaRemoteUI, Maps, BluetoothUIService and InCallService. The
  SpringBoardUIServices entry and the observer mode are gone, and so is the M2 activity-observer state dump.
- One diagnostic: the first expanded island after a respring lists its SpringBoard-side subviews once
  (classes, frames, masks; never text). For the expanded call it should show whether SpringBoard draws the
  round bite or only hosts the call's scene.

### 8.44 Test 30 (0.3.7) and the M3 release candidate (0.3.8)

Passed: the green call pill (gone during the call, so test 29's was mid-transition), Maps and AirPods
(through the narrowed filter), timer, Now Playing, other animations.

**The compact-maximum hypothesis (§8.43) is wrong.** Both getters resolved (`resolve: ok … 5 methods`),
but `maximumCompactSize` never logged its one line after the latch, so nothing sent it during the test. The
charging alert was again x 40–350, with "%" only. Whatever sizes the charging alert is not this getter, at
least not through `objc_msgSend`. 0.3.8 removes both hooks and their fingerprints (no effect, so no code).
Hypothesis now: the trailing view reports a width that fits "%" and the battery (about 54 pt from the notch
edge, with 20 pt to the island edge), and its portal clips the digits on the left. 0.3.8 dumps the first
wide island again, and now lists empty-frame and hidden views' subviews and every view's intrinsic width.

**Expanded call: the bite is our sensor's right end.** Measured on the test 30 screenshot, the bite in the
audio-route button is a circle centred at (258.8, 16.9) pt with a 16.5 pt radius. That matches the
round right end of the notch-sized sensor region (x 275.67 − 16.83, half of 33.67). So the call's
content knows the notch geometry and masks the sensor shape. It does not move its buttons out of the way.
The button (centre 277.2, 42.3; radius 24.8) overlaps the notch at x 252–275.67, y 17.5–33.67. The 0.3.7
dump, taken as the island collapsed, shows SpringBoard draws nothing there. It hosts InCallService's scene
(`SBSystemApertureSceneElementScenePresenterView`, full screen) and the compact accessories. The layout is
InCallService's. Hypothesis: it places its buttons from the expanded frame's top, which our zero top inset
moves 11.33 pt up, and beside a 125 pt sensor. Moving them is geometry polish with no known entry point yet:
**deferred** past M3. The button stays usable; only its top-left corner is under the notch.

### 8.45 Test 31 (0.3.8): M3 baseline

All of test 31 passed (DEVICE_TESTING §12.9). No refusals, and the crash guard confirmed each launch stable.

The charging dump (fixed walker) shows the trailing side for the first time. The source views sit under the
alpha-0 view in an empty-frame container:
- `UILabel` x 254.3–287.3, y 8.0–26.0, wants 33.0, 6 characters (the percentage);
- `BSUICAPackageView` x 289.3–331.3 (the battery);
- island x 40–350, so 18.7 pt from the battery to the island edge;
- the leading `UILabel` ("Charging", wants 62.3) at 52–114.3, shown through an `_SAUIPortalView`.

So the label has the width it wants. It is placed right-aligned against the battery, and its first 21.4 pt
(254.3–275.67) lie under the notch, where the sensor-shaped shadow hides them. Only "%" lies beyond the
notch. Hypothesis: the alert's 310 pt width does not follow the sensor, so on the 14 Pro the label would
end up beside the 125 pt sensor (edge x 257.5) instead of under it. A fix must widen the alert by the
notch's extra 36.33 pt or move the trailing content right. The width source
is not `maximumCompactSize` (§8.44). Backlog (ROADMAP).

### 8.46 M4 (0.4.0): Settings pane

What can be configured, checked against the code paths (no new hooks):

| Option | Mechanism | Applies |
| --- | --- | --- |
| Enabled (master) | Both dylibs stay inert at launch when it is off. Clients also check it on every call. | Respring |
| Adaptive Positioning | `DNTApply` treats the island as idle: Apple's place and alpha. | At once |
| Fade Covered Icons | `DNTMayFade` answers "never". | At once |
| Charging, Silent Mode | Sites 13 and 12 get the native answer (pre-0.3.1). | Next event |
| Face ID | Sites 10 and 11, from the value at launch, so the lock element and the passcode side always agree. | Respring |
| AirPods, Timers, Now Playing, Maps | The client's `SBUIIsSystemApertureEnabled` returns the original answer. | Next activity |

Not offered:
- **Appearance.** The only visual parameters are the approved notch geometry (sensor size, shape, insets).
  Changing them is not a preference.
- **Gestures.** They are Apple's (tap, long press, swipe), and the tweak does not touch them.
- **Calls.** Off would leave the call's status-bar pill without an element (§8.42), which is worse than either state.
- **Third-party Live Activities.** They share site da298 with the latch decision. Unverified anyway (§8.41).
- **App zoom.** Left out to keep the list short.

Storage: `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.plist`.
- It sits beside the arm file because the sandboxed clients cannot see `/var/mobile/Library/Preferences`.
- The pane writes it atomically and posts `com.aimeeaidanu.dynamicnotch/preferences`.
- The dylibs read it with `NSData`; no `CFPreferences`. A missing or unreadable file gives the defaults, all on (0.3.8).
- The kill switch and the arm file still decide first. The 0.3.3 `nostatusbar` file is gone; Adaptive Positioning replaces it.

Status row: SpringBoard keeps notify state `com.aimeeaidanu.dynamicnotch/active` at 1 while its hooks are ready.
notifyd drops a name's state when its last registration goes, so SpringBoard holds its token open.

Respring button: `SBSRelaunchAction` (reason `RestartRenderServer`, options 4, fade to black) sent through
`FBSSystemService`. Both are looked up at run time.

Test 32 (2026-12-15, owner, no log archive) confirmed:
- Settings writes the plist, and the options persist.
- The sandboxed clients read it: the Timers and Maps switches work.
- The Respring button works.

## 9. Sources

- Header and symbol sources:
  - SDK TBDs: `~/theos/sdks/iPhoneOS16.5.sdk` (iOS 16.4 20E238) and [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) (`iPhoneOS16.4.sdk`)
  - [lechium/iPhone_OS_16.4_20E247](https://github.com/lechium/iPhone_OS_16.4_20E247) (16.4 protocols)
  - [qingralf/iOS16-Runtime-Headers](https://github.com/qingralf/iOS16-Runtime-Headers) (16.0)
  - [MTACS/iOS-17-Runtime-Headers](https://github.com/MTACS/iOS-17-Runtime-Headers)
- Decompiles: [SuperChaoM/iPhone15-3_17.6.1_21G101_Restore](https://github.com/SuperChaoM/iPhone15-3_17.6.1_21G101_Restore),
  [EthanArbuckle/iPhone17-1_18.2_22C152_Restore](https://github.com/EthanArbuckle/iPhone17-1_18.2_22C152_Restore)
- Status bar provider selection: [andyleenz/pixel3-ios ios16-red-status-bar.md](https://github.com/andyleenz/pixel3-ios/blob/main/docs/ios16-red-status-bar.md) (third-party, iOS 16.7)
- Notch geometry reference: [PaintCode, iPhone X Screen Demystified](https://www.paintcodeapp.com/news/iphone-x-screen-demystified) (209 × 30 pt notch, 6 pt and 20 pt radii; §8.27)
- Tweaks: listed in section 1.
- Dopamine: [opa334/Dopamine](https://github.com/opa334/Dopamine) (`systemhook/src/common/common.c`,
  `launchdhook/src/jbserver/jbdomain_watchdog.c`, `DOJailbreaker.m`)
- Theos: [theos.dev installation (macOS)](https://theos.dev/docs/installation-macos),
  [rootless](https://theos.dev/docs/rootless), [arm64e deployment](https://theos.dev/docs/arm64e-deployment)

Raw copies (headers, decompiles, tweak sources) were kept outside the repository during research
and are **not** committed. Some are proprietary-derived, and several upstreams are unlicensed.
