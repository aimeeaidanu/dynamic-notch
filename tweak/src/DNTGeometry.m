#import "DNTGeometry.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import "DNTMemory.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <stdatomic.h>
#import <substrate.h>

typedef CGSize (*DNTSizeIMP)(__unsafe_unretained id, SEL);
typedef NSDirectionalEdgeInsets (*DNTInsetsIMP)(__unsafe_unretained id, SEL);

// The verified implementations (signed, read once in step 5), stored before hooking.
static DNTSizeIMP sSensorRegionSize;
static DNTInsetsIMP sMinimumScreenEdgeInsets;
static atomic_bool sLoggedSize, sLoggedInsets;

// 0.3.6 diagnostic (RESEARCH.md §8.42), once per launch: the compact-size limits and the first words of the
// two maximum getters, to fingerprint them. The charging alert reaches 310 pt (x 40–350), which leaves its
// trailing view 74.33 pt beside the 161.33 pt notch. Getters only; nothing is set.
static void DNTLogCompactLimits(id metrics) {
    Class cls = object_getClass(metrics);
    const char *names[] = { "maximumCompactSize", "maximumLeadingTrailingViewSize", "minimumCompactSize",
                            "compactConcentricAreaSize", "maximumHorizontalMinimalViewSize" };
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        SEL sel = sel_registerName(names[i]);
        Method method = class_getInstanceMethod(cls, sel);
        if (!method || strcmp(method_getTypeEncoding(method) ?: "", "{CGSize=dd}16@0:8") != 0) {
            DNTLog("geometry: %{public}s missing or not a CGSize getter", names[i]);
            continue;
        }
        CGSize size = ((CGSize (*)(id, SEL))objc_msgSend)(metrics, sel);
        uint32_t words[20] = { 0 };
        BOOL read = i < 2 && DNTRead(DNTStrip((const void *)method_getImplementation(method)), words, sizeof(words));
        NSMutableString *hex = [NSMutableString string];
        for (int w = 0; read && w < 20; w++) [hex appendFormat:@"%s0x%08x", w ? ", " : "", words[w]];
        DNTLog("geometry: %{public}s %{public}.3f x %{public}.3f%{public}s%{public}@", names[i], size.width,
               size.height, read ? "; words " : "", hex);
    }
    SEL legible = sel_registerName("compactLegibleAreaInsets");
    if ([metrics respondsToSelector:legible]) {
        NSDirectionalEdgeInsets insets = ((NSDirectionalEdgeInsets (*)(id, SEL))objc_msgSend)(metrics, legible);
        DNTLog("geometry: compactLegibleAreaInsets %{public}.3f %{public}.3f %{public}.3f %{public}.3f", insets.top,
               insets.leading, insets.bottom, insets.trailing);
    }
}

static CGSize DNTSensorRegionSize(__unsafe_unretained id object, SEL _cmd) {
    CGSize size = sSensorRegionSize(object, _cmd);
    if (!DNTLatchIsYes()) return size;
    if (!atomic_exchange(&sLoggedSize, true)) {
        DNTLog("geometry: sensorRegionSize %{public}.3f x %{public}.3f -> notch", size.width, size.height);
        id metrics = object;
        dispatch_async(dispatch_get_main_queue(), ^{ DNTLogCompactLimits(metrics); });
    }
    return CGSizeMake(DNTNotchWidth, DNTNotchHeight);
}

static NSDirectionalEdgeInsets DNTMinimumScreenEdgeInsets(__unsafe_unretained id object, SEL _cmd) {
    NSDirectionalEdgeInsets insets = sMinimumScreenEdgeInsets(object, _cmd);
    if (!DNTLatchIsYes()) return insets;
    if (!atomic_exchange(&sLoggedInsets, true)) {
        DNTLog("geometry: minimumScreenEdgeInsets.top %{public}.3f -> 0", insets.top);
    }
    insets.top = 0;
    return insets;
}

static BOOL DNTHookGetter(Class cls, Method method, IMP verified, IMP replacement, const char *name) {
    IMP reported = NULL;
    MSHookMessageEx(cls, method_getName(method), replacement, &reported);
    if (DNTStrip((const void *)reported) != DNTStrip((const void *)verified)) {
        DNTLogError("hooks: %{public}s original differs from the verified implementation", name);
        return NO;
    }
    return YES;
}

BOOL DNTInstallGeometryHooks(const DNTTargets *targets) {
    sSensorRegionSize = (DNTSizeIMP)targets->sensorRegionSizeIMP;
    sMinimumScreenEdgeInsets = (DNTInsetsIMP)targets->minimumScreenEdgeInsetsIMP;
    // Stop at the first mismatch.
    return DNTHookGetter(targets->metricsClass, targets->sensorRegionSize, targets->sensorRegionSizeIMP,
                         (IMP)DNTSensorRegionSize, "sensorRegionSize") &&
           DNTHookGetter(targets->metricsClass, targets->minimumScreenEdgeInsets, targets->minimumScreenEdgeInsetsIMP,
                         (IMP)DNTMinimumScreenEdgeInsets, "minimumScreenEdgeInsets");
}

BOOL DNTNotchMatches(const char **reason) {
    @try {
        UIScreen *screen = UIScreen.mainScreen;
        SEL exclusionSelector = sel_registerName("_exclusionArea");
        if (!screen || ![screen respondsToSelector:exclusionSelector]) {
            *reason = "UIScreen has no _exclusionArea";
            return NO;
        }
        id shape = ((id (*)(id, SEL))objc_msgSend)(screen, exclusionSelector);
        Class rectShape = objc_getClass("UISDisplaySingleRectShape");
        SEL rectSelector = sel_registerName("rect");
        if (!shape || !rectShape || ![shape isKindOfClass:rectShape] || ![shape respondsToSelector:rectSelector]) {
            *reason = "exclusion area is not a UISDisplaySingleRectShape";
            return NO;
        }
        CGRect rect = ((CGRect (*)(id, SEL))objc_msgSend)(shape, rectSelector);
        if (!DNTRectIsNotch(rect.origin.x, rect.origin.y, rect.size.width, rect.size.height)) {
            DNTLogError("latch: exclusion rect {{%{public}.3f, %{public}.3f}, {%{public}.3f, %{public}.3f}}",
                        rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
            *reason = "exclusion rect is not the measured notch";
            return NO;
        }
        return YES;
    } @catch (__unused id exception) {
        *reason = "exception while reading the exclusion area";
        return NO;
    }
}
