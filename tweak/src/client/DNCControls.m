#import "DNCControls.h"
#import "../DNTLog.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <substrate.h>

typedef void (*DNCVoidIMP)(__unsafe_unretained UIView *, SEL);

static DNCVoidIMP sOriginalLayout;
static Class sButtonClass;
static BOOL sMissLogged;
static int sSizeLogs;
static CGSize sLastLogged;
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

// Circular layers (0.2.5, RESEARCH.md §8.26). A button's round background has a radius set for its native
// 48 pt size; after the fit it must follow the button's current size in both directions. A layer is
// recognised once, while the button has a valid size (both sides ≥ 20 pt), by a radius of at least
// 45 % of its shorter side (native: 50 %; diamond: more). From then on its radius is half its current
// shorter side on every layout, so a collapse transient never leaves it square.
static NSHashTable<CALayer *> *sCircles;
static const CGFloat kDNCValidSide = 20.0;

static void DNCRoundCircles(CALayer *layer, BOOL classify, int depth) {
    if (!layer || depth > 4) return;
    CGFloat half = MIN(CGRectGetWidth(layer.bounds), CGRectGetHeight(layer.bounds)) / 2;
    if (classify && half * 2 >= kDNCValidSide && layer.cornerRadius >= 0.9 * half) [sCircles addObject:layer];
    if ([sCircles containsObject:layer] && fabs(layer.cornerRadius - half) > 0.01) layer.cornerRadius = half;
    for (CALayer *sublayer in layer.sublayers) DNCRoundCircles(sublayer, classify, depth + 1);
}

static void DNCRound(UIView *button) {
    CGSize size = button.bounds.size;
    DNCRoundCircles(button.layer, MIN(size.width, size.height) >= kDNCValidSide, 0);
}

static BOOL DNCHasPins(UIView *button, UIView *superview) {
    for (NSLayoutConstraint *c in superview.constraints) {
        if (c.active && DNCIsPin(c, button, superview, NSLayoutAttributeTop)) return YES;
    }
    return NO;
}

static void DNCButtonLayout(__unsafe_unretained UIView *button, SEL _cmd) {
    sOriginalLayout(button, _cmd);
    if (!button.window || ![button isKindOfClass:sButtonClass]) return;
    DNCRound(button);
    UIView *button_ = button, *superview = button.superview;
    BOOL fit = superview && DNCHasPins(button, superview);
    // Next turn: constraints are not changed during a layout pass, and a background view that sets
    // its own radius in its own layout pass has run by then.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (fit && button_.superview == superview && button_.window) DNCFitButtons(superview);
        DNCRound(button_);
        CGSize size = button_.bounds.size;
        // Each new valid size once (up to 12): repeated expansions after collapses, for test 14.
        if (!fit && button_.window && sSizeLogs < 12 && MIN(size.width, size.height) >= kDNCValidSide &&
            !CGSizeEqualToSize(size, sLastLogged)) {
            sSizeLogs++;
            sLastLogged = size;
            CGRect frame = [button_ convertRect:button_.bounds toView:nil];
            DNTLog("controls: button {{%{public}.2f, %{public}.2f}, {%{public}.2f, %{public}.2f}} radius %{public}.2f, "
                   "%{public}lu circular layers", frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                   button_.layer.cornerRadius, (unsigned long)sCircles.count);
        }
    });
}

void DNCInstallControlsHook(void) {
    sButtonClass = objc_getClass("SBUISystemApertureButton");
    sCircles = [NSHashTable weakObjectsHashTable];
    SEL sel = @selector(layoutSubviews);
    Method method = sButtonClass ? class_getInstanceMethod(sButtonClass, sel) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), "v16@0:8") != 0) {
        DNTLogError("controls: SBUISystemApertureButton not as expected; native timer controls");
        return;
    }
    MSHookMessageEx(sButtonClass, sel, (IMP)DNCButtonLayout, (IMP *)&sOriginalLayout);
    if (!sOriginalLayout) {
        DNTLogError("controls: hook not installed; native timer controls");
        return;
    }
    DNTLog("controls: timer button fit installed (layoutSubviews)");
}
