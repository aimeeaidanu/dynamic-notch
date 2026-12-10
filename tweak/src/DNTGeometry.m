#import "DNTGeometry.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <stdatomic.h>
#import <substrate.h>

typedef CGSize (*DNTSizeIMP)(__unsafe_unretained id, SEL);
typedef NSDirectionalEdgeInsets (*DNTInsetsIMP)(__unsafe_unretained id, SEL);

// The verified implementations (signed, from method_getImplementation), stored before hooking.
static DNTSizeIMP sSensorRegionSize;
static DNTInsetsIMP sMinimumScreenEdgeInsets;
static atomic_bool sLoggedSize, sLoggedInsets;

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

static BOOL DNTHookGetter(Class cls, Method method, IMP replacement, const char *name) {
    IMP verified = method_getImplementation(method);
    IMP reported = NULL;
    MSHookMessageEx(cls, method_getName(method), replacement, &reported);
    if (DNTStrip((const void *)reported) != DNTStrip((const void *)verified)) {
        DNTLogError("hooks: %{public}s original differs from the verified implementation", name);
        return NO;
    }
    return YES;
}

BOOL DNTInstallGeometryHooks(const DNTTargets *targets) {
    sSensorRegionSize = (DNTSizeIMP)method_getImplementation(targets->sensorRegionSize);
    sMinimumScreenEdgeInsets = (DNTInsetsIMP)method_getImplementation(targets->minimumScreenEdgeInsets);
    BOOL sizeOK = DNTHookGetter(targets->metricsClass, targets->sensorRegionSize, (IMP)DNTSensorRegionSize,
                                "sensorRegionSize");
    BOOL insetsOK = DNTHookGetter(targets->metricsClass, targets->minimumScreenEdgeInsets,
                                  (IMP)DNTMinimumScreenEdgeInsets, "minimumScreenEdgeInsets");
    return sizeOK && insetsOK;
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
