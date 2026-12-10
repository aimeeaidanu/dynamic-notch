// DNPEnvironment — exact-target gate and passive environment facts.

#import <Foundation/Foundation.h>
#import <mach-o/loader.h>

NS_ASSUME_NONNULL_BEGIN

/// Exact target. Anything else makes the probe do nothing.
extern NSString *const DNPTargetProductType;  // iPhone14,7
extern NSString *const DNPTargetBuild;        // 20E252
extern const NSInteger DNPTargetMajor, DNPTargetMinor, DNPTargetPatch;  // 16.4.1

/// YES only in SpringBoard on iPhone14,7 running 16.4.1 (20E252) under a rootless jailbreak.
/// On NO, `reason` explains which check failed.
BOOL DNPIsExactTarget(NSString *_Nullable *_Nullable reason);

/// YES for Apple code: an image under /System/, or under /usr/lib/ *and* inside the dyld shared
/// cache. The cache check matters because Dopamine is believed (HYPOTHESIS) to overlay /usr/lib
/// with its own files (e.g. systemhook.dylib), which are not in the cache.
BOOL DNPIsAppleImage(const char *_Nullable path, const struct mach_header *_Nullable header);

/// Logs device/OS/jailbreak facts, read-only MobileGestalt answers and non-system images
/// loaded into SpringBoard (to spot DynamicPeninsula or other island/notch tweaks).
void DNPLogEnvironment(void);

/// Jindo/aperture/island keys from the SpringBoard feature-flag plists: the system default under
/// /System/Library/FeatureFlags and any overrides under /var/preferences/FeatureFlags. Files are
/// only read (each at most 1 MiB). Skipped when the optional time budget is spent.
void DNPLogFeatureFlagFiles(void);

NS_ASSUME_NONNULL_END
