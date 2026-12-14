#import "DNTGeometry.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <stdatomic.h>
#import <substrate.h>

typedef CGSize (*DNTSizeIMP)(__unsafe_unretained id, SEL);
typedef NSDirectionalEdgeInsets (*DNTInsetsIMP)(__unsafe_unretained id, SEL);

// The verified implementations (signed, read once in step 5), stored before hooking.
static DNTSizeIMP sSensorRegionSize;
static DNTInsetsIMP sMinimumScreenEdgeInsets;
static DNTSizeIMP sMaximumCompactSize;
static atomic_bool sLoggedSize, sLoggedInsets, sLoggedCompact;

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

static CGSize DNTMaximumCompactSize(__unsafe_unretained id object, SEL _cmd) {
    CGSize size = sMaximumCompactSize(object, _cmd);
    if (!DNTLatchIsYes() || size.width <= DNTCompactMaxWidth) return size;
    if (!atomic_exchange(&sLoggedCompact, true)) {
        DNTLog("geometry: maximumCompactSize width %{public}.3f -> %{public}.3f", size.width, DNTCompactMaxWidth);
    }
    size.width = DNTCompactMaxWidth;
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
    sMinimumScreenEdgeInsets = (DNTInsetsIMP)targets->minimumScreenEdgeInsetsIMP;
    // Stop at the first mismatch.
    return DNTHookGetter(targets->metricsClass, targets->sensorRegionSize, targets->sensorRegionSizeIMP,
                         (IMP)DNTSensorRegionSize, "sensorRegionSize") &&
           DNTHookGetter(targets->metricsClass, targets->minimumScreenEdgeInsets, targets->minimumScreenEdgeInsetsIMP,
                         (IMP)DNTMinimumScreenEdgeInsets, "minimumScreenEdgeInsets");
}

void DNTInstallCompactCapHook(const DNTTargets *targets) {
    Class cls = targets->metricsClass;
    SEL sel = sel_registerName("maximumCompactSize");
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);  // own method only
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    IMP imp = method ? method_getImplementation(method) : NULL;
    Dl_info info;
    if (!imp || strcmp(method_getTypeEncoding(method), "{CGSize=dd}16@0:8") != 0 ||
        !dladdr((const void *)imp, &info) || (uintptr_t)info.dli_fbase != targets->uiServicesBase) {
        DNTLogError("geometry: maximumCompactSize not as expected; native compact width");
        return;
    }
    MSHookMessageEx(cls, sel, (IMP)DNTMaximumCompactSize, (IMP *)&sMaximumCompactSize);
    if (!sMaximumCompactSize) DNTLogError("geometry: maximumCompactSize hook not installed");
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
