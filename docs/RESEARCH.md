# Research findings (M0)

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
  or `SBEnableJindo()`. **PROBE**: the "Gate-consuming methods" section disassembles
  `-initWithWindowScene:` and the window/scene creators and resolves their `bl` targets.
- HYPOTHESIS: `SBSEnableJindo`/`SBEnableJindo` are feature-flag checks
  (`os_feature_enabled(SpringBoard, Jindo)`) rather than hardware checks. **PROBE** (gate
  disassembly, CFString/C-string references).
- HYPOTHESIS: there is no separate "has Dynamic Island" MobileGestalt key; everything derives
  from ArtworkDeviceSubType. **PROBE** (block-invoke disassembly shows the MG key each gate reads).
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
  **PROBE**: the "Screen" section logs `UIScreen._exclusionArea.rect`.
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

## 6. Sources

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
