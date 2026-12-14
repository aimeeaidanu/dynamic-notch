// DNSStatusBar.m: the notch status bar makes room for the compact island (0.2.7, RESEARCH.md §8.28).
// Every app (and SpringBoard) lays out its own status bar with UIKit's notch provider
// (_UIStatusBarVisualProvider_Split), whose cutout guide is fixed at the notch. SpringBoard publishes
// the island's span (DNTIsland); here the cutout guide's width and centre constraints follow it, so
// Apple's own regions move the time and the status icons aside. Nothing is drawn or hidden.
//
// Gate: an .app process on the exact device with no DynamicPen* image; outside SpringBoard,
// SpringBoard's published state must already be active (so the kill switch, the crash guard and a stock
// launch all keep apps native); in SpringBoard, the arm file. Only an active state changes constraints.
#import "../DNTEnvironment.h"
#import "../DNTIslandRules.h"
#import "../DNTLog.h"
#import "../DNTRules.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <notify.h>
#import <objc/runtime.h>
#import <substrate.h>

static const char kDNSUIKitCorePath[] = "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore";

@protocol DNSSplitProvider
- (id)cutoutLayoutGuide;
@end

typedef id (*DNSSetupIMP)(__unsafe_unretained id, SEL, __unsafe_unretained UIView *);

static DNSSetupIMP sOriginalSetup;
static Class sDynamicSplit;                                      // has its own island avoidance: left alone
static NSHashTable *sProviders;                                  // weak
static NSMapTable<NSLayoutConstraint *, NSNumber *> *sNative;    // weak constraint → Apple's constant
static uint64_t sState;
static BOOL sShapeLogged, sAppliedLogged;

#pragma mark - Cutout

static const char *DNSAttributeName(NSLayoutAttribute attribute) {
    switch (attribute) {
        case NSLayoutAttributeLeft: return "left";
        case NSLayoutAttributeRight: return "right";
        case NSLayoutAttributeTop: return "top";
        case NSLayoutAttributeBottom: return "bottom";
        case NSLayoutAttributeLeading: return "leading";
        case NSLayoutAttributeTrailing: return "trailing";
        case NSLayoutAttributeWidth: return "width";
        case NSLayoutAttributeHeight: return "height";
        case NSLayoutAttributeCenterX: return "centerX";
        case NSLayoutAttributeCenterY: return "centerY";
        case NSLayoutAttributeNotAnAttribute: return "none";
        default: return "other";
    }
}

// Once per process, when the guide is not constrained as expected: every constraint on it, for RESEARCH.
static void DNSLogShape(UIView *view, id guide) {
    if (sShapeLogged) return;
    sShapeLogged = YES;
    DNTLogError("statusbar: cutout guide constraints not as expected; this status bar stays native");
    int n = 0;
    for (NSLayoutConstraint *c in view.constraints) {
        if (c.firstItem != guide && c.secondItem != guide) continue;
        if (++n > 12) break;
        DNTLog("statusbar: %{public}s.%{public}s %{public}d %{public}s.%{public}s × %{public}.3f + %{public}.3f "
               "priority %{public}.0f%{public}s",
               c.firstItem == guide ? "guide" : object_getClassName(c.firstItem), DNSAttributeName(c.firstAttribute),
               (int)c.relation, c.secondItem == guide ? "guide" : c.secondItem ? object_getClassName(c.secondItem) : "-",
               DNSAttributeName(c.secondAttribute), c.multiplier, c.constant, c.priority, c.active ? "" : " (inactive)");
    }
}

static NSNumber *DNSNativeConstant(NSLayoutConstraint *c) {
    NSNumber *value = [sNative objectForKey:c];
    if (!value) {
        value = @(c.constant);
        [sNative setObject:value forKey:c];
    }
    return value;
}

// Sets the provider's cutout for the current state: the island's span, or Apple's own cutout.
static void DNSApply(id provider, BOOL animated) {
    id guide = [(id<DNSSplitProvider>)provider cutoutLayoutGuide];
    if (![guide isKindOfClass:[UILayoutGuide class]]) return;
    UIView *view = ((UILayoutGuide *)guide).owningView;
    if (!view) return;
    NSLayoutConstraint *width = nil, *center = nil;
    int widths = 0, centers = 0;
    for (NSLayoutConstraint *c in view.constraints) {
        if (!c.active || c.firstItem != guide || c.relation != NSLayoutRelationEqual || c.multiplier != 1) continue;
        if (c.firstAttribute == NSLayoutAttributeWidth && !c.secondItem) {
            width = c;
            widths++;
        } else if (c.firstAttribute == NSLayoutAttributeCenterX && c.secondAttribute == NSLayoutAttributeCenterX &&
                   c.secondItem) {
            center = c;
            centers++;
        }
    }
    if (widths != 1 || centers > 1) {
        DNSLogShape(view, guide);
        return;
    }
    CGFloat screenWidth = UIScreen.mainScreen.bounds.size.width;
    DNTCutout native = { DNSNativeConstant(width).doubleValue, center ? DNSNativeConstant(center).doubleValue : 0 };
    DNTIslandSpan span;
    BOOL hasSpan = DNTIslandDecode(sState, &span);
    // The physical notch is centred on the screen (exclusion area 114.333–275.667 of 390, RESEARCH §2).
    DNTCutout target = DNTIslandCutout(&native, screenWidth / 2, DNTNotchWidth, screenWidth, center != nil,
                                       hasSpan ? &span : NULL);
    if (fabs(width.constant - target.width) < 0.01 && (!center || fabs(center.constant - target.offset) < 0.01)) return;
    width.constant = target.width;
    if (center) center.constant = target.offset;
    if (!sAppliedLogged && hasSpan) {
        sAppliedLogged = YES;
        DNTLog("statusbar: %{public}s cutout %{public}.2f → %{public}.2f wide, centre %{public}s %{public}.2f → %{public}.2f "
               "(guide was x %{public}.2f, %{public}.2f wide)",
               object_getClassName(provider), native.width, target.width, center ? "offset" : "fixed", native.offset,
               target.offset, CGRectGetMinX(((UILayoutGuide *)guide).layoutFrame),
               CGRectGetWidth(((UILayoutGuide *)guide).layoutFrame));
    }
    if (!animated || !view.window) return;  // the next layout pass picks the constants up
    // The island's own resize is a spring of about this length; the regions follow it.
    [UIView animateWithDuration:0.45
                          delay:0
         usingSpringWithDamping:1
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         [view layoutIfNeeded];
                     }
                     completion:nil];
}

static id DNSSetup(__unsafe_unretained id provider, SEL _cmd, __unsafe_unretained UIView *container) {
    id result = sOriginalSetup(provider, _cmd, container);
    if (sDynamicSplit && [provider isKindOfClass:sDynamicSplit]) return result;
    [sProviders addObject:provider];
    DNSApply(provider, NO);
    return result;
}

static void DNSStateChanged(int token) {
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) state = 0;  // unreadable: native
    if (state == sState) return;
    sState = state;
    for (id provider in sProviders.allObjects) DNSApply(provider, YES);
}

#pragma mark - Gate and hook

static BOOL DNSPeninsulaLoaded(void) {
    DNTLoadedScan scan = { 0, 0, 0 };
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (path) DNTScanLoadedImage(&scan, path);
    }
    return scan.sawPeninsula;
}

// -[_UIStatusBarVisualProvider_Split setupInContainerView:], its own method, in UIKitCore, with the
// cutout guide getter; else NULL (logged).
static Method DNSResolveSetup(Class split) {
    SEL sel = @selector(setupInContainerView:);
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = split ? class_copyMethodList(split, &count) : NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    Method guide = split ? class_getInstanceMethod(split, @selector(cutoutLayoutGuide)) : NULL;
    IMP imp = method ? method_getImplementation(method) : NULL;
    Dl_info info;
    if (!method || strcmp(method_getTypeEncoding(method), "@24@0:8@16") != 0 || !guide ||
        strcmp(method_getTypeEncoding(guide), "@16@0:8") != 0 || !imp || !dladdr((const void *)imp, &info) ||
        !info.dli_fname || strcmp(info.dli_fname, kDNSUIKitCorePath) != 0) {
        DNTLogError("statusbar: notch provider setup or cutout guide not as expected; status bar native");
        return NULL;
    }
    return method;
}

static void DNSStart(void) {
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return;  // not an app: no status bar
    const char *reason = "";
    if (!DNTIsExactDevice(&reason)) {
        DNTLog("statusbar: inert, %{public}s", reason);
        return;
    }
    BOOL springBoard = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    int token;
    if (notify_register_check(DNTIslandNotifyName, &token) != NOTIFY_STATUS_OK) {
        DNTLogError("statusbar: inert, notify registration failed");
        return;
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) state = 0;
    notify_cancel(token);
    // SpringBoard's state is still the previous launch's here: its own dylib clears it right after.
    if (springBoard ? DNTReadArming() != DNTArmingArmed : !DNTIslandIsActive(state)) return;  // stock: silent
    if (DNSPeninsulaLoaded()) {
        DNTLogError("statusbar: refusing, a DynamicPen* image is loaded");
        return;
    }
    Class split = objc_getClass("_UIStatusBarVisualProvider_Split");
    Method setup = DNSResolveSetup(split);
    if (!setup) return;
    sDynamicSplit = objc_getClass("_UIStatusBarVisualProvider_DynamicSplit");
    sProviders = [NSHashTable weakObjectsHashTable];
    sNative = [NSMapTable weakToStrongObjectsMapTable];
    sState = springBoard ? 0 : state;
    MSHookMessageEx(split, method_getName(setup), (IMP)DNSSetup, (IMP *)&sOriginalSetup);
    if (!sOriginalSetup) {
        DNTLogError("statusbar: hook not installed; status bar native");
        return;
    }
    int listen;
    if (notify_register_dispatch(DNTIslandNotifyName, &listen, dispatch_get_main_queue(), ^(int t) {
            DNSStateChanged(t);
        }) != NOTIFY_STATUS_OK) {
        sState = 0;  // the hook stays, but without updates the cutout stays Apple's
        DNTLogError("statusbar: notify listener failed; status bar native");
        return;
    }
    DNTLog("statusbar: ready in %{public}s", springBoard ? "SpringBoard" : "an app");
}

__attribute__((constructor)) static void DNSConstructor(void) {
    @autoreleasepool {
        DNSStart();
    }
}
