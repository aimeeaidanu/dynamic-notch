#import "DNTStatusBar.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// Test 19 (RESEARCH.md §8.32): Apple recomputes each item view's transform and alpha from its display
// item (-[_UIStatusBarDisplayItem _updateComputedTransform] / _updateComputedAlpha) whenever it updates
// the item. That erased 0.2.10's translation, and its cached record then made the time look like
// "Apple's own transform", so it was skipped for good. 0.2.11 composes with Apple instead: each
// region carries a horizontal shift, and after Apple computes an item's transform (or alpha) the hook
// adds the region's shift (or the item's fade). Nothing accumulates: Apple's value is recomputed every
// time, and a zero shift leaves Apple's value untouched. Placement is recomputed when the island's
// state changes and when Apple updates the regions (-[_UIStatusBarVisualProvider_Split
// statusBarRegionsUpdated]), so new items are placed without an island resize.

static const char kDNTUIKitCorePath[] = "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore";
static NSString *const kDNTMoveAnimationKey = @"dnt.move", *const kDNTFadeAnimationKey = @"dnt.fade";
static const NSTimeInterval kDNTOwnDuration = 0.4;  // when the change runs outside the island's animation
enum { DNTMaxItems = 16, DNTMaxRegions = 24, DNTLogLimit = 40 };

@protocol DNTSplitProvider
- (id)cutoutLayoutGuide;
- (id)statusBar;
@end
@protocol DNTStatusBarObject
- (id)regions;
- (id)foregroundView;
@end
@protocol DNTRegion
- (id)enabledDisplayItems;
@end
@protocol DNTDisplayItem
- (id)view;
- (id)region;
- (void)_updateComputedTransform;
- (void)_updateComputedAlpha;
@end

typedef void (*DNTSetGuideIMP)(__unsafe_unretained id, SEL, __unsafe_unretained id);
typedef void (*DNTVoidIMP)(__unsafe_unretained id, SEL);

static DNTSetGuideIMP sOriginalSetGuide;
static DNTVoidIMP sOriginalRegionsUpdated, sOriginalTransform, sOriginalAlpha;
static Class sDynamicSplit;     // has its own island avoidance
static NSHashTable *sProviders; // weak
static NSHashTable *sPending;   // weak: providers with a placement queued after a regions update
static DNTIslandSpan sSpan;
static BOOL sHasSpan, sDumped;
static int sLogs;

// Weak-keyed state. Region: its shift. Display item: faded. Item view: Apple's last transform/alpha and
// the value we last gave it, to tell whether Apple has written since.
static NSMapTable *sShift, *sFade, *sAppleT, *sOurT, *sAppleA, *sOurA;

static double DNTShiftOf(id region) {
    return region ? [[sShift objectForKey:region] doubleValue] : 0;
}

static BOOL DNTFadedOf(id item) {
    return [[sFade objectForKey:item] boolValue];
}

static void DNTSetAssoc(NSMapTable *table, id key, id value) {
    if (!key) return;
    if (value) [table setObject:value forKey:key];
    else [table removeObjectForKey:key];
}

#pragma mark - Composition with Apple's computed values

// The shift we last applied to the view's transform (0 if Apple has written since, or none).
static double DNTAppliedShift(UIView *view) {
    NSValue *ours = [sOurT objectForKey:view];
    if (!ours || !CGAffineTransformEqualToTransform(view.transform, ours.CGAffineTransformValue)) return 0;
    CGAffineTransform apple = [[sAppleT objectForKey:view] CGAffineTransformValue];
    return ours.CGAffineTransformValue.tx - apple.tx;
}

// After Apple's transform: Apple's value plus the region's shift. If Apple did not write (the view still
// holds our last value), Apple's last value is the base.
static void DNTComposeTransform(id item, UIView *view) {
    double dx = DNTShiftOf([(id<DNTDisplayItem>)item region]);
    NSValue *ours = [sOurT objectForKey:view];
    if (fabs(dx) < 0.01 && !ours) return;
    CGAffineTransform now = view.transform, apple = now;
    if (ours && CGAffineTransformEqualToTransform(now, ours.CGAffineTransformValue)) {
        apple = [[sAppleT objectForKey:view] CGAffineTransformValue];
    }
    CGAffineTransform target = apple;
    if (fabs(dx) < 0.01) {
        DNTSetAssoc(sAppleT, view, nil);
        DNTSetAssoc(sOurT, view, nil);
    } else {
        target.tx += dx;
        DNTSetAssoc(sAppleT, view, [NSValue valueWithCGAffineTransform:apple]);
        DNTSetAssoc(sOurT, view, [NSValue valueWithCGAffineTransform:target]);
    }
    if (!CGAffineTransformEqualToTransform(now, target)) view.transform = target;
}

static void DNTComposeAlpha(id item, UIView *view) {
    BOOL faded = DNTFadedOf(item);
    NSNumber *ours = [sOurA objectForKey:view];
    if (!faded && !ours) return;
    CGFloat now = view.alpha, apple = now;
    if (ours && fabs(now - ours.doubleValue) < 1e-6) apple = [[sAppleA objectForKey:view] doubleValue];
    CGFloat target = faded ? 0 : apple;
    if (faded) {
        DNTSetAssoc(sAppleA, view, @(apple));
        DNTSetAssoc(sOurA, view, @(target));
    } else {
        DNTSetAssoc(sAppleA, view, nil);
        DNTSetAssoc(sOurA, view, nil);
    }
    if (fabs(now - target) > 1e-6) view.alpha = target;
}

static void DNTComputedTransform(__unsafe_unretained id item, SEL _cmd) {
    sOriginalTransform(item, _cmd);
    UIView *view = [(id<DNTDisplayItem>)item view];
    if ([view isKindOfClass:[UIView class]]) DNTComposeTransform(item, view);
}

static void DNTComputedAlpha(__unsafe_unretained id item, SEL _cmd) {
    sOriginalAlpha(item, _cmd);
    UIView *view = [(id<DNTDisplayItem>)item view];
    if ([view isKindOfClass:[UIView class]]) DNTComposeAlpha(item, view);
}

#pragma mark - Diagnostics

static void DNTDumpViews(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= 40 || depth > 1) return;
    CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
    (*lines)++;
    DNTLog("statusbar: view %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f "
           "alpha %{public}.2f%{public}s",
           depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
           CGRectGetMaxY(frame), view.alpha, view.hidden ? " hidden" : "");
    for (UIView *sub in view.subviews) DNTDumpViews(sub, screen, depth + 1, lines);
}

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

#pragma mark - Placement

static BOOL DNTMayFade(UIView *view, int side) {
    if (side < 0) return NO;  // the time's side: move only
    NSString *name = NSStringFromClass(view.class);
    return [name rangeOfString:@"Battery"].location == NSNotFound &&
           [name rangeOfString:@"Sensor"].location == NSNotFound &&  // privacy indicator
           [name rangeOfString:@"Pill"].location == NSNotFound;
}

typedef enum { DNTTimingNone, DNTTimingInherited, DNTTimingIsland, DNTTimingOwn } DNTTimingKind;

static const char *DNTTimingName(DNTTimingKind kind) {
    switch (kind) {
        case DNTTimingInherited: return "the island's animation block";
        case DNTTimingIsland: return "a copy of the island's animation";
        case DNTTimingOwn: return "an own 0.4 s spring";
        default: return "no animation";
    }
}

static void DNTAddCopy(UIView *view, CAAnimation *timing, NSString *keyPath, NSString *key, id from) {
    id to = [view.layer valueForKeyPath:keyPath];
    if (!from || [from isEqual:to]) return;
    CABasicAnimation *copy = [timing copy];
    copy.delegate = nil;  // UIKit's completion belongs to the island
    copy.keyPath = keyPath;
    copy.fromValue = from;
    copy.toValue = to;
    copy.byValue = nil;
    copy.additive = NO;
    copy.cumulative = NO;
    copy.removedOnCompletion = YES;
    copy.fillMode = kCAFillModeBackwards;
    [view.layer addAnimation:copy forKey:key];
}

// Re-runs Apple's computation for the items whose shift or fade changed (the hooks add ours), within the
// island's animation where possible.
static DNTTimingKind DNTRefresh(NSArray *items, BOOL animated, CAAnimation *timing) {
    if (!items.count) return DNTTimingNone;
    void (^refresh)(id) = ^(id item) {
        [(id<DNTDisplayItem>)item _updateComputedTransform];
        [(id<DNTDisplayItem>)item _updateComputedAlpha];
    };
    if (!animated) {
        [UIView performWithoutAnimation:^{
            for (id item in items) refresh(item);
        }];
        return DNTTimingNone;
    }
    if (UIView.inheritedAnimationDuration > 0) {
        for (id item in items) refresh(item);
        return DNTTimingInherited;
    }
    if ([timing isKindOfClass:[CABasicAnimation class]]) {
        for (id item in items) {
            UIView *view = [(id<DNTDisplayItem>)item view];
            CALayer *shown = view.layer.presentationLayer ?: view.layer;
            id fromT = [shown valueForKeyPath:@"transform"], fromA = [shown valueForKeyPath:@"opacity"];
            [view.layer removeAnimationForKey:@"transform"];
            [view.layer removeAnimationForKey:@"opacity"];
            [UIView performWithoutAnimation:^{
                refresh(item);
            }];
            DNTAddCopy(view, timing, @"transform", kDNTMoveAnimationKey, fromT);
            DNTAddCopy(view, timing, @"opacity", kDNTFadeAnimationKey, fromA);
        }
        return DNTTimingIsland;
    }
    [UIView animateWithDuration:kDNTOwnDuration
                          delay:0
         usingSpringWithDamping:1
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         for (id item in items) refresh(item);
                     }
                     completion:nil];
    return DNTTimingOwn;
}

// Places one status bar's items for the current island state. Each region on a side gets that side's
// shift; the side's items are measured where Apple put them (on screen, minus the shift we applied).
static void DNTApply(id provider, BOOL animated, CAAnimation *timing) {
    id bar = [(id<DNTSplitProvider>)provider statusBar];
    if (!bar) return;
    id regions = [(id<DNTStatusBarObject>)bar regions];
    UIView *foreground = [(id<DNTStatusBarObject>)bar foregroundView];
    if (![regions isKindOfClass:[NSDictionary class]] || ![foreground isKindOfClass:[UIView class]]) return;
    UIScreen *screen = foreground.window.screen;
    if (!screen) return;  // off screen: placed when Apple next updates its regions or the island changes
    CGFloat mid = CGRectGetMidX(screen.bounds);
    const DNTIslandSpan *span = sHasSpan ? &sSpan : NULL;

    __unsafe_unretained id sideRegions[2][DNTMaxRegions];
    int regionCount[2] = { 0, 0 };
    __unsafe_unretained id sideItems[2][DNTMaxItems];
    DNTItem items[2][DNTMaxItems];
    int itemCount[2] = { 0, 0 };
    NSMutableArray *changed = [NSMutableArray array];
    int scanned = 0;
    for (id region in [(NSDictionary *)regions allValues]) {
        if (++scanned > DNTMaxRegions) break;
        id enabled = [(id<DNTRegion>)region enabledDisplayItems];
        if (![enabled isKindOfClass:[NSArray class]]) continue;
        __unsafe_unretained id rowItems[DNTMaxItems];
        CGRect rowFrames[DNTMaxItems];
        int rows = 0;
        CGFloat midSum = 0;
        for (id item in (NSArray *)enabled) {
            if (rows >= DNTMaxItems) break;
            UIView *view = [(id<DNTDisplayItem>)item view];
            if (![view isKindOfClass:[UIView class]] || view.hidden || view.window != foreground.window) continue;
            if (view.alpha < 0.01 && !DNTFadedOf(item)) continue;  // hidden by Apple
            CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
            frame.origin.x -= DNTAppliedShift(view);
            if (CGRectGetWidth(frame) <= 0 || CGRectGetWidth(frame) > mid || CGRectGetMidY(frame) > DNTNotchHeight) {
                continue;  // the expanded rows below, or not an item
            }
            rowItems[rows] = item;
            rowFrames[rows] = frame;
            midSum += CGRectGetMidX(frame);
            rows++;
        }
        if (!rows) {
            if (fabs(DNTShiftOf(region)) >= 0.01) {  // emptied or moved to the expanded rows: native
                DNTSetAssoc(sShift, region, nil);
                [changed addObjectsFromArray:(NSArray *)enabled];
            }
            continue;
        }
        int s = midSum / rows < mid ? 0 : 1;
        if (regionCount[s] < DNTMaxRegions) sideRegions[s][regionCount[s]++] = region;
        for (int i = 0; i < rows && itemCount[s] < DNTMaxItems; i++) {
            UIView *view = [(id<DNTDisplayItem>)rowItems[i] view];
            sideItems[s][itemCount[s]] = rowItems[i];
            items[s][itemCount[s]] = (DNTItem){ CGRectGetMinX(rowFrames[i]), CGRectGetMaxX(rowFrames[i]),
                                                DNTMayFade(view, s == 0 ? -1 : 1), 0 };
            itemCount[s]++;
        }
    }

    double shift[2];
    int faded[2] = { 0, 0 };
    for (int s = 0; s < 2; s++) {
        shift[s] = DNTPlaceItems(s == 0 ? -1 : 1, items[s], itemCount[s], CGRectGetWidth(screen.bounds), span);
        for (int r = 0; r < regionCount[s]; r++) {
            id region = sideRegions[s][r];
            if (fabs(DNTShiftOf(region) - shift[s]) < 0.01) continue;
            DNTSetAssoc(sShift, region, fabs(shift[s]) < 0.01 ? nil : @(shift[s]));
        }
        for (int i = 0; i < itemCount[s]; i++) {
            id item = sideItems[s][i];
            UIView *view = [(id<DNTDisplayItem>)item view];
            BOOL fade = items[s][i].faded != 0;
            faded[s] += fade;
            BOOL moved = fabs(DNTAppliedShift(view) - shift[s]) >= 0.01;
            if (fade != DNTFadedOf(item)) DNTSetAssoc(sFade, item, fade ? @YES : nil);
            else if (!moved) continue;
            [changed addObject:item];
        }
    }
    DNTTimingKind used = DNTRefresh(changed, animated, timing);
    if (!changed.count || sLogs >= DNTLogLimit) return;
    sLogs++;
    DNTLog("statusbar: left %{public}+.2f (%{public}d items), right %{public}+.2f (%{public}d items, %{public}d faded), "
           "%{public}lu updated by %{public}s",
           shift[0], itemCount[0], shift[1], itemCount[1], faded[1], (unsigned long)changed.count, DNTTimingName(used));
    if (shift[0] != 0 || shift[1] != 0) DNTDumpOnce(foreground);
}

void DNTStatusBarSetSpan(const DNTIslandSpan *span, CAAnimation *timing) {
    if (!sProviders) return;  // hooks not installed
    sHasSpan = span != NULL;
    if (span) sSpan = *span;
    for (id provider in sProviders.allObjects) DNTApply(provider, YES, timing);
}

#pragma mark - Hooks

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

// Apple added, removed or re-laid out items: place them again on the next main-queue turn (once per
// burst), animated from where they are.
static void DNTRegionsUpdated(__unsafe_unretained id provider, SEL _cmd) {
    sOriginalRegionsUpdated(provider, _cmd);
    if (![sProviders containsObject:provider] || [sPending containsObject:provider]) return;
    [sPending addObject:provider];
    __weak id weak = provider;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strong = weak;
        if (!strong) return;
        [sPending removeObject:strong];
        DNTApply(strong, YES, nil);
    });
}

static BOOL DNTUIKitIMP(IMP imp) {
    Dl_info info;
    return imp && dladdr((const void *)imp, &info) && info.dli_fname && strcmp(info.dli_fname, kDNTUIKitCorePath) == 0;
}

// A method the class itself defines (for hooking), with this encoding, implemented in UIKitCore.
static Method DNTOwnUIKitMethod(Class cls, SEL sel, const char *types) {
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = cls ? class_copyMethodList(cls, &count) : NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    if (!method || strcmp(method_getTypeEncoding(method), types) != 0 || !DNTUIKitIMP(method_getImplementation(method))) {
        DNTLogError("statusbar: -[%{public}s %{public}s] not as expected (%{public}s)", cls ? class_getName(cls) : "?",
                    sel_getName(sel), method ? method_getTypeEncoding(method) : "missing");
        return NULL;
    }
    return method;
}

// A method the class has (own or inherited), with this encoding, implemented in UIKitCore (for calling).
static BOOL DNTHasUIKitMethod(Class cls, SEL sel, const char *types) {
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), types) != 0 || !DNTUIKitIMP(method_getImplementation(method))) {
        DNTLogError("statusbar: -[%{public}s %{public}s] not as expected (%{public}s)", cls ? class_getName(cls) : "?",
                    sel_getName(sel), method ? method_getTypeEncoding(method) : "missing");
        return NO;
    }
    return YES;
}

void DNTInstallStatusBarHook(void) {
    Class split = objc_getClass("_UIStatusBarVisualProvider_Split");
    Class bar = objc_getClass("_UIStatusBar");
    Class region = objc_getClass("_UIStatusBarRegion");
    Class item = objc_getClass("_UIStatusBarDisplayItem");
    Method setGuide = DNTOwnUIKitMethod(split, @selector(setCutoutLayoutGuide:), "v24@0:8@16");
    Method regionsUpdated = DNTOwnUIKitMethod(split, @selector(statusBarRegionsUpdated), "v16@0:8");
    Method transform = DNTOwnUIKitMethod(item, @selector(_updateComputedTransform), "v16@0:8");
    Method alpha = DNTOwnUIKitMethod(item, @selector(_updateComputedAlpha), "v16@0:8");
    BOOL getters = DNTHasUIKitMethod(split, @selector(cutoutLayoutGuide), "@16@0:8") &&
                   DNTHasUIKitMethod(split, @selector(statusBar), "@16@0:8") &&
                   DNTHasUIKitMethod(bar, @selector(regions), "@16@0:8") &&
                   DNTHasUIKitMethod(bar, @selector(foregroundView), "@16@0:8") &&
                   DNTHasUIKitMethod(region, @selector(enabledDisplayItems), "@16@0:8") &&
                   DNTHasUIKitMethod(item, @selector(view), "@16@0:8") &&
                   DNTHasUIKitMethod(item, @selector(region), "@16@0:8");
    if (!setGuide || !regionsUpdated || !transform || !alpha || !getters) {
        DNTLogError("statusbar: status bar classes not as expected; status bar native");
        return;
    }
    sDynamicSplit = objc_getClass("_UIStatusBarVisualProvider_DynamicSplit");
    sShift = [NSMapTable weakToStrongObjectsMapTable];
    sFade = [NSMapTable weakToStrongObjectsMapTable];
    sAppleT = [NSMapTable weakToStrongObjectsMapTable];
    sOurT = [NSMapTable weakToStrongObjectsMapTable];
    sAppleA = [NSMapTable weakToStrongObjectsMapTable];
    sOurA = [NSMapTable weakToStrongObjectsMapTable];
    struct {
        Class cls;
        Method method;
        IMP replacement;
        IMP *original;
    } hooks[] = {
        { item, transform, (IMP)DNTComputedTransform, (IMP *)&sOriginalTransform },
        { item, alpha, (IMP)DNTComputedAlpha, (IMP *)&sOriginalAlpha },
        { split, regionsUpdated, (IMP)DNTRegionsUpdated, (IMP *)&sOriginalRegionsUpdated },
        { split, setGuide, (IMP)DNTSetGuide, (IMP *)&sOriginalSetGuide },  // last: it starts placement
    };
    for (size_t i = 0; i < sizeof(hooks) / sizeof(hooks[0]); i++) {
        MSHookMessageEx(hooks[i].cls, method_getName(hooks[i].method), hooks[i].replacement, hooks[i].original);
        if (!*hooks[i].original) {
            DNTLogError("statusbar: hook %{public}zu not installed; status bar native", i);
            return;  // sProviders stays nil: nothing is ever shifted, the installed hooks add nothing
        }
    }
    sPending = [NSHashTable weakObjectsHashTable];
    sProviders = [NSHashTable weakObjectsHashTable];
    DNTLog("statusbar: display item hooks installed");
}
