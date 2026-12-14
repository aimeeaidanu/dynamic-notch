#import "DNCControls.h"
#import "../DNTLog.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <substrate.h>

typedef void (*DNCVoidIMP)(__unsafe_unretained UIView *, SEL);

static DNCVoidIMP sOriginalDidMoveToWindow;
static Class sButtonClass;
static BOOL sMissLogged;
static const CGFloat kDNCPin = 17.0;  // Apple's top and bottom inset (test 7 log)

static BOOL DNCNear(CGFloat a, CGFloat b) {
    return fabs(a - b) < 0.01;
}

// `button.attribute == superview.attribute ± 17` in either order, with the sign that pins it inside.
static BOOL DNCIsPin(NSLayoutConstraint *c, UIView *button, UIView *superview, NSLayoutAttribute attribute) {
    if (c.relation != NSLayoutRelationEqual || c.firstAttribute != attribute || c.secondAttribute != attribute ||
        c.multiplier != 1) {
        return NO;
    }
    CGFloat inward = attribute == NSLayoutAttributeTop ? kDNCPin : -kDNCPin;
    if (c.firstItem == button && c.secondItem == superview) return DNCNear(c.constant, inward);
    if (c.firstItem == superview && c.secondItem == button) return DNCNear(c.constant, -inward);
    return NO;
}

static void DNCFitButtons(UIView *superview) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *view in superview.subviews) {
        if ([view isKindOfClass:sButtonClass]) [buttons addObject:view];
    }
    if (buttons.count == 0) return;
    NSMutableArray<NSLayoutConstraint *> *pins = [NSMutableArray array];
    for (UIView *button in buttons) {
        NSLayoutConstraint *top = nil, *bottom = nil;
        for (NSLayoutConstraint *c in superview.constraints) {
            if (!c.active) continue;
            if (DNCIsPin(c, button, superview, NSLayoutAttributeTop)) top = c;
            if (DNCIsPin(c, button, superview, NSLayoutAttributeBottom)) bottom = c;
        }
        if (!top || !bottom) {  // already fitted, or not the timer layout: leave it native
            if (pins.count == 0 && !sMissLogged) {
                sMissLogged = YES;
                DNTLog("controls: no 17 pt pins beside a timer button (already fitted or another layout)");
            }
            return;
        }
        [pins addObject:top];
        [pins addObject:bottom];
    }
    NSMutableArray<NSLayoutConstraint *> *fit = [NSMutableArray array];
    for (UIView *button in buttons) {
        [fit addObject:[button.centerYAnchor constraintEqualToAnchor:superview.centerYAnchor]];
        NSLayoutConstraint *preferred = [button.heightAnchor constraintEqualToAnchor:superview.heightAnchor
                                                                            constant:-2 * kDNCPin];
        preferred.priority = UILayoutPriorityDefaultHigh;  // Apple's size whenever it fits
        NSLayoutConstraint *ceiling = [button.heightAnchor constraintLessThanOrEqualToAnchor:superview.heightAnchor
                                                                                   constant:-2 * kDNCPin];
        ceiling.priority = UILayoutPriorityRequired - 1;
        [fit addObject:preferred];
        [fit addObject:ceiling];
    }
    @try {
        [NSLayoutConstraint deactivateConstraints:pins];
        [NSLayoutConstraint activateConstraints:fit];
    } @catch (__unused id exception) {
        DNTLogError("controls: constraint update failed; restoring native pins");
        [NSLayoutConstraint deactivateConstraints:fit];
        [NSLayoutConstraint activateConstraints:pins];
        return;
    }
    DNTLog("controls: %{public}lu timer buttons may shrink to fit beside the notch", (unsigned long)buttons.count);
}

static void DNCButtonDidMoveToWindow(__unsafe_unretained UIView *button, SEL _cmd) {
    sOriginalDidMoveToWindow(button, _cmd);
    if (!button.window || ![button isKindOfClass:sButtonClass]) return;
    UIView *button_ = button;
    // After Apple's setup in this run-loop turn has installed the constraints.
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *superview = button_.superview;
        if (superview && button_.window) DNCFitButtons(superview);
    });
}

void DNCInstallControlsHook(void) {
    sButtonClass = objc_getClass("SBUISystemApertureButton");
    SEL sel = @selector(didMoveToWindow);
    Method method = sButtonClass ? class_getInstanceMethod(sButtonClass, sel) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), "v16@0:8") != 0) {
        DNTLogError("controls: SBUISystemApertureButton not as expected; native timer controls");
        return;
    }
    MSHookMessageEx(sButtonClass, sel, (IMP)DNCButtonDidMoveToWindow, (IMP *)&sOriginalDidMoveToWindow);
    if (!sOriginalDidMoveToWindow) {
        DNTLogError("controls: hook not installed; native timer controls");
        return;
    }
    DNTLog("controls: timer button fit installed");
}
