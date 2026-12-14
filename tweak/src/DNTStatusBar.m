#import "DNTStatusBar.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// Test 18 (RESEARCH.md §8.31): the status bar's item views (time, cellular, network type, battery, …)
// are direct subviews of _UIStatusBarForegroundView, placed by Apple's region layouts. 0.2.9 moved
// layout guides and caught the regions' inner content guides, which sent the time off screen. 0.2.10
// leaves Apple's layout alone: it measures each item's own frame and translates the items (whole
// pixels, no scaling) only as far as needed, within the screen. Where the screen edge stops them short,
// connectivity and Focus items that would still touch the island fade; the time, the battery and the
// privacy indicator never fade. The moves follow the island's own animation.

static const char kDNTUIKitCorePath[] = "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore";
static NSString *const kDNTMoveKey = @"dnt.move", *const kDNTFadeKey = @"dnt.fade";
static const NSTimeInterval kDNTOwnDuration = 0.35;  // only when the island change is not animated
enum { DNTMaxItems = 16, DNTLogLimit = 24 };

@protocol DNTSplitProvider
- (id)cutoutLayoutGuide;
@end

typedef void (*DNTSetGuideIMP)(__unsafe_unretained id, SEL, __unsafe_unretained id);

static DNTSetGuideIMP sOriginalSetGuide;
static Class sDynamicSplit;                           // has its own island avoidance
static NSHashTable *sProviders;                       // weak
static NSMapTable<UIView *, NSNumber *> *sMoved;      // weak item → our translation
static NSMapTable<UIView *, NSNumber *> *sFaded;      // weak item → Apple's alpha before we faded it
static DNTIslandSpan sSpan;
static BOOL sHasSpan, sForeignLogged, sDumped;
static int sLogs;

#pragma mark - Diagnostics

static void DNTDumpViews(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= 40 || depth > 2) return;
    CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
    (*lines)++;
    DNTLog("statusbar: view %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f "
           "alpha %{public}.2f%{public}s",
           depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
           CGRectGetMaxY(frame), view.alpha, view.hidden ? " hidden" : "");
    for (UIView *sub in view.subviews) DNTDumpViews(sub, screen, depth + 1, lines);
}

// Once per launch, after the first move has settled: where the items ended up.
static void DNTDumpOnce(UIView *foreground) {
    if (sDumped) return;
    sDumped = YES;
    __weak UIView *weak = foreground;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = weak;
        UIScreen *screen = view.window.screen;
        if (!view || !screen) return;
        int lines = 0;
        DNTLog("statusbar: views after the first move");
        DNTDumpViews(view, screen, 0, &lines);
    });
}

#pragma mark - Items

// Apple's frame of the item in screen points, without our translation (center and bounds ignore it).
static CGRect DNTNativeFrame(UIView *view, UIScreen *screen) {
    CGSize size = view.bounds.size;
    CGRect frame = CGRectMake(view.center.x - size.width / 2, view.center.y - size.height / 2, size.width, size.height);
    return [view.superview convertRect:frame toCoordinateSpace:screen.coordinateSpace];
}

// The view's transform is identity or our own translation. Anything else is Apple's: left alone.
static BOOL DNTOwnsTransform(UIView *view) {
    CGAffineTransform t = view.transform;
    double ours = [sMoved objectForKey:view].doubleValue;
    return t.a == 1 && t.b == 0 && t.c == 0 && t.d == 1 && t.ty == 0 && fabs(t.tx - ours) < 0.01;
}

static BOOL DNTMayFade(UIView *view, int side) {
    if (side < 0) return NO;  // the time's side: move only
    NSString *name = NSStringFromClass(view.class);
    return [name rangeOfString:@"Battery"].location == NSNotFound &&
           [name rangeOfString:@"Sensor"].location == NSNotFound &&  // privacy indicator
           [name rangeOfString:@"Pill"].location == NSNotFound;
}

// The foreground's item views on one side of the screen, in the status bar's main row.
static int DNTCollect(UIView *foreground, UIScreen *screen, int side, __unsafe_unretained UIView **views,
                      DNTItem *items) {
    CGFloat mid = CGRectGetMidX(screen.bounds);
    int n = 0;
    for (UIView *view in foreground.subviews) {
        if (n >= DNTMaxItems) break;
        NSString *name = NSStringFromClass(view.class);
        if (view.hidden || ![name hasPrefix:@"_UI"] || [name rangeOfString:@"Container"].location != NSNotFound) {
            continue;  // plain views and containers hold Apple's regions, not items
        }
        BOOL ourFade = [sFaded objectForKey:view] != nil;
        if (ourFade && view.alpha >= 0.01) {
            [sFaded removeObjectForKey:view];  // Apple set its alpha since: Apple's value stands
            ourFade = NO;
        }
        if (view.alpha < 0.01 && !ourFade) continue;
        CGRect frame = DNTNativeFrame(view, screen);
        if (CGRectGetWidth(frame) <= 0 || CGRectGetWidth(frame) > mid || CGRectGetMidY(frame) > DNTNotchHeight ||
            (CGRectGetMidX(frame) < mid ? -1 : 1) != side) {
            continue;  // a container, the expanded rows, or the other side
        }
        if (!DNTOwnsTransform(view)) {
            if (!sForeignLogged) {
                sForeignLogged = YES;
                DNTLog("statusbar: an item has Apple's own transform; it stays where Apple put it");
            }
            continue;
        }
        views[n] = view;
        items[n] = (DNTItem){ CGRectGetMinX(frame), CGRectGetMaxX(frame), DNTMayFade(view, side), 0 };
        n++;
    }
    return n;
}

#pragma mark - Animation

typedef enum { DNTTimingNone, DNTTimingInherited, DNTTimingIsland, DNTTimingOwn } DNTTimingKind;

static const char *DNTTimingName(DNTTimingKind kind) {
    switch (kind) {
        case DNTTimingInherited: return "the island's animation block";
        case DNTTimingIsland: return "a copy of the island's animation";
        case DNTTimingOwn: return "an own 0.35 s spring";
        default: return "no animation";
    }
}

// Changes one animatable value of an item. Inside Apple's animation block the change simply joins it.
// Otherwise, if the island has a running animation, a copy of it (same class, curve, duration and begin
// time) carries the change from where the item is now, so it lands with the island. Otherwise an own
// short spring from the current state.
static DNTTimingKind DNTChange(UIView *view, BOOL animated, CAAnimation *timing, NSString *keyPath, NSString *key,
                               NSString *uikitKey, void (^set)(void)) {
    if (!animated || !view.window) {
        [view.layer removeAnimationForKey:key];
        [UIView performWithoutAnimation:set];
        return DNTTimingNone;
    }
    if (UIView.inheritedAnimationDuration > 0) {
        [view.layer removeAnimationForKey:key];
        set();
        return DNTTimingInherited;
    }
    if ([timing isKindOfClass:[CABasicAnimation class]]) {
        CALayer *shown = view.layer.presentationLayer ?: view.layer;
        id from = [shown valueForKeyPath:keyPath];
        [view.layer removeAnimationForKey:uikitKey];
        [UIView performWithoutAnimation:set];
        CABasicAnimation *move = [timing copy];
        move.delegate = nil;  // UIKit's completion belongs to the island
        move.keyPath = keyPath;
        move.fromValue = from;
        move.toValue = [view.layer valueForKeyPath:keyPath];
        move.byValue = nil;
        move.additive = NO;
        move.cumulative = NO;
        move.removedOnCompletion = YES;
        move.fillMode = kCAFillModeBackwards;
        [view.layer addAnimation:move forKey:key];
        return DNTTimingIsland;
    }
    [view.layer removeAnimationForKey:key];
    [UIView animateWithDuration:kDNTOwnDuration
                          delay:0
         usingSpringWithDamping:1
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:set
                     completion:nil];
    return DNTTimingOwn;
}

static DNTTimingKind DNTMove(UIView *view, double dx, BOOL animated, CAAnimation *timing) {
    if (fabs([sMoved objectForKey:view].doubleValue - dx) < 0.01) return DNTTimingNone;
    if (fabs(dx) < 0.01) [sMoved removeObjectForKey:view];
    else [sMoved setObject:@(dx) forKey:view];
    CGAffineTransform target = fabs(dx) < 0.01 ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(dx, 0);
    return DNTChange(view, animated, timing, @"transform.translation.x", kDNTMoveKey, @"transform", ^{
        view.transform = target;
    });
}

static DNTTimingKind DNTFade(UIView *view, BOOL fade, BOOL animated, CAAnimation *timing) {
    NSNumber *apple = [sFaded objectForKey:view];
    if (fade == (apple != nil)) return DNTTimingNone;
    CGFloat alpha = 0;
    if (fade) {
        [sFaded setObject:@(view.alpha) forKey:view];
    } else {
        alpha = apple.doubleValue;
        [sFaded removeObjectForKey:view];
    }
    return DNTChange(view, animated, timing, @"opacity", kDNTFadeKey, @"opacity", ^{
        view.alpha = alpha;
    });
}

#pragma mark - Apply

static void DNTApply(id provider, BOOL animated, CAAnimation *timing) {
    id cutout = [(id<DNTSplitProvider>)provider cutoutLayoutGuide];
    if (![cutout isKindOfClass:[UILayoutGuide class]]) return;
    UIView *foreground = ((UILayoutGuide *)cutout).owningView;
    UIScreen *screen = foreground.window.screen;
    if (!foreground || !screen) return;  // not on screen: the next island layout applies
    const DNTIslandSpan *span = sHasSpan ? &sSpan : NULL;
    double shift[2] = { 0, 0 };
    int counts[2] = { 0, 0 }, faded[2] = { 0, 0 };
    DNTTimingKind used = DNTTimingNone;
    for (int s = 0; s < 2; s++) {
        int side = s == 0 ? -1 : 1;
        __unsafe_unretained UIView *views[DNTMaxItems];
        DNTItem items[DNTMaxItems];
        int n = DNTCollect(foreground, screen, side, views, items);
        shift[s] = DNTPlaceItems(side, items, n, CGRectGetWidth(screen.bounds), span);
        counts[s] = n;
        for (int i = 0; i < n; i++) {
            DNTTimingKind kind = DNTMove(views[i], shift[s], animated, timing);
            DNTTimingKind fadeKind = DNTFade(views[i], items[i].faded != 0, animated, timing);
            if (kind == DNTTimingNone) kind = fadeKind;
            if (kind != DNTTimingNone) used = kind;
            faded[s] += items[i].faded;
        }
    }
    if (used == DNTTimingNone && animated) return;  // nothing changed
    if (sLogs < DNTLogLimit && (used != DNTTimingNone || shift[0] != 0 || shift[1] != 0)) {
        sLogs++;
        DNTLog("statusbar: left %{public}+.2f (%{public}d items), right %{public}+.2f (%{public}d items, "
               "%{public}d faded), by %{public}s",
               shift[0], counts[0], shift[1], counts[1], faded[1], DNTTimingName(used));
    }
    if (shift[0] != 0 || shift[1] != 0) DNTDumpOnce(foreground);
}

void DNTStatusBarSetSpan(const DNTIslandSpan *span, CAAnimation *timing) {
    if (!sProviders) return;  // hook not installed
    sHasSpan = span != NULL;
    if (span) sSpan = *span;
    for (id provider in sProviders.allObjects) DNTApply(provider, YES, timing);
}

// The cutout guide is set while the provider builds its status bar; its items exist once that returns,
// so the first placement runs on the next main-queue turn, without animation.
static void DNTSetGuide(__unsafe_unretained id provider, SEL _cmd, __unsafe_unretained id guide) {
    sOriginalSetGuide(provider, _cmd, guide);
    if (!guide || (sDynamicSplit && [provider isKindOfClass:sDynamicSplit])) return;
    [sProviders addObject:provider];
    __weak id weak = provider;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strong = weak;
        if (strong) DNTApply(strong, NO, nil);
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
    sMoved = [NSMapTable weakToStrongObjectsMapTable];
    sFaded = [NSMapTable weakToStrongObjectsMapTable];
    MSHookMessageEx(split, method_getName(setter), (IMP)DNTSetGuide, (IMP *)&sOriginalSetGuide);
    if (!sOriginalSetGuide) {
        DNTLogError("statusbar: hook not installed; status bar native");
        return;
    }
    sProviders = [NSHashTable weakObjectsHashTable];
    DNTLog("statusbar: item hook installed");
}
