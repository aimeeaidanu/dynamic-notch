#import "DNTShape.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import "DNTMetricsLog.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// The visible island is not drawn inside the container's own subview tree: SBSystemApertureViewController
// re-parents each container's background views into its shared _containerBackgroundParent and
// _containerSubBackgroundParent (test 9, RESEARCH.md §8.22). So the shape is applied to the layer trees
// of the container's background ivars, wherever they are parented. _contentView (element content) is
// never touched.
typedef void (*DNTLayoutIMP)(__unsafe_unretained UIView *, SEL);

enum { DNTLayerMaxDepth = 5, DNTFrameLogSlots = 24, DNTDumpMaxLines = 48 };

static const char *const kDNTBackgroundIvars[] = {
    "_backgroundGroupingView", "_subBackgroundGroupingView", "_blobEnablingBlackFillView", "_gainMapView",
    "_contentClippingView", "_darkBkgKeyLineView", "_lightBkgKeyLineView", "_shadowView",
};
enum { DNTBackgroundIvarCount = sizeof(kDNTBackgroundIvars) / sizeof(kDNTBackgroundIvars[0]) };

// A top edge within this distance of the screen edge counts as attached: Apple's touch-down squish
// insets the island by 4 pt (test 9), and the corners should not flip during it.
static const CGFloat kDNTAttachedTop = 5.0;

static DNTLayoutIMP sOriginalLayout;
static Ivar sContentViewIvar;
static Ivar sBackgroundIvars[DNTBackgroundIvarCount];
static CGSize sLoggedSizes[DNTFrameLogSlots];
static int sLoggedSizeCount;
static BOOL sDumped;
static int sDumpLines;

static const CACornerMask kDNTAllCorners =
    kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
static const CACornerMask kDNTBottomCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

// Every rounded layer (and rounded mask layer) of a background view; stops at the element content.
static void DNTApplyCorners(CALayer *layer, CALayer *content, CACornerMask mask, int depth) {
    if (!layer || layer == content || depth > DNTLayerMaxDepth) return;
    if (layer.cornerRadius > 0 && layer.maskedCorners != mask) layer.maskedCorners = mask;
    DNTApplyCorners(layer.mask, content, mask, depth + 1);
    for (CALayer *sublayer in layer.sublayers) DNTApplyCorners(sublayer, content, mask, depth + 1);
}

// One-time description of the background layers, in case a layer draws the silhouette another way.
static void DNTDumpLayer(CALayer *layer, CALayer *content, int depth, const char *role) {
    if (!layer || layer == content || depth > 3 || sDumpLines >= DNTDumpMaxLines) return;
    sDumpLines++;
    NSString *filters = layer.filters.count ? [layer.filters componentsJoinedByString:@" "] : @"";
    DNTLog("shape: layer %{public}.*s%{public}s%{public}s %{public}.1fx%{public}.1f r %{public}.3f %{public}s mc %{public}lu "
           "clip %{public}d mask %{public}s shadow %{public}.2f%{public}s filters %{public}.160s",
           depth * 2, "          ", role, NSStringFromClass([layer class]).UTF8String, layer.bounds.size.width,
           layer.bounds.size.height, layer.cornerRadius, layer.cornerCurve.UTF8String,
           (unsigned long)layer.maskedCorners, layer.masksToBounds,
           layer.mask ? NSStringFromClass([layer.mask class]).UTF8String : "-", layer.shadowOpacity,
           layer.shadowPath ? " path" : "", filters.UTF8String);
    DNTDumpLayer(layer.mask, content, depth + 1, "(mask) ");
    for (CALayer *sublayer in layer.sublayers) DNTDumpLayer(sublayer, content, depth + 1, "");
}

static void DNTDumpBackground(UIView *container, CALayer *content) {
    sDumped = YES;
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = sBackgroundIvars[i] ? object_getIvar(container, sBackgroundIvars[i]) : nil;
        if (![view isKindOfClass:[UIView class]]) continue;
        UIView *parent = view.superview;
        DNTLog("shape: %{public}s %{public}s in %{public}s (in container: %{public}d, parent filters %{public}.160s)",
               kDNTBackgroundIvars[i], NSStringFromClass([view class]).UTF8String,
               parent ? NSStringFromClass([parent class]).UTF8String : "-", [view isDescendantOfView:container],
               parent.layer.filters.count ? [parent.layer.filters componentsJoinedByString:@" "].UTF8String : "");
        DNTDumpLayer(view.layer, content, 1, "");
    }
}

// Main thread (layoutSubviews). Each distinct container size once, up to DNTFrameLogSlots.
static void DNTLogFrame(CGRect frame, CGFloat radius) {
    CGSize size = CGSizeMake(round(frame.size.width * 2) / 2, round(frame.size.height * 2) / 2);
    for (int i = 0; i < sLoggedSizeCount; i++) {
        if (CGSizeEqualToSize(sLoggedSizes[i], size)) return;
    }
    if (sLoggedSizeCount >= DNTFrameLogSlots) return;
    sLoggedSizes[sLoggedSizeCount++] = size;
    DNTLog("shape: island {{%{public}.3f, %{public}.3f}, {%{public}.3f, %{public}.3f}} corner radius %{public}.3f",
           frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, radius);
}

static void DNTContainerLayout(__unsafe_unretained UIView *container, SEL _cmd) {
    sOriginalLayout(container, _cmd);
    if (!DNTLatchIsYes() || !container.window) return;
    DNTLogLayoutMetricsOnce();
    UIScreen *screen = container.window.screen;
    if (!screen) return;
    CGRect frame = [container convertRect:container.bounds toCoordinateSpace:screen.coordinateSpace];
    DNTLogFrame(frame, container.layer.cornerRadius);
    UIView *contentView = object_getIvar(container, sContentViewIvar);
    CALayer *content = [contentView isKindOfClass:[UIView class]] ? contentView.layer : nil;
    // Attached to the top edge over the notch: not the detached minimal island in the ear.
    CGFloat notchX = CGRectGetMidX(screen.bounds);
    BOOL attached = CGRectGetMinY(frame) <= kDNTAttachedTop && CGRectGetMinX(frame) < notchX &&
                    CGRectGetMaxX(frame) > notchX;
    CACornerMask mask = attached ? kDNTBottomCorners : kDNTAllCorners;
    DNTApplyCorners(container.layer, content, mask, 0);
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = sBackgroundIvars[i] ? object_getIvar(container, sBackgroundIvars[i]) : nil;
        if ([view isKindOfClass:[UIView class]]) DNTApplyCorners(view.layer, content, mask, 0);
    }
    if (attached && !sDumped && frame.size.width > 200) DNTDumpBackground(container, content);
}

static Ivar DNTObjectIvar(Class cls, const char *name) {
    Ivar ivar = class_getInstanceVariable(cls, name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return type && type[0] == '@' ? ivar : NULL;
}

void DNTInstallShapeHook(uintptr_t springBoardBase) {
    Class cls = objc_getClass("SBSystemApertureContainerView");
    SEL sel = @selector(layoutSubviews);
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = cls ? class_copyMethodList(cls, &count) : NULL;  // own method, not UIView's
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    Ivar contentIvar = cls ? DNTObjectIvar(cls, "_contentView") : NULL;
    Ivar groupingIvar = cls ? DNTObjectIvar(cls, "_backgroundGroupingView") : NULL;
    Dl_info info;
    IMP imp = method ? method_getImplementation(method) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), "v16@0:8") != 0 || !contentIvar || !groupingIvar ||
        !imp || !dladdr((const void *)imp, &info) || (uintptr_t)info.dli_fbase != springBoardBase) {
        DNTLogError("shape: SBSystemApertureContainerView layout or ivars not as expected; native shape");
        return;
    }
    sContentViewIvar = contentIvar;
    int found = 0;
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        sBackgroundIvars[i] = DNTObjectIvar(cls, kDNTBackgroundIvars[i]);
        found += sBackgroundIvars[i] != NULL;
    }
    MSHookMessageEx(cls, sel, (IMP)DNTContainerLayout, (IMP *)&sOriginalLayout);
    if (!sOriginalLayout) {
        DNTLogError("shape: hook not installed; native shape");
        return;
    }
    DNTLog("shape: notch corners installed (%d of %d background views)", found, DNTBackgroundIvarCount);
}
