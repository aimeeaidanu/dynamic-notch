#import "DNTMetricsLog.h"
#import "DNTLog.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static atomic_bool sLogged;

static BOOL DNTHasGetter(Class cls, SEL sel, const char *encoding) {
    Method method = class_getInstanceMethod(cls, sel);
    return method && strcmp(method_getTypeEncoding(method), encoding) == 0;
}

void DNTLogLayoutMetricsOnce(void) {
    if (atomic_exchange(&sLogged, true)) return;
    Class cls = objc_getClass("SBUISystemApertureLayoutMetrics");
    SEL shared = sel_registerName("sharedInstanceForEmbeddedDisplay");
    if (!cls || !class_getClassMethod(cls, shared)) return;
    id metrics = ((id (*)(Class, SEL))objc_msgSend)(cls, shared);
    if (!metrics) return;

    static const char *const sizes[] = {
        "sensorRegionSize", "minimumMinimalSize", "maximumHorizontalMinimalViewSize", "minimumCompactSize",
        "maximumCompactSize", "maximumLeadingTrailingViewSize", "compactConcentricAreaSize", "minimumExpandedSize",
        "maximumExpandedSize", "expandedConcentricAreaSize", "minimumMicroNoticeSize", "maximumMicroNoticeSize",
    };
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
        SEL sel = sel_registerName(sizes[i]);
        if (!DNTHasGetter(cls, sel, "{CGSize=dd}16@0:8")) continue;
        CGSize s = ((CGSize (*)(id, SEL))objc_msgSend)(metrics, sel);
        DNTLog("metrics: %{public}s = %{public}.3f x %{public}.3f", sizes[i], s.width, s.height);
    }
    static const char *const insets[] = {
        "minimumScreenEdgeInsets", "compactLegibleAreaInsets", "expandedLegibleAreaInsets", "expandedControlsAreaInsets",
    };
    for (size_t i = 0; i < sizeof(insets) / sizeof(insets[0]); i++) {
        SEL sel = sel_registerName(insets[i]);
        if (!DNTHasGetter(cls, sel, "{NSDirectionalEdgeInsets=dddd}16@0:8")) continue;
        NSDirectionalEdgeInsets e = ((NSDirectionalEdgeInsets (*)(id, SEL))objc_msgSend)(metrics, sel);
        DNTLog("metrics: %{public}s = top %{public}.3f leading %{public}.3f bottom %{public}.3f trailing %{public}.3f",
               insets[i], e.top, e.leading, e.bottom, e.trailing);
    }
    static const char *const scalars[] = { "minimumContinuousCornerRadius", "maximumContinuousCornerRadius", "_maximumWidth" };
    for (size_t i = 0; i < sizeof(scalars) / sizeof(scalars[0]); i++) {
        SEL sel = sel_registerName(scalars[i]);
        if (!DNTHasGetter(cls, sel, "d16@0:8")) continue;
        DNTLog("metrics: %{public}s = %{public}.3f", scalars[i], ((double (*)(id, SEL))objc_msgSend)(metrics, sel));
    }
}
