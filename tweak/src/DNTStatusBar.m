#import "DNTStatusBar.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// Test 17 (RESEARCH.md §8.30): the Split provider's cutout guide is 161.333 × 33.667, pinned to the
// foreground view's top and trailing edge (+114.333). Two region guides share its bottom; the right one's
// leading edge is pinned to the cutout's trailing edge (+6.667). The left (time) region is not tied to
// the cutout horizontally, so widening the cutout cannot move it (0.2.8). Instead each region's own inner
// edge constraint (or, failing that, its centre-X constraint) moves, and Apple's region layouts place
// the items. Nothing is drawn, hidden or scaled.

static const char kDNTUIKitCorePath[] = "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore";

@protocol DNTSplitProvider
- (id)cutoutLayoutGuide;
@end

typedef void (*DNTSetGuideIMP)(__unsafe_unretained id, SEL, __unsafe_unretained id);

static DNTSetGuideIMP sOriginalSetGuide;
static Class sDynamicSplit;                                    // has its own island avoidance
static NSHashTable *sProviders;                                // weak
static NSMapTable<NSLayoutConstraint *, NSNumber *> *sNative;  // weak constraint → Apple's constant
static NSMapTable<UILayoutGuide *, NSValue *> *sNativeFrames;  // weak region → Apple's screen frame
static DNTIslandSpan sSpan;
static BOOL sHasSpan, sShapeLogged, sRegionsLogged, sDumped;

#pragma mark - Diagnostics (once per SpringBoard launch)

static const char *DNTAttributeName(NSLayoutAttribute attribute) {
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

static const char *DNTItemName(id item, id self_) {
    if (!item) return "-";
    return item == self_ ? "self" : object_getClassName(item);
}

static void DNTLogConstraints(const char *title, NSArray<NSLayoutConstraint *> *constraints, id self_) {
    DNTLog("statusbar: %{public}s (%{public}lu constraints)", title, (unsigned long)constraints.count);
    int n = 0;
    for (NSLayoutConstraint *c in constraints) {
        if (++n > 14) break;
        DNTLog("statusbar:   %{public}s.%{public}s %{public}d %{public}s.%{public}s × %{public}.3f + %{public}.3f "
               "priority %{public}.0f%{public}s",
               DNTItemName(c.firstItem, self_), DNTAttributeName(c.firstAttribute), (int)c.relation,
               DNTItemName(c.secondItem, self_), DNTAttributeName(c.secondAttribute), c.multiplier, c.constant,
               c.priority, c.active ? "" : " (inactive)");
    }
}

static void DNTDumpViews(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= 60 || depth > 6) return;
    CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
    (*lines)++;
    DNTLog("statusbar: view %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f "
           "alpha %{public}.2f%{public}s",
           depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
           CGRectGetMaxY(frame), view.alpha, view.hidden ? " hidden" : "");
    for (UIView *sub in view.subviews) DNTDumpViews(sub, screen, depth + 1, lines);
}

// After the first moved regions have animated: the foreground's views, so the next round sees how
// Apple's region layouts placed the items.
static void DNTDumpOnce(UIView *foreground) {
    if (sDumped) return;
    sDumped = YES;
    __weak UIView *weak = foreground;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = weak;
        UIScreen *screen = view.window.screen;
        if (!view || !screen) return;
        int lines = 0;
        DNTLog("statusbar: views after the first moved regions");
        DNTDumpViews(view, screen, 0, &lines);
    });
}

#pragma mark - Regions

static NSNumber *DNTNativeConstant(NSLayoutConstraint *c) {
    NSNumber *value = [sNative objectForKey:c];
    if (!value) {
        value = @(c.constant);
        [sNative setObject:value forKey:c];
    }
    return value;
}

// Active constraints that involve `item`, from `view` and up to three of its superviews (a constraint is
// installed on the items' closest common ancestor).
static NSArray<NSLayoutConstraint *> *DNTConstraintsOf(id item, UIView *view) {
    NSMutableArray<NSLayoutConstraint *> *found = [NSMutableArray array];
    for (int level = 0; view && level < 4; level++, view = view.superview) {
        for (NSLayoutConstraint *c in view.constraints) {
            if (c.active && (c.firstItem == item || c.secondItem == item)) [found addObject:c];
        }
    }
    return found;
}

static NSLayoutAttribute DNTOwnAttribute(NSLayoutConstraint *c, id item) {
    return c.firstItem == item ? c.firstAttribute : c.secondAttribute;
}

// The region guides: layout guides whose bottom equals the cutout guide's bottom (test 17: two).
static NSArray<UILayoutGuide *> *DNTRegions(UILayoutGuide *cutout, UIView *foreground) {
    NSMutableArray<UILayoutGuide *> *regions = [NSMutableArray array];
    for (NSLayoutConstraint *c in DNTConstraintsOf(cutout, foreground)) {
        id other = c.firstItem == cutout ? c.secondItem : c.firstItem;
        if (![other isKindOfClass:[UILayoutGuide class]] || other == cutout) continue;
        if (c.firstAttribute != NSLayoutAttributeBottom || c.secondAttribute != NSLayoutAttributeBottom) continue;
        if (![regions containsObject:other]) [regions addObject:other];
    }
    return regions;
}

// The constraint that moves the region's inner edge: one on that edge (right/trailing for the left
// region, left/leading for the right one) against another horizontal edge, else its one centre-X.
static NSLayoutConstraint *DNTInnerConstraint(UILayoutGuide *region, UIView *foreground, int side, BOOL *shifts) {
    NSLayoutConstraint *edge = nil, *center = nil;
    int edges = 0, centers = 0;
    for (NSLayoutConstraint *c in DNTConstraintsOf(region, foreground)) {
        if (c.multiplier != 1 || !c.firstItem || !c.secondItem) continue;
        NSLayoutAttribute own = DNTOwnAttribute(c, region);
        NSLayoutAttribute other = c.firstItem == region ? c.secondAttribute : c.firstAttribute;
        BOOL horizontalOther = other == NSLayoutAttributeLeft || other == NSLayoutAttributeRight ||
                               other == NSLayoutAttributeLeading || other == NSLayoutAttributeTrailing ||
                               other == NSLayoutAttributeCenterX;
        if (!horizontalOther) continue;
        BOOL inner = side < 0 ? (own == NSLayoutAttributeRight || own == NSLayoutAttributeTrailing)
                              : (own == NSLayoutAttributeLeft || own == NSLayoutAttributeLeading);
        if (inner && c.relation == NSLayoutRelationEqual) {
            edge = c;
            edges++;
        } else if (own == NSLayoutAttributeCenterX && c.relation == NSLayoutRelationEqual) {
            center = c;
            centers++;
        }
    }
    if (edges == 1) {
        *shifts = NO;
        return edge;
    }
    if (edges == 0 && centers == 1) {
        *shifts = YES;
        return center;
    }
    return nil;
}

// Apple's frame of a region in screen points, recorded the first time it is seen (before any change).
static BOOL DNTNativeFrame(UILayoutGuide *region, UIView *foreground, UIScreen *screen, CGRect *out) {
    NSValue *value = [sNativeFrames objectForKey:region];
    if (value) {
        *out = value.CGRectValue;
        return YES;
    }
    CGRect frame = region.layoutFrame;
    if (CGRectGetWidth(frame) <= 0) {
        [foreground layoutIfNeeded];
        frame = region.layoutFrame;
        if (CGRectGetWidth(frame) <= 0) return NO;
    }
    *out = [foreground convertRect:frame toCoordinateSpace:screen.coordinateSpace];
    [sNativeFrames setObject:[NSValue valueWithCGRect:*out] forKey:region];
    return YES;
}

static void DNTApply(id provider, BOOL animated) {
    id cutout = [(id<DNTSplitProvider>)provider cutoutLayoutGuide];
    if (![cutout isKindOfClass:[UILayoutGuide class]]) return;
    UIView *foreground = ((UILayoutGuide *)cutout).owningView;
    UIScreen *screen = foreground.window.screen ?: UIScreen.mainScreen;
    if (!foreground) return;
    NSArray<UILayoutGuide *> *regions = DNTRegions(cutout, foreground);
    if (regions.count != 2) {
        if (!sShapeLogged) {
            sShapeLogged = YES;
            DNTLogError("statusbar: %{public}lu region guides beside the cutout, expected 2; status bar native",
                        (unsigned long)regions.count);
            DNTLogConstraints("cutout guide", DNTConstraintsOf(cutout, foreground), cutout);
        }
        return;
    }
    CGFloat screenMid = CGRectGetMidX(screen.bounds);
    BOOL changed = NO;
    for (UILayoutGuide *region in regions) {
        CGRect native;
        if (!DNTNativeFrame(region, foreground, screen, &native)) continue;
        int side = CGRectGetMidX(native) < screenMid ? -1 : 1;
        BOOL shifts = NO;
        NSLayoutConstraint *c = DNTInnerConstraint(region, foreground, side, &shifts);
        if (!sRegionsLogged) {
            DNTLog("statusbar: %{public}s region x %{public}.2f–%{public}.2f, moved by its %{public}s",
                   side < 0 ? "left" : "right", CGRectGetMinX(native), CGRectGetMaxX(native),
                   !c ? "(none: stays native)" : shifts ? "centre-X constraint" : "inner edge constraint");
            DNTLogConstraints(side < 0 ? "left region" : "right region", DNTConstraintsOf(region, foreground), region);
        }
        if (!c) continue;
        double nativeInner = side < 0 ? CGRectGetMaxX(native) : CGRectGetMinX(native);
        double outer = side < 0 ? CGRectGetMinX(native) : CGRectGetMaxX(native);
        double target = DNTRegionInnerEdge(side, nativeInner, outer, DNTNotchX, DNTNotchX + DNTNotchWidth,
                                           sHasSpan ? &sSpan : NULL);
        CGFloat sign = c.firstItem == region ? 1 : -1;  // region = other + c, or other = region + c
        CGFloat constant = DNTNativeConstant(c).doubleValue + sign * (target - nativeInner);
        if (fabs(c.constant - constant) < 0.01) continue;
        c.constant = constant;
        changed = YES;
    }
    sRegionsLogged = YES;
    if (!changed) return;
    if (sHasSpan) DNTDumpOnce(foreground);
    if (!animated || !foreground.window) {
        [foreground setNeedsLayout];
        return;
    }
    // About the island's own resize; Apple's region layouts move the items with it.
    [UIView animateWithDuration:0.45
                          delay:0
         usingSpringWithDamping:1
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         [foreground layoutIfNeeded];
                     }
                     completion:nil];
}

void DNTStatusBarSetSpan(const DNTIslandSpan *span) {
    if (!sProviders) return;  // hook not installed
    sHasSpan = span != NULL;
    if (span) sSpan = *span;
    for (id provider in sProviders.allObjects) DNTApply(provider, YES);
}

// The cutout guide is set while the provider builds its status bar; the constraints are active once that
// returns, so the first apply runs on the next main-queue turn.
static void DNTSetGuide(__unsafe_unretained id provider, SEL _cmd, __unsafe_unretained id guide) {
    sOriginalSetGuide(provider, _cmd, guide);
    if (!guide || (sDynamicSplit && [provider isKindOfClass:sDynamicSplit])) return;
    [sProviders addObject:provider];
    __weak id weak = provider;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strong = weak;
        if (strong) DNTApply(strong, NO);
    });
}

#pragma mark - Hook

static Method DNTOwnUIKitMethod(Class cls, SEL sel, const char *types) {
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
        !info.dli_fname || strcmp(info.dli_fname, kDNTUIKitCorePath) != 0) {
        return NULL;
    }
    return method;
}

void DNTInstallStatusBarHook(void) {
    Class split = objc_getClass("_UIStatusBarVisualProvider_Split");
    Method setter = DNTOwnUIKitMethod(split, @selector(setCutoutLayoutGuide:), "v24@0:8@16");
    Method getter = DNTOwnUIKitMethod(split, @selector(cutoutLayoutGuide), "@16@0:8");
    if (!setter || !getter) {
        DNTLogError("statusbar: notch provider cutout guide accessors not as expected; status bar native");
        return;
    }
    sDynamicSplit = objc_getClass("_UIStatusBarVisualProvider_DynamicSplit");
    sNative = [NSMapTable weakToStrongObjectsMapTable];
    sNativeFrames = [NSMapTable weakToStrongObjectsMapTable];
    MSHookMessageEx(split, method_getName(setter), (IMP)DNTSetGuide, (IMP *)&sOriginalSetGuide);
    if (!sOriginalSetGuide) {
        DNTLogError("statusbar: hook not installed; status bar native");
        return;
    }
    sProviders = [NSHashTable weakObjectsHashTable];
    DNTLog("statusbar: region hook installed");
}
