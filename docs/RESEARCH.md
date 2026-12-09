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
  confirmed. That the compared value comes from `SBFEffectiveArtworkSubtype` is still a hypothesis.
- HYPOTHESIS: `SBSEnableJindo`/`SBEnableJindo` are feature-flag checks
  (`os_feature_enabled(SpringBoard, Jindo)`) rather than hardware checks. **Run 1 (§6.2)**: this is
  supported for `SBSEnableJindo`. The live value of the flag is unknown.
- HYPOTHESIS: there is no separate "has Dynamic Island" MobileGestalt key; everything derives
  from ArtworkDeviceSubType. **Run 1 (§6.2)**: both caching gate blocks read only
  `ArtworkTraits` → `ArtworkDeviceSubType`.
- HYPOTHESIS: because the gates cache their result, hooks must be installed in the tweak
  constructor, before SpringBoard's first call. ElleKit loads tweaks before `UIApplicationMain`,
  so this should hold.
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
  may still publish 2556 to apps. **PROBE** for the stock values. The effect after a hook is an M1 check.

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
behavior). "L3 (shape)" means the control flow and the register use are read from
`scripts/disasm-words.sh` output, while the identity of the import stubs it calls is still L2.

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
  listed here.

### 6.2 Gate functions

| Function | 16.4.1 behavior | Cached | Level |
| --- | --- | --- | --- |
| `SBSEnableJindo` (SBS) | Loads `x0 = "SpringBoard"`, `x1 = "Jindo"` and tail-branches to import stub `0x1c5649b00` | no | L2: the stub is assumed to be `os_feature_enabled_impl` (two domain/feature C strings, no other arguments) |
| `SBSIsSystemApertureAvailable` (SBS) | `dispatch_once`, then `ldrb` of a cached byte | **yes** | L3 (shape) |
| its once-block | `if (stub_1c5649b00("SpringBoard","Jindo")) { t = MGCopy…(CFSTR("oPeik/9e8lQWMszEjbPzng"), 0); if (t) { v = [t objectForKey:@"ArtworkDeviceSubType"]; if (v) sub = (int)[v …]; } } byte = (sub == 2556 \|\| sub == 2796)` (the last line runs only if the flag call returned non-zero) | n/a | L3 (shape) |
| `SBUIIsSystemApertureEnabled` (SBUI) | Outside SpringBoard (`mainBundle.bundleIdentifier` is not `com.apple.springboard`): tail-calls stub A. In SpringBoard: `sub = stub B(); if (sub == 2796 \|\| sub == 2556) tail-call stub C; else return 0` | **no** | L3 (shape); stubs A, B and C are unresolved |
| `SBFEffectiveArtworkSubtype` (SBF) | `dispatch_once`; the block stores the sign-extended 32-bit result of a selector call on `MGCopy…(ArtworkTraits)[@"ArtworkDeviceSubType"]` | **yes** | L3 (shape) |
| `SBFEffectiveDisplayCornerRadius` (SBF) | `dispatch_once`; the block reads MG `DeviceCornerRadius` | yes | L2 |
| `SBHScreenTypeForCurrentDevice` (SBH) | `dispatch_once`, then `_SBHScreenTypeLookup` | yes | L2 |
| `SBEnableJindo` (SpringBoard) | One instruction: `b 0x201f76b10` (word `1598a677`) | n/a | L2, see below |

- **CONFIRMED (L3 shape, 16.4.1)**: the once-block in `SBSIsSystemApertureAvailable` first calls the
  same stub (`0x1c5649b00`) with the same `"SpringBoard"`/`"Jindo"` arguments that `SBSEnableJindo`
  tail-calls. If that call returns 0 (`cbz w0`), the block skips the store and the cached byte keeps
  its zero initial value. This feature-flag precondition is **new compared with the 17.6.1
  decompile**, which has only the subtype test.
- **CONFIRMED (L4)**: at probe time the `SBFEffectiveArtworkSubtype` once-predicate had already
  run, and the cached value is **2532**. DynamicPeninsula does not spoof the effective subtype that
  SpringBoard sees.
- **CONFIRMED (L4)**: the `SBSIsSystemApertureAvailable` and `SBHScreenTypeForCurrentDevice`
  predicates had also run. They print the same value as the done `SBFEffectiveArtworkSubtype`
  predicate. The code compares it with −1 (`cmn x8, #1`), and `DNPDescribeLoadedValue`
  mis-symbolizes it as `systemhook.dylib`gJBServerCustomPort+…`. The probe did not read the
  cached `SBSIsSystemApertureAvailable` result byte.
- **CONFIRMED (L4)**: the `SBFEffectiveDisplayCornerRadius` predicate was 0. Nothing had called it yet.
  The cached `SBHScreenTypeForCurrentDevice` value was **17**.
- HYPOTHESIS (strong): the `[HOOKED?]` flag on `SBEnableJindo` is a **false positive**.
  - Its target `0x201f76b10` is 16-byte aligned and lies inside the range `0x201f74b70…0x201f78670`
    that SpringBoard's ordinary, unflagged calls also use, such as `objc_msgSend`, `objc_retain`
    and `objc_release`.
  - That range is the dyld shared cache's stub area, which `dladdr` attributes to no image. A
    hooking library's runtime trampoline cannot be mapped inside the cache's address range, and no
    argument registers are set up before the branch.
  - The simplest reading is `SBEnableJindo() { return SBSEnableJindo(); }` as a tail call through an
    import stub.
  - The probe's heuristic treats "not in any image" as non-Apple, which causes the flag (§6.7, item 1).
  - It stays a hypothesis until the stub is resolved or a clean run shows the same word.
- Every `0x201f7xxxx` (SpringBoard), `0x1c56xxxxx` (SBS/SBF), `0x1d8eaxxxx` (SBUI) and
  `0x1fb1axxxx` (SBH) target that the report calls "not in any image" is read the same way: a
  shared-cache stub, not evidence of a hook. The same applies to the `__stack_chk_guard` and
  `_dispatch_main_q` GOT slots shown outside any image.

### 6.3 Gate consumers in SpringBoard

All five consumers call the same SpringBoard import stub, `0x201f76300` ("stub S" below), and
compare its result with 2556/2796. None of them carries `[FOREIGN]` or `[HOOKED?]`.

| Method (type encoding) | What it does with stub S | Level |
| --- | --- | --- |
| `-[SBSystemApertureController initWithWindowScene:]` (`@24@0:8@16`) | Builds its state first (domain, defaults observers for `alwaysShowSystemApertureOnClonedDisplays`/`…InSnapshots`), then at +0x1d8: `x0 = S(); x8 = (x0 == 2796 \|\| x0 == 2556) ? self : nil; return objc_retain(x8)`. On 2532 it returns nil. | L3 (shape) |
| `-createHighLevelSystemApertureWindowWithWindowScene:` (`v24@0:8@16`) | +0x2c: if `S()` is neither 2796 nor 2556, branch to the end. Otherwise create the `SBSystemApertureWindowScene` / `SBSystemApertureWindow` ("Jindo Window"), `SBSystemApertureViewController`, scene hoster, layout monitor server and portal source. | L3 (shape) |
| `-createHighLevelWindowSceneWithDisplayConfiguration:` (`v24@0:8@16`) | +0x20: same early exit. Otherwise create an `SBSystemApertureSceneSpecification` scene named "SystemAperture". | L3 (shape) |
| `-[SBSystemApertureStatusBarPillElementProvider init]` | `if (!SBEnableJindo() \|\| (S() != 2556 && S() != 2796))` → `NSAssertionHandler` with "Nope. You cannot do this without this feature being enabled and being on a Jindo device." | L3 (shape) |
| `+[UISDisplayContext sb_embeddedDisplayDefaultContext]` | +0xa4: passes `S()` straight to a setter on the mutable display context (selector unresolved; probably `setArtworkSubtype:`). | L2 |

- **CONFIRMED (L3 shape, with DynamicPeninsula)**: on 16.4.1 the native aperture controller,
  its window and its window scene are each gated **only** by stub S being 2556 or 2796. None of
  them calls `SBEnableJindo` or `SBSIsSystemApertureAvailable`.
- **CONFIRMED (L3 shape)**: the status-bar pill provider needs **both** `SBEnableJindo()` and stub
  S. If either is false it raises an assertion, which would take down SpringBoard. Any enabler
  that makes its caller construct it must make both true.
- HYPOTHESIS (strong): stub S is `SBFEffectiveArtworkSubtype`.
  - It is compared with artwork subtypes at every call site.
  - It takes no arguments.
  - The 18.2 decompile names `SBFEffectiveArtworkSubtype` at the same place in `-initWithWindowScene:`.
  - Not yet resolved on 16.4.1 (§6.7, item 1).
- OPEN: who creates `SBSystemApertureController` and the pill provider, and under which
  condition. Candidates: `-[SpringBoard systemApertureControllerForMainDisplay]` and
  `-[SBEmbeddedDisplayWindowSceneDelegate _configureForConnectingWindowScene:windowSceneContext:]`.
  This matters because of the assertion above.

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
  something loaded may change it. Run 2 decides between these.
- **CONFIRMED (L1/L2)**: `SBUISystemApertureLayoutMetrics` on 16.4.1:
  - `-sensorRegionSize` (`{CGSize=dd}16@0:8`): two calls produce a BOOL (an import stub, then an SBUI
    selector stub, possibly a "large phone" test). Width = `BOOL ? const[+0x768] : const[+0x760]`,
    height = `const[+0x770]`.
  - `-_minimumScreenEdgeInset` (`d16@0:8`): returns `const[+0x7b0]` (`adrp; ldr d0; ret`).
  - `-interSensorRegionInWindowSpace` (`{CGRect=…}16@0:8`): x = `BOOL ? 232.0 : const[+0x778]`, y
    from a method on self, width = 9.0, height = `const[+0x770]` (the sensor height).
  - The probe does not print the `__const` doubles (§6.7, item 2). The 17.6.1/18.2 values from §4 are
    likely but unconfirmed for 16.4.1.
- **CONFIRMED (L1)**: `-minimumScreenEdgeInsets` (`{NSDirectionalEdgeInsets=dddd}16@0:8`),
  `+sharedInstanceForEmbeddedDisplay`, `-[SBSystemApertureViewController minimumSensorRegionFrame]`,
  `-[SBSystemApertureController defaultIslandFrameInCoordinateSpace:]` and
  `+[_UIStatusBarVisualProvider_Split1170_Wide notchSize]` exist.

### 6.5 Live state and interference

- **CONFIRMED (L4)**: one `SBWindowScene` with 16 windows, none of them an `SBSystemApertureWindow`.
  `SpringBoard._activitySystemApertureElementObserver` is nil. The native aperture is **not running**.
  DynamicPeninsula's island is drawn by DynamicPeninsula itself.
- **CONFIRMED (L4)**: none of the inspected gate functions, once-blocks or gate-consuming methods
  is `[FOREIGN]`. The only `[HOOKED?]` is `SBEnableJindo` (§6.2, likely a false positive).
  - Scope of this check: it covers only those functions' start addresses, plus branches in their
    first four instructions.
  - It does not cover patches deeper in a function, swizzles of other selectors (the manifest does
    not check IMP owners) or C-level hooks on imports such as `MGCopyAnswer`.
- Conclusion: **no evidence that DynamicPeninsula touches the native gates or the aperture
  classes, but interference is not excluded.**
  - The cached subtype 2532 and the missing aperture window both fit a tweak that draws its own UI.
  - `UIScreen._artworkSubtype = 0` is the one unexplained value.

### 6.6 What run 1 settles for M1a

| ROADMAP M1a question | Answer from run 1 | Status |
| --- | --- | --- |
| Which gate creates `SBSystemApertureController`? | Stub S (subtype ∈ {2556, 2796}) inside `-initWithWindowScene:` and the two creators. `SBEnableJindo` is needed only by the pill provider. | Shape confirmed; stub identity and the creator are open |
| Do gates cache? | `SBFEffectiveArtworkSubtype` and `SBSIsSystemApertureAvailable` use `dispatch_once`. `SBUIIsSystemApertureEnabled` does not. Hooks must be installed in `%ctor`. | Confirmed (L3 shape) |
| Layout selectors and encodings | Present, with encodings. The constants are not dumped. | Partly |
| Notch rect and corner radius | `{{114.333, 0}, {161.333, 33.667}}`, 47.33 pt | Confirmed (L4) |
| Clean hook fingerprints | Not available from a run with DynamicPeninsula | Open, needs run 2 |

### 6.7 Run 2 proposal (needs owner approval; not implemented)

Run 2 is needed. The reasons:

- ROADMAP M1a step 3 requires fingerprints from a clean baseline.
- `SBEnableJindo`'s `[HOOKED?]` flag is unresolved.
- Stub S and the feature-flag stub are unresolved.
- The live Jindo feature-flag value is unknown.
- The aperture creator is unknown.
- The layout constants are missing.

Proposed probe 0.0.3. It stays read-only, with no new calls into gate code:

1. **Stub resolution.** For a branch target outside every image, read the 16-byte stub only after
   checking that the memory is readable. Decode the arm64e auth-stub shape (ADRP/ADD/LDR/BRAA, or
   ADRP/LDR/BR), read the GOT slot, strip the PAC bits and `dladdr` the result. Print
   `-> image`symbol`. A target that resolves into an Apple image no longer counts as `[HOOKED?]`.
2. **FP constants.** Annotate `LDR Dt/St` (unsigned immediate) after ADRP with the loaded value as a
   double or float. Today `DNPIsLdrX` matches only 64-bit integer loads.
3. **Cached gate bytes.** Annotate ADRP-based `LDRB`/`STRB` with the current byte, for example the
   `SBSIsSystemApertureAvailable` result. Print −1 as `#-1 (once: done)` instead of symbolizing it.
4. **Feature flag.** Read `/System/Library/FeatureFlags/Domain/SpringBoard.plist` and an override
   under `/var/preferences/FeatureFlags/` (file reads only) and print the `Jindo` entry. Do not call
   `os_feature_enabled_impl`.
5. **Creator.** Inspect the two creator candidates (§6.3), using the same static dump as the other
   consumers.
6. **Call-site list (optional, time-boxed).** Scan SpringBoard's `__TEXT` for `BL` to stub S and to
   `SBEnableJindo`. Name each enclosing method from an IMP table built with the existing read-only
   runtime calls. This lists every subtype consumer that the scoped design in §6.8 has to account for.
   Skip it if it would push `sectionsMs` past 250 ms.

Run 2 itself follows DEVICE_TESTING.md §7 option B, with one correction found in run 1:
DynamicPeninsula loads **two** images into SpringBoard (`DynamicPeninsula.dylib`,
`DynamicPenUIKit.dylib`). Both must be excluded for one respring. Choicy is already installed
(`ChoicySB.dylib` is loaded), so no new install is needed. Offline IPSW analysis stays deferred.

### 6.8 M1b architecture (draft; depends on run 2)

Run 1 is enough to choose the shape of M1b. It is not enough to start writing hooks, because the
hook targets need L3 identities and clean fingerprints. Proposal:

- **Package.** `tweak/` package `com.aimeeaidanu.dynamicnotch`, SpringBoard only, ElleKit, hooks
  installed in `%ctor`. The gates are cached with `dispatch_once` (§6.2), so the hooks must be in
  place before SpringBoard's first call.
- **Guard layer.** As in ROADMAP M1b:
  - exact target, kill switch, crash counter;
  - refuse to run while either DynamicPeninsula image is loaded;
  - run-2 prologue fingerprints for every hooked function, plus the instruction words around each
    scoped call site (the `bl` followed by `cmp #2796`/`#2556`).
  - On any mismatch, install nothing and log once.
- **Enable layer, call-site scoped.**
  - Hook stub S's target, expected to be `SBFEffectiveArtworkSubtype`. Return 2556 only when the
    PAC-stripped return address is one of the verified call sites: `-initWithWindowScene:` +0x1dc,
    `-createHighLevelSystemApertureWindowWithWindowScene:` +0x30 and
    `-createHighLevelWindowSceneWithDisplayConfiguration:` +0x24. Every other caller gets the original
    2532.
  - Home-screen layout, screen type 17, CoverSheet, the Face ID glyph, the privacy indicators and the
    `UISDisplayContext` published to apps therefore stay on stock notch behavior.
  - A global subtype override (the 16.5 injector's approach) is the fallback only. It would move
    SpringBoard-wide layout to a 2556 device on a 2532 screen.
- **Pill provider.** Its init asserts unless `SBEnableJindo()` and stub S both pass (§6.3). Before
  M1b, run 2 has to show who creates it and whether the Jindo flag is already on.
  - If it must be created: add its call site to the scoped list, and make `SBEnableJindo` true by
    hooking `SBSEnableJindo` (20 bytes) only if the flag is off.
  - Never inline-patch `SBEnableJindo` itself. It is a single 4-byte instruction, so a trampoline
    would overwrite the next function.
- **Geometry layer.** Hook `-[SBUISystemApertureLayoutMetrics sensorRegionSize]`,
  `-_minimumScreenEdgeInset` and `-interSensorRegionInWindowSpace`.
  - The idle sensor region becomes the notch: 161.333 × 33.667 pt at y = 0. Read the size from
    `UIScreen._exclusionArea` and fail safe unless it equals the run-1 rect.
  - The exact replacement inset and gap wait for the run-2 constants.
- **Not hooked.** MobileGestalt, `SBSIsSystemApertureAvailable`, `SBUIIsSystemApertureEnabled`,
  `sb_thisDeviceDisplayShape`/exclusion area and the status-bar providers. Apps keep the notch status bar.
- **Known risk.** Other aperture code may consult stub S or `SBUIIsSystemApertureEnabled` later. The
  run-2 call-site list (§6.7, item 6) and the supervised M1b test find these. Each new call site needs
  evidence before it is added.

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
