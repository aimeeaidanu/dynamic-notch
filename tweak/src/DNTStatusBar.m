#import "DNTStatusBar.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// 0.2.12 (RESEARCH.md §8.33). The status bar's item views (time, cellular, network type, battery, …)
// are direct subviews of _UIStatusBarForegroundView. Each is measured by its own untransformed frame
// and translated (whole pixels, no scaling) only as far as the island needs; right-side connectivity
// and Focus icons that still do not fit fade. Nothing of Apple's is called: only the item views we
// move get a transform or alpha from us, and an idle island hands every one back.
//
// Apple rewrites an item view's transform and alpha when it updates the item. Whatever we find there
// that is not our own last value is Apple's, and ours goes on top of it (0.2.10 skipped such a view for
// good, test 19). Placement reruns when the island's state changes and after Split's own
// statusBarRegionsUpdated, so new items are placed without an island resize.

static const char kDNTUIKitCorePath[] = "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore";
static const NSTimeInterval kDNTDuration = 0.4;  // outside the island's own animation block
enum { DNTMaxItems = 16, DNTLogLimit = 300 };  // 0.3.1: 40 ran out within minutes in test 23

@protocol DNTSplitProvider
- (id)cutoutLayoutGuide;
@end

typedef void (*DNTSetGuideIMP)(__unsafe_unretained id, SEL, __unsafe_unretained id);
typedef void (*DNTVoidIMP)(__unsafe_unretained id, SEL);

static DNTSetGuideIMP sOriginalSetGuide;
static DNTVoidIMP sOriginalRegionsUpdated;
static Class sDynamicSplit;   // has its own island avoidance
static NSHashTable *sProviders, *sPending;  // weak
// Weak item view → Apple's transform under ours, and our transform; Apple's alpha under our fade.
static NSMapTable<UIView *, NSValue *> *sAppleT, *sOurT;
static NSMapTable<UIView *, NSNumber *> *sAppleA;
static DNTIslandSpan sSpan;
static BOOL sHasSpan, sDumped;
static int sLogs;

#pragma mark - Diagnostics

static void DNTDumpOnce(UIView *foreground) {
    if (sDumped) return;
    sDumped = YES;
    __weak UIView *weak = foreground;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = weak;
        UIScreen *screen = view.window.screen;
        if (!view || !screen) return;
        DNTLog("statusbar: items after the first move");
        int lines = 0;
        for (UIView *sub in view.subviews) {
            if (++lines > 24) break;
            CGRect frame = [sub convertRect:sub.bounds toCoordinateSpace:screen.coordinateSpace];
            DNTLog("statusbar:   %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f alpha %{public}.2f%{public}s",
                   object_getClassName(sub), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
                   CGRectGetMaxY(frame), sub.alpha, sub.hidden ? " hidden" : "");
        }
    });
}

#pragma mark - Items

// Apple's frame of the item in screen points, without any transform (center and bounds ignore it).
static CGRect DNTNativeFrame(UIView *view, UIScreen *screen) {
    CGSize size = view.bounds.size;
    CGRect frame = CGRectMake(view.center.x - size.width / 2, view.center.y - size.height / 2, size.width, size.height);
    return [view.superview convertRect:frame toCoordinateSpace:screen.coordinateSpace];
}

static BOOL DNTOurFade(UIView *view) {
    return [sAppleA objectForKey:view] && view.alpha < 0.01;
}

// The time (the left side's string view), the battery, the privacy indicator and pills never fade. The
// Focus icon beside the time may (0.2.13: half under a long timer in test 21).
static BOOL DNTMayFade(UIView *view, int side) {
    NSString *name = NSStringFromClass(view.class);
    if (side < 0 && [name rangeOfString:@"StringView"].location != NSNotFound) return NO;
    return [name rangeOfString:@"Battery"].location == NSNotFound &&
           [name rangeOfString:@"Sensor"].location == NSNotFound &&  // privacy indicator
           [name rangeOfString:@"Pill"].location == NSNotFound;
}

// An item view in the status bar's main row: its side (−1, +1), else 0.
static int DNTItemSide(UIView *view, UIScreen *screen, CGRect *frame) {
    NSString *name = NSStringFromClass(view.class);
    if (view.hidden || ![name hasPrefix:@"_UI"] || [name rangeOfString:@"Container"].location != NSNotFound) return 0;
    if (view.alpha < 0.01 && !DNTOurFade(view)) return 0;  // hidden by Apple
    *frame = DNTNativeFrame(view, screen);
    CGFloat mid = CGRectGetMidX(screen.bounds);
    if (CGRectGetWidth(*frame) <= 0 || CGRectGetWidth(*frame) > mid || CGRectGetMidY(*frame) > DNTNotchHeight) return 0;
    return CGRectGetMidX(*frame) < mid ? -1 : 1;
}

#pragma mark - Our transform and alpha on top of Apple's

// What the view should show for a shift and fade, or NO if it already does. Views we never touched
// and need not touch are left alone; a zero shift and no fade give Apple's own values back.
static BOOL DNTTargets(UIView *view, double dx, BOOL fade, CGAffineTransform *transform, CGFloat *alpha) {
    BOOL change = NO;
    CGAffineTransform now = view.transform;
    NSValue *ours = [sOurT objectForKey:view];
    BOOL oursShown = ours && CGAffineTransformEqualToTransform(now, ours.CGAffineTransformValue);
    CGAffineTransform apple = oursShown ? [sAppleT objectForKey:view].CGAffineTransformValue : now;
    *transform = now;
    if (fabs(dx) >= 0.01) {
        CGAffineTransform target = apple;
        target.tx += dx;
        [sAppleT setObject:[NSValue valueWithCGAffineTransform:apple] forKey:view];
        [sOurT setObject:[NSValue valueWithCGAffineTransform:target] forKey:view];
        *transform = target;
        change |= !CGAffineTransformEqualToTransform(now, target);
    } else if (ours) {
        [sAppleT removeObjectForKey:view];
        [sOurT removeObjectForKey:view];
        if (oursShown) {  // else Apple has written since: its value stands
            *transform = apple;
            change |= !CGAffineTransformEqualToTransform(now, apple);
        }
    }
    *alpha = view.alpha;
    BOOL faded = DNTOurFade(view);
    if (fade && !faded) {
        [sAppleA setObject:@(view.alpha) forKey:view];
        *alpha = 0;
        change = YES;
    } else if (!fade && [sAppleA objectForKey:view]) {
        if (faded) {  // else Apple has written since: its value stands
            *alpha = [sAppleA objectForKey:view].doubleValue;
            change = YES;
        }
        [sAppleA removeObjectForKey:view];
    }
    return change;
}

#pragma mark - Placement

static void DNTApply(id provider, BOOL animated) {
    id cutout = [(id<DNTSplitProvider>)provider cutoutLayoutGuide];
    if (![cutout isKindOfClass:[UILayoutGuide class]]) return;
    UIView *foreground = ((UILayoutGuide *)cutout).owningView;
    if (!foreground) return;
    UIScreen *screen = foreground.window.screen;
    const DNTIslandSpan *span = sHasSpan ? &sSpan : NULL;
    // Off screen with an activity: placed on its next regions update or island change. Off screen when
    // the island goes idle: every item we touched gets Apple's values back now (0.3.1), so a status bar
    // that was out of its window at that moment does not keep a fade or shift.
    if (!screen && span) return;

    __unsafe_unretained UIView *views[2][DNTMaxItems];
    DNTItem items[2][DNTMaxItems];
    int counts[2] = { 0, 0 };
    NSArray<UIView *> *subviews = foreground.subviews;
    for (UIView *view in screen ? subviews : @[]) {
        CGRect frame;
        int side = DNTItemSide(view, screen, &frame);
        int s = side < 0 ? 0 : 1;
        if (!side || counts[s] >= DNTMaxItems) continue;
        views[s][counts[s]] = view;
        items[s][counts[s]] = (DNTItem){ CGRectGetMinX(frame), CGRectGetMaxX(frame), DNTMayFade(view, side), 0 };
        counts[s]++;
    }
    double shift[2];
    int faded[2] = { 0, 0 };
    for (int s = 0; s < 2; s++) {
        shift[s] = screen ? DNTPlaceItems(s == 0 ? -1 : 1, items[s], counts[s], CGRectGetWidth(screen.bounds), span) : 0;
    }

    // Every subview: placed items get their side's shift and fade; anything else we touched goes back.
    NSMutableArray<UIView *> *changed = [NSMutableArray array];
    NSMutableArray<NSValue *> *transforms = [NSMutableArray array];
    NSMutableArray<NSNumber *> *alphas = [NSMutableArray array];
    NSMutableString *fadedNames = [NSMutableString string];
    for (UIView *view in subviews) {
        double dx = 0;
        BOOL fade = NO;
        for (int s = 0; s < 2; s++) {
            for (int i = 0; i < counts[s]; i++) {
                if (views[s][i] != view) continue;
                dx = shift[s];
                fade = items[s][i].faded != 0;
                faded[s] += fade;
                if (fade) [fadedNames appendFormat:@" %s", object_getClassName(view)];
            }
        }
        CGAffineTransform transform;
        CGFloat alpha;
        if (!DNTTargets(view, dx, fade, &transform, &alpha)) continue;
        [changed addObject:view];
        [transforms addObject:[NSValue valueWithCGAffineTransform:transform]];
        [alphas addObject:@(alpha)];
    }
    if (!changed.count) return;
    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < changed.count; i++) {
            changed[i].transform = transforms[i].CGAffineTransformValue;
            changed[i].alpha = alphas[i].doubleValue;
        }
    };
    const char *how = "no animation";
    if (!animated || !screen) {
        [UIView performWithoutAnimation:apply];
    } else if (UIView.inheritedAnimationDuration > 0) {
        apply();  // joins the island's animation block
        how = "the island's animation";
    } else {
        [UIView animateWithDuration:kDNTDuration
                              delay:0
             usingSpringWithDamping:1
              initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:nil];
        how = "a 0.4 s spring";
    }
    if (sLogs < DNTLogLimit) {
        sLogs++;
        DNTLog("statusbar: left %{public}+.2f (%{public}d items), right %{public}+.2f (%{public}d items, %{public}d faded), "
               "%{public}lu views by %{public}s, %{public}s %{public}s%{public}s%{public}s",
               shift[0], counts[0], shift[1], counts[1], faded[1], (unsigned long)changed.count, how,
               screen ? "in" : "off screen,", object_getClassName(foreground.window),
               fadedNames.length ? "; faded:" : "", fadedNames.UTF8String);
    }
    if (shift[0] != 0 || shift[1] != 0) DNTDumpOnce(foreground);
}

void DNTStatusBarSetSpan(const DNTIslandSpan *span) {
    if (!sProviders) return;  // hooks not installed
    sHasSpan = span != NULL;
    if (span) sSpan = *span;
    for (id provider in sProviders.allObjects) DNTApply(provider, YES);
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
        if (strong) DNTApply(strong, NO);
    });
}

// Apple added, removed or re-laid out items: place them again on the next main-queue turn, once per
// burst. Only our own views' transform and alpha change, and only if the placement differs.
static void DNTRegionsUpdated(__unsafe_unretained id provider, SEL _cmd) {
    sOriginalRegionsUpdated(provider, _cmd);
    if (![sProviders containsObject:provider] || [sPending containsObject:provider]) return;
    [sPending addObject:provider];
    __weak id weak = provider;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strong = weak;
        if (!strong) return;
        [sPending removeObject:strong];
        DNTApply(strong, YES);
    });
}

// A method the class itself defines, with this encoding, implemented in UIKitCore.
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
        DNTLogError("statusbar: -[_UIStatusBarVisualProvider_Split %{public}s] not as expected (%{public}s)",
                    sel_getName(sel), method ? method_getTypeEncoding(method) : "missing");
        return NULL;
    }
    return method;
}

void DNTInstallStatusBarHook(void) {
    Class split = objc_getClass("_UIStatusBarVisualProvider_Split");
    Method setGuide = DNTOwnUIKitMethod(split, @selector(setCutoutLayoutGuide:), "v24@0:8@16");
    Method getGuide = DNTOwnUIKitMethod(split, @selector(cutoutLayoutGuide), "@16@0:8");
    Method regionsUpdated = DNTOwnUIKitMethod(split, @selector(statusBarRegionsUpdated), "v16@0:8");
    if (!setGuide || !getGuide || !regionsUpdated) {
        DNTLogError("statusbar: notch provider not as expected; status bar native");
        return;
    }
    sDynamicSplit = objc_getClass("_UIStatusBarVisualProvider_DynamicSplit");
    sAppleT = [NSMapTable weakToStrongObjectsMapTable];
    sOurT = [NSMapTable weakToStrongObjectsMapTable];
    sAppleA = [NSMapTable weakToStrongObjectsMapTable];
    struct {
        Method method;
        IMP replacement;
        IMP *original;
    } hooks[] = {
        { regionsUpdated, (IMP)DNTRegionsUpdated, (IMP *)&sOriginalRegionsUpdated },
        { setGuide, (IMP)DNTSetGuide, (IMP *)&sOriginalSetGuide },  // last: it starts placement
    };
    for (size_t i = 0; i < sizeof(hooks) / sizeof(hooks[0]); i++) {
        MSHookMessageEx(split, method_getName(hooks[i].method), hooks[i].replacement, hooks[i].original);
        if (!*hooks[i].original) {
            DNTLogError("statusbar: hook %{public}zu not installed; status bar native", i);
            return;  // sProviders stays nil: nothing is ever placed
        }
    }
    sPending = [NSHashTable weakObjectsHashTable];
    sProviders = [NSHashTable weakObjectsHashTable];
    DNTLog("statusbar: hooks installed");
}
