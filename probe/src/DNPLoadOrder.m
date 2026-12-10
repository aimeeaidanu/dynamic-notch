#import "DNPLoadOrder.h"
#import "DNPBudget.h"
#import "DNPLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

static BOOL sCtorRecorded, sLaunchRecorded;
static uint32_t sCtorImageCount, sLaunchImageCount;
static unsigned sCtorPeninsulaImages, sLaunchPeninsulaImages;
static uint64_t sCtorNs, sLaunchNs;
static long sLaunchScenes = -1;          // -1: not read
static long sLaunchApertureWindows = -1;  // SBSystemApertureWindow instances in connected scenes
static char sOwnName[256];

static const char *DNPLastComponent(const char *path) {
    const char *slash = path ? strrchr(path, '/') : NULL;
    return slash ? slash + 1 : (path ?: "");
}

// DynamicPeninsula's images (DynamicPeninsula.dylib, DynamicPenUIKit.dylib) share this prefix.
static BOOL DNPIsPeninsulaImage(const char *path) {
    return strncasecmp(DNPLastComponent(path), "dynamicpen", 10) == 0;
}

static BOOL DNPIsTweakInjectImage(const char *path) {
    return path && strstr(path, "/usr/lib/TweakInject/") != NULL;
}

static unsigned DNPCountPeninsulaImages(uint32_t count) {
    unsigned found = 0;
    for (uint32_t i = 0; i < count; i++) {
        if (DNPIsPeninsulaImage(_dyld_get_image_name(i))) found++;
    }
    return found;
}

void DNPRecordConstructorState(void) {
    sCtorNs = DNPNowNs();
    sCtorImageCount = _dyld_image_count();
    sCtorPeninsulaImages = DNPCountPeninsulaImages(sCtorImageCount);
    Dl_info info;
    if (dladdr((const void *)&DNPRecordConstructorState, &info) && info.dli_fname) {
        strlcpy(sOwnName, DNPLastComponent(info.dli_fname), sizeof(sOwnName));
    }
    sCtorRecorded = YES;
}

void DNPRecordLaunchState(void) {
    sLaunchNs = DNPNowNs();
    sLaunchImageCount = _dyld_image_count();
    sLaunchPeninsulaImages = DNPCountPeninsulaImages(sLaunchImageCount);
    @try {
        // Public getters only (connectedScenes, UIWindowScene.windows, -isKindOfClass:).
        NSSet<UIScene *> *scenes = UIApplication.sharedApplication.connectedScenes;
        sLaunchScenes = (long)scenes.count;
        Class apertureWindow = objc_getClass("SBSystemApertureWindow");  // no +initialize
        if (apertureWindow) {
            long windows = 0;
            for (UIScene *scene in scenes) {
                if (![scene isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                    if ([window isKindOfClass:apertureWindow]) windows++;
                }
            }
            sLaunchApertureWindows = windows;
        }
    } @catch (__unused NSException *exception) {
        // -2: that read threw (scenes first, then the window walk).
        if (sLaunchScenes < 0) sLaunchScenes = -2;
        else sLaunchApertureWindows = -2;
    }
    sLaunchRecorded = YES;
}

void DNPLogLoadOrder(void) {
    DNPLogSection(@"Load order (DynamicPeninsula guard evidence)");
    if (!sCtorRecorded) {
        DNPLog(@"[load] constructor state not recorded");
        return;
    }
    DNPLog(@"[load] constructor: image=%s imageCount=%u peninsulaImages=%u", sOwnName, sCtorImageCount,
           sCtorPeninsulaImages);
    if (sLaunchRecorded) {
        DNPLog(@"[load] didFinishLaunching: imageCount=%u peninsulaImages=%u connectedScenes=%ld "
               @"apertureWindows=%ld msAfterConstructor=%.0f",
               sLaunchImageCount, sLaunchPeninsulaImages, sLaunchScenes, sLaunchApertureWindows,
               (double)(sLaunchNs - sCtorNs) / 1e6);
    } else {
        DNPLog(@"[load] didFinishLaunching state not recorded");
    }

    // Expected under ElleKit's ascending byte-order dlopen sequence: a TweakInject image whose file
    // name sorts before ours was loaded before our constructor ran (index < constructor image
    // count), and one sorting after was not. Adjacent TweakInject images should also ascend, except
    // where a tweak image is a dependency of an earlier one: dyld then lists it right after the image
    // that needs it (run 1 has one such inversion). ElleKit defers an IsTweakManager image until just
    // before the next injected non-manager tweak, which keeps that order (RESEARCH.md §6.9 F1).
    // Inversions are listed for analysis by hand.
    uint32_t count = MIN(_dyld_image_count(), (uint32_t)4096);
    unsigned tweaks = 0, consistent = 0, inconsistent = 0, inversions = 0;
    const char *previous = NULL;
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!DNPIsTweakInjectImage(path)) continue;
        const char *name = DNPLastComponent(path);
        tweaks++;
        if (previous && strcmp(previous, name) > 0) {
            inversions++;
            DNPLogDetail(@"[load] inversion at index %u: %s after %s", i, name, previous);
        }
        previous = name;
        if (!sOwnName[0] || strcmp(name, sOwnName) == 0) continue;
        BOOL sortsBefore = strcmp(name, sOwnName) < 0, loadedBefore = i < sCtorImageCount;
        if (sortsBefore == loadedBefore) consistent++;
        else inconsistent++;
        DNPLogDetail(@"[load] %4u %s sortsBeforeProbe=%d loadedBeforeProbeCtor=%d%@%@", i, name, sortsBefore,
                     loadedBefore, DNPIsPeninsulaImage(path) ? @" [peninsula]" : @"",
                     sortsBefore == loadedBefore ? @"" : @" [INCONSISTENT]");
    }
    DNPLog(@"[load] summary: tweakInjectImages=%u consistentWithByteOrder=%u inconsistent=%u adjacentInversions=%u",
           tweaks, consistent, inconsistent, inversions);
}
