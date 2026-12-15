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
static DNTSizeIMP sMaximumCompactSize, sMaximumLeadingTrailingViewSize;
static SEL sSensorSelector, sMaximumSelector;
static atomic_bool sLoggedSize, sLoggedInsets, sLoggedMaximum;

static CGSize DNTSensorRegionSize(__unsafe_unretained id object, SEL _cmd) {
    CGSize size = sSensorRegionSize(object, _cmd);
    if (!DNTLatchIsYes()) return size;
    if (!atomic_exchange(&sLoggedSize, true)) {
        DNTLog("geometry: sensorRegionSize %{public}.3f x %{public}.3f -> notch", size.width, size.height);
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

// 0.3.7 (RESEARCH.md §8.43, hypothesis until test 30): the compact maximum does not follow the sensor (316.67 pt
// with the notch), and each side gets half of what the sensor leaves. The notch is 36.33 pt wider than the
// native sensor, so each side lost 18.17 pt and the charging alert's "NN%" did not fit. The maximum grows by
// exactly that difference, which gives each side its native room back. Islands whose content needs less
// (timers, music) do not change.
static CGSize DNTMaximumCompactSize(__unsafe_unretained id object, SEL _cmd) {
    CGSize size = sMaximumCompactSize(object, _cmd);
    if (!DNTLatchIsYes()) return size;
    CGFloat extra = DNTNotchWidth - sSensorRegionSize(object, sSensorSelector).width;  // the native sensor width
    if (extra <= 0) return size;
    if (!atomic_exchange(&sLoggedMaximum, true)) {
        DNTLog("geometry: maximumCompactSize %{public}.3f -> %{public}.3f (notch %{public}.3f wider than the sensor)",
               size.width, size.width + extra, extra);
    }
    size.width += extra;
    return size;
}

// Whether the native getter reads maximumCompactSize through the message (hooked above) or not, each side
// gets (maximum - sensor) / 2 with the adjusted values, never less than native.
static CGSize DNTMaximumLeadingTrailingViewSize(__unsafe_unretained id object, SEL _cmd) {
    CGSize size = sMaximumLeadingTrailingViewSize(object, _cmd);
    if (!DNTLatchIsYes()) return size;
    CGFloat maximum = ((CGSize (*)(id, SEL))objc_msgSend)(object, sMaximumSelector).width;
    CGFloat sensor = ((CGSize (*)(id, SEL))objc_msgSend)(object, sSensorSelector).width;
    size.width = fmax(size.width, (maximum - sensor) / 2);
    return size;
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
    sSensorSelector = method_getName(targets->sensorRegionSize);
    sMinimumScreenEdgeInsets = (DNTInsetsIMP)targets->minimumScreenEdgeInsetsIMP;
    sMaximumCompactSize = (DNTSizeIMP)targets->maximumCompactSizeIMP;
    sMaximumLeadingTrailingViewSize = (DNTSizeIMP)targets->maximumLeadingTrailingViewSizeIMP;
    // Stop at the first mismatch.
    if (!DNTHookGetter(targets->metricsClass, targets->sensorRegionSize, targets->sensorRegionSizeIMP,
                       (IMP)DNTSensorRegionSize, "sensorRegionSize") ||
        !DNTHookGetter(targets->metricsClass, targets->minimumScreenEdgeInsets, targets->minimumScreenEdgeInsetsIMP,
                       (IMP)DNTMinimumScreenEdgeInsets, "minimumScreenEdgeInsets")) {
        return NO;
    }
    if (!targets->maximumCompactSize) return YES;  // optional; DNTResolveTargets logged why
    sMaximumSelector = method_getName(targets->maximumCompactSize);
    return DNTHookGetter(targets->metricsClass, targets->maximumCompactSize, targets->maximumCompactSizeIMP,
                         (IMP)DNTMaximumCompactSize, "maximumCompactSize") &&
           DNTHookGetter(targets->metricsClass, targets->maximumLeadingTrailingViewSize,
                         targets->maximumLeadingTrailingViewSizeIMP, (IMP)DNTMaximumLeadingTrailingViewSize,
                         "maximumLeadingTrailingViewSize");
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
