#import "DNTShape.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import "DNTMetricsLog.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

typedef void (*DNTLayoutIMP)(__unsafe_unretained UIView *, SEL);

enum { DNTShapeMaxDepth = 4, DNTFrameLogSlots = 24 };

static DNTLayoutIMP sOriginalLayout;
static Ivar sContentViewIvar;
static CGSize sLoggedSizes[DNTFrameLogSlots];
static int sLoggedSizeCount;

static const CACornerMask kDNTAllCorners =
    kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
static const CACornerMask kDNTBottomCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

// Background views only: the walk stops at the element's content view.
static void DNTApplyCorners(UIView *view, UIView *contentView, CACornerMask mask, int depth) {
    if (view == contentView || depth > DNTShapeMaxDepth) return;
    CALayer *layer = view.layer;
    if (layer.cornerRadius > 0 && layer.maskedCorners != mask) layer.maskedCorners = mask;
    for (UIView *child in view.subviews) DNTApplyCorners(child, contentView, mask, depth + 1);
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
    // Flush with the top edge and over the notch: not the detached minimal island in the ear.
    CGFloat notchX = CGRectGetMidX(screen.bounds);
    BOOL notched = frame.origin.y <= 0.5 && CGRectGetMinX(frame) < notchX && CGRectGetMaxX(frame) > notchX;
    CACornerMask mask = notched ? kDNTBottomCorners : kDNTAllCorners;
    DNTApplyCorners(container, contentView, mask, 0);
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
    Ivar ivar = cls ? class_getInstanceVariable(cls, "_contentView") : NULL;
    Dl_info info;
    IMP imp = method ? method_getImplementation(method) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), "v16@0:8") != 0 || !ivar ||
        !ivar_getTypeEncoding(ivar) || ivar_getTypeEncoding(ivar)[0] != '@' || !imp ||
        !dladdr((const void *)imp, &info) || (uintptr_t)info.dli_fbase != springBoardBase) {
        DNTLogError("shape: SBSystemApertureContainerView layout or content view not as expected; native shape");
        return;
    }
    sContentViewIvar = ivar;
    MSHookMessageEx(cls, sel, (IMP)DNTContainerLayout, (IMP *)&sOriginalLayout);
    if (!sOriginalLayout) {
        DNTLogError("shape: hook not installed; native shape");
        return;
    }
    DNTLog("shape: notch corners installed");
}
