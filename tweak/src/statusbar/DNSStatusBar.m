// DNSStatusBar.m: the notch status bar makes room for the compact island (0.2.7, 0.2.8; RESEARCH.md
// §8.28, §8.29). Every app (and SpringBoard) lays out its own status bar with UIKit's notch provider
// (_UIStatusBarVisualProvider_Split), whose cutout guide is fixed at the notch. SpringBoard publishes
// the island's span (DNTIsland); here the guide's horizontal constraints follow it, so Apple's own
// regions move the time and the status icons aside. Nothing is drawn or hidden.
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

typedef void (*DNSSetGuideIMP)(__unsafe_unretained id, SEL, __unsafe_unretained id);

static DNSSetGuideIMP sOriginalSetGuide;
static Class sDynamicSplit;                                      // has its own island avoidance: left alone
static NSHashTable *sProviders;                                  // weak
static NSMapTable<NSLayoutConstraint *, NSNumber *> *sNative;    // weak constraint → Apple's constant
static uint64_t sState;
static BOOL sShapeLogged, sDumped;

#pragma mark - Diagnostics (once per process)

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

static const char *DNSItemName(id item, id guide) {
    if (!item) return "-";
    return item == guide ? "guide" : object_getClassName(item);
}

static void DNSLogGuideConstraints(UIView *view, id guide) {
    int n = 0;
    for (NSLayoutConstraint *c in view.constraints) {
        if (c.firstItem != guide && c.secondItem != guide) continue;
        if (++n > 12) break;
        DNTLog("statusbar: %{public}s.%{public}s %{public}d %{public}s.%{public}s × %{public}.3f + %{public}.3f "
               "priority %{public}.0f%{public}s",
               DNSItemName(c.firstItem, guide), DNSAttributeName(c.firstAttribute), (int)c.relation,
               DNSItemName(c.secondItem, guide), DNSAttributeName(c.secondAttribute), c.multiplier, c.constant,
               c.priority, c.active ? "" : " (inactive)");
    }
}

static void DNSLogShape(UIView *view, id guide, const char *why) {
    if (sShapeLogged) return;
    sShapeLogged = YES;
    DNTLogError("statusbar: cutout guide %{public}s; this status bar stays native", why);
    DNSLogGuideConstraints(view, guide);
}

// The status bar's views after the first applied span, so the next round sees what UIKit did with the
// narrower regions: class, screen frame, alpha. At most 48 lines, depth 5.
static void DNSDumpViews(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= 48 || depth > 5) return;
    CGRect frame = screen ? [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace] : view.frame;
    (*lines)++;
    DNTLog("statusbar: view %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f "
           "alpha %{public}.2f%{public}s",
           depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
           CGRectGetMaxY(frame), view.alpha, view.hidden ? " hidden" : "");
    for (UIView *sub in view.subviews) DNSDumpViews(sub, screen, depth + 1, lines);
}

static void DNSDump(id provider, UIView *view, id guide) {
    if (sDumped) return;
    sDumped = YES;
    __weak UIView *weakView = view;
    __weak id weakGuide = guide;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strong = weakView;
        id strongGuide = weakGuide;
        if (!strong || !strongGuide) return;
        DNTLog("statusbar: layout after the first span (%{public}s)", object_getClassName(provider));
        DNSLogGuideConstraints(strong, strongGuide);
        int lines = 0;
        DNSDumpViews(strong, strong.window.screen, 0, &lines);
    });
}

#pragma mark - Cutout

static NSNumber *DNSNativeConstant(NSLayoutConstraint *c) {
    NSNumber *value = [sNative objectForKey:c];
    if (!value) {
        value = @(c.constant);
        [sNative setObject:value forKey:c];
    }
    return value;
}

// How a guide edge moves when the constraint's constant grows: +1 if the guide is the first item
// (guide = other + c), −1 if it is the second (other = guide + c).
static CGFloat DNSSign(NSLayoutConstraint *c, id guide) {
    return c.firstItem == guide ? 1 : -1;
}

static BOOL DNSIsPair(NSLayoutConstraint *c, NSLayoutAttribute a, NSLayoutAttribute b) {
    return (c.firstAttribute == a && c.secondAttribute == a) || (c.firstAttribute == b && c.secondAttribute == b);
}

// The guide's horizontal constraints, in one of two shapes: (A) a constant width and at most one
// centre-X; (B) one left/leading and one right/trailing edge constraint. NO if neither (logged once).
typedef struct {
    __unsafe_unretained NSLayoutConstraint *width, *center, *left, *right;
} DNSGuideConstraints;

static BOOL DNSFindConstraints(UIView *view, id guide, DNSGuideConstraints *out) {
    *out = (DNSGuideConstraints){ nil, nil, nil, nil };
    int widths = 0, centers = 0, lefts = 0, rights = 0;
    for (NSLayoutConstraint *c in view.constraints) {
        if (!c.active || (c.firstItem != guide && c.secondItem != guide)) continue;
        if (c.relation != NSLayoutRelationEqual || c.multiplier != 1) continue;
        if (c.firstItem == guide && c.firstAttribute == NSLayoutAttributeWidth && !c.secondItem) {
            out->width = c;
            widths++;
        } else if (!c.firstItem || !c.secondItem) {
            continue;
        } else if (DNSIsPair(c, NSLayoutAttributeCenterX, NSLayoutAttributeCenterX)) {
            out->center = c;
            centers++;
        } else if (DNSIsPair(c, NSLayoutAttributeLeft, NSLayoutAttributeLeading)) {
            out->left = c;
            lefts++;
        } else if (DNSIsPair(c, NSLayoutAttributeRight, NSLayoutAttributeTrailing)) {
            out->right = c;
            rights++;
        }
    }
    BOOL shapeA = widths == 1 && centers <= 1 && lefts == 0 && rights == 0;
    BOOL shapeB = widths == 0 && centers == 0 && lefts == 1 && rights == 1;
    if (shapeB && view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft &&
        (out->left.firstAttribute == NSLayoutAttributeLeading || out->right.firstAttribute == NSLayoutAttributeTrailing)) {
        DNSLogShape(view, guide, "uses leading/trailing in a right-to-left layout");
        return NO;
    }
    if (!shapeA && !shapeB) {
        DNSLogShape(view, guide, "constraints not as expected");
        return NO;
    }
    return YES;
}

// Sets the provider's cutout for the current state: the island's span, or Apple's own cutout.
static void DNSApply(id provider, BOOL animated) {
    id guide = [(id<DNSSplitProvider>)provider cutoutLayoutGuide];
    if (![guide isKindOfClass:[UILayoutGuide class]]) return;
    UIView *view = ((UILayoutGuide *)guide).owningView;
    DNSGuideConstraints k;
    if (!view || !DNSFindConstraints(view, guide, &k)) return;
    CGRect frame = ((UILayoutGuide *)guide).layoutFrame;
    if (CGRectGetWidth(frame) <= 0) {
        [view layoutIfNeeded];
        frame = ((UILayoutGuide *)guide).layoutFrame;
        if (CGRectGetWidth(frame) <= 0) return;  // not laid out yet: the next state change applies
    }
    UIScreen *screen = view.window.screen ?: UIScreen.mainScreen;
    CGFloat dx = 0;  // owning view → screen (the status bar spans the screen from x = 0 when detached)
    if (view.window) dx = CGRectGetMinX([view convertRect:frame toCoordinateSpace:screen.coordinateSpace]) - CGRectGetMinX(frame);
    // Apple's cutout: the current frame without our current offsets.
    CGFloat dLeft, dRight;
    if (k.width) {
        CGFloat dCenter = k.center ? DNSSign(k.center, guide) * (k.center.constant - DNSNativeConstant(k.center).doubleValue) : 0;
        CGFloat dWidth = k.width.constant - DNSNativeConstant(k.width).doubleValue;
        dLeft = dCenter - dWidth / 2;
        dRight = dCenter + dWidth / 2;
    } else {
        dLeft = DNSSign(k.left, guide) * (k.left.constant - DNSNativeConstant(k.left).doubleValue);
        dRight = DNSSign(k.right, guide) * (k.right.constant - DNSNativeConstant(k.right).doubleValue);
    }
    DNTEdges native = { CGRectGetMinX(frame) + dx - dLeft, CGRectGetMaxX(frame) + dx - dRight };
    DNTIslandSpan span;
    BOOL hasSpan = DNTIslandDecode(sState, &span);
    DNTEdges target = DNTIslandCutout(native, DNTNotchWidth, CGRectGetWidth(screen.bounds), k.width && !k.center,
                                      hasSpan ? &span : NULL);
    CGFloat tLeft = target.left - native.left, tRight = target.right - native.right;  // wanted offsets
    if (fabs(tLeft - dLeft) < 0.01 && fabs(tRight - dRight) < 0.01) return;
    if (k.width) {
        k.width.constant = DNSNativeConstant(k.width).doubleValue + (tRight - tLeft);
        if (k.center) k.center.constant = DNSNativeConstant(k.center).doubleValue + DNSSign(k.center, guide) * (tLeft + tRight) / 2;
    } else {
        k.left.constant = DNSNativeConstant(k.left).doubleValue + DNSSign(k.left, guide) * tLeft;
        k.right.constant = DNSNativeConstant(k.right).doubleValue + DNSSign(k.right, guide) * tRight;
    }
    if (hasSpan && !sDumped) {
        DNTLog("statusbar: %{public}s cutout %{public}.2f–%{public}.2f → %{public}.2f–%{public}.2f for island "
               "%{public}.2f–%{public}.2f (%{public}s)",
               object_getClassName(provider), native.left, native.right, target.left, target.right, span.minX,
               span.maxX, k.width ? (k.center ? "width + centre" : "width") : "edges");
        DNSDump(provider, view, guide);
    }
    if (!animated || !view.window) {
        [view setNeedsLayout];
        return;
    }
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

// The guide is set while the provider builds its status bar; its constraints are active once that
// returns, so the first apply runs on the next main-queue turn.
static void DNSSetGuide(__unsafe_unretained id provider, SEL _cmd, __unsafe_unretained id guide) {
    sOriginalSetGuide(provider, _cmd, guide);
    if (!guide || (sDynamicSplit && [provider isKindOfClass:sDynamicSplit])) return;
    [sProviders addObject:provider];
    __weak id weakProvider = provider;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strong = weakProvider;
        if (strong) DNSApply(strong, NO);
    });
}

static void DNSStateChanged(int token) {
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) state = 0;  // unreadable: native
    if (state == sState) return;
    sState = state;
    static BOOL emptyLogged;
    DNTIslandSpan span;
    if (sProviders.count == 0 && !emptyLogged && DNTIslandDecode(state, &span)) {
        emptyLogged = YES;  // the setter was never called: the guide is stored some other way
        DNTLog("statusbar: island span received, but no notch provider has set its cutout guide");
    }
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

static Method DNSOwnMethod(Class cls, SEL sel, const char *types) {
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = cls ? class_copyMethodList(cls, &count) : NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    IMP imp = method ? method_getImplementation(method) : NULL;
    Dl_info info;
    if (!method || strcmp(method_getTypeEncoding(method), types) != 0 || !imp || !dladdr((const void *)imp, &info) ||
        !info.dli_fname || strcmp(info.dli_fname, kDNSUIKitCorePath) != 0) {
        return NULL;
    }
    return method;
}

// Split's own cutoutLayoutGuide setter and getter, in UIKitCore (test 14 dump: Split implements both;
// setupInContainerView: is not Split's own method, test 16).
static Method DNSResolve(Class split) {
    Method setter = DNSOwnMethod(split, @selector(setCutoutLayoutGuide:), "v24@0:8@16");
    Method getter = DNSOwnMethod(split, @selector(cutoutLayoutGuide), "@16@0:8");
    if (!setter || !getter) {
        DNTLogError("statusbar: notch provider cutout guide accessors not as expected; status bar native");
        return NULL;
    }
    return setter;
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
    uint32_t status = notify_register_check(DNTIslandNotifyName, &token);
    if (status != NOTIFY_STATUS_OK) {
        DNTLogError("statusbar: inert, notify registration failed (%{public}u)", status);
        return;
    }
    uint64_t state = 0;
    status = notify_get_state(token, &state);
    notify_cancel(token);
    // SpringBoard's state is still the previous launch's here: its own dylib clears it right after.
    if (springBoard ? DNTReadArming() != DNTArmingArmed : !DNTIslandIsActive(state)) {
        DNTLog("statusbar: inert, %{public}s (state 0x%{public}llx, status %{public}u)",
               springBoard ? "not armed" : "SpringBoard's state is not active", state, status);
        return;
    }
    if (DNSPeninsulaLoaded()) {
        DNTLogError("statusbar: refusing, a DynamicPen* image is loaded");
        return;
    }
    Class split = objc_getClass("_UIStatusBarVisualProvider_Split");
    Method setter = DNSResolve(split);
    if (!setter) return;
    sDynamicSplit = objc_getClass("_UIStatusBarVisualProvider_DynamicSplit");
    sProviders = [NSHashTable weakObjectsHashTable];
    sNative = [NSMapTable weakToStrongObjectsMapTable];
    sState = springBoard ? 0 : state;
    MSHookMessageEx(split, method_getName(setter), (IMP)DNSSetGuide, (IMP *)&sOriginalSetGuide);
    if (!sOriginalSetGuide) {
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
