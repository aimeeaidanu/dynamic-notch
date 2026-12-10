// DNPLoadOrder: evidence for the DynamicPeninsula guard design (RESEARCH.md §6.9; run-2 results in §7.6).
//
// Records, without hooking anything, which images were loaded when the probe's constructor ran and
// when SpringBoard finished launching, so the report shows:
//   - whether TweakInject dylibs load in ascending byte order of their file names (the ElleKit
//     behavior a "load after DynamicPeninsula" guard would rely on);
//   - whether any DynamicPeninsula image was present at constructor time and at launch;
//   - how many scenes were already connected at UIApplicationDidFinishLaunchingNotification (one or
//     more means that notification is too late to install hooks before the aperture is created).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Called from the constructor after the exact-target check, only if no probe marker file exists.
/// Reads only dyld image counts/names.
void DNPRecordConstructorState(void);
/// Called on the main thread from the didFinishLaunching observer, under the same marker condition.
/// Reads image counts, UIApplication.connectedScenes, UIWindowScene.windows and
/// -isKindOfClass: SBSystemApertureWindow (public getters and a type check only).
void DNPRecordLaunchState(void);
/// Logs the recorded state and the load-order consistency check.
void DNPLogLoadOrder(void);

NS_ASSUME_NONNULL_END
