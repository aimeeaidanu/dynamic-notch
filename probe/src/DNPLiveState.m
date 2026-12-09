#import "DNPLiveState.h"
#import "DNPLog.h"
#import "DNPRuntime.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const NSUInteger kDNPMaxTreeDepth = 6;
static const NSUInteger kDNPMaxTreeNodes = 400;

#pragma mark - Verified getters

// YES if `obj` responds to `name` with a zero-argument method whose return type encoding is
// exactly `expectedReturn`. The method is located without messaging the object.
static BOOL DNPHasGetter(id obj, NSString *name, const char *expectedReturn) {
    NSString *types = DNPMethodTypeEncoding(object_getClass(obj), NSSelectorFromString(name), NO);
    if (!types) return NO;
    @try {
        NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:types.UTF8String];
        return sig.numberOfArguments == 2 && strcmp(sig.methodReturnType, expectedReturn) == 0;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static NSString *DNPDoubleGetter(id obj, NSString *name) {
    if (!DNPHasGetter(obj, name, @encode(double))) return @"(unavailable)";
    double value = ((double (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(name));
    return [NSString stringWithFormat:@"%.3f", value];
}

static NSString *DNPIntegerGetter(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (DNPHasGetter(obj, name, @encode(long long))) {
        return [NSString stringWithFormat:@"%lld", ((long long (*)(id, SEL))objc_msgSend)(obj, sel)];
    }
    if (DNPHasGetter(obj, name, @encode(unsigned long long))) {
        return [NSString stringWithFormat:@"%llu", ((unsigned long long (*)(id, SEL))objc_msgSend)(obj, sel)];
    }
    return @"(unavailable)";
}

static id DNPObjectGetter(id obj, NSString *name) {
    if (!obj || !DNPHasGetter(obj, name, @encode(id))) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(name));
}

static NSString *DNPRectGetter(id obj, NSString *name) {
    if (!obj || !DNPHasGetter(obj, name, @encode(CGRect))) return @"(unavailable)";
    CGRect rect = ((CGRect (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(name));
    return NSStringFromCGRect(rect);
}

static NSString *DNPInsetsGetter(id obj, NSString *name) {
    if (!DNPHasGetter(obj, name, @encode(UIEdgeInsets))) return @"(unavailable)";
    UIEdgeInsets insets = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(name));
    return NSStringFromUIEdgeInsets(insets);
}

#pragma mark - Ivars

static NSRegularExpression *DNPInterestingIvarFilter(void) {
    static NSRegularExpression *filter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        filter = [NSRegularExpression regularExpressionWithPattern:@"aperture|jindo|banner|island|curtain|sensor"
                                                           options:NSRegularExpressionCaseInsensitive
                                                             error:nil];
    });
    return filter;
}

// Logs object-typed ivars whose name matches the filter: the declared type and whether the slot is
// set. The slot is read as a raw word (never dereferenced, never retained) because assign /
// __unsafe_unretained ivars may hold dangling pointers. The pointer value itself is not logged:
// heap addresses add nothing to the analysis.
static void DNPLogInterestingIvars(id obj, NSString *label) {
    if (!obj) return;
    NSRegularExpression *filter = DNPInterestingIvarFilter();
    NSUInteger matched = 0;
    for (Class cls = object_getClass(obj); cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *cName = ivar_getName(ivars[i]);
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!cName || !type) continue;
            NSString *name = @(cName);
            if (!name || ![filter firstMatchInString:name options:0 range:NSMakeRange(0, name.length)]) continue;
            matched++;
            if (type[0] == '@') {
                void *raw = *(void *const *)((const char *)(__bridge const void *)obj + ivar_getOffset(ivars[i]));
                DNPLog(@"   %@.%@ (%s) = %@", label, name, type, raw ? @"set" : @"nil");
            } else {
                DNPLog(@"   %@.%@ (%s) [non-object, not read]", label, name, type);
            }
        }
        free(ivars);
    }
    if (!matched) DNPLog(@"   %@: no matching ivars", label);
}

#pragma mark - Views

static NSString *DNPDescribeView(UIView *view) {
    return [NSString stringWithFormat:@"%s frame=%@ hidden=%d alpha=%.2f clips=%d",
            object_getClassName(view), NSStringFromCGRect(view.frame), view.hidden, view.alpha,
            view.clipsToBounds];
}

static void DNPLogViewTree(UIView *view, NSUInteger depth, NSUInteger *nodes) {
    if (*nodes >= kDNPMaxTreeNodes) return;
    (*nodes)++;
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    DNPLogDetail(@"   %@%@", indent, DNPDescribeView(view));
    if (depth >= kDNPMaxTreeDepth) {
        if (view.subviews.count) DNPLogDetail(@"   %@  ... %lu subviews not shown", indent, (unsigned long)view.subviews.count);
        return;
    }
    for (UIView *subview in view.subviews) DNPLogViewTree(subview, depth + 1, nodes);
}

static BOOL DNPIsApertureObject(id obj) {
    NSString *name = @(object_getClassName(obj));
    if (!name) return NO;
    return [name rangeOfString:@"aperture" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

#pragma mark - Sections

static void DNPLogScreen(void) {
    DNPLogSection(@"Screen");
    UIScreen *screen = UIScreen.mainScreen;
    DNPLog(@"bounds=%@ nativeBounds=%@ scale=%.1f nativeScale=%.1f",
           NSStringFromCGRect(screen.bounds), NSStringFromCGRect(screen.nativeBounds), screen.scale,
           screen.nativeScale);
    DNPLog(@"_displayCornerRadius=%@ _peripheryInsets=%@", DNPDoubleGetter(screen, @"_displayCornerRadius"),
           DNPInsetsGetter(screen, @"_peripheryInsets"));
    DNPLog(@"_artworkSubtype=%@ (stock iPhone14,7 expected 2532; 2556 = 14 Pro)",
           DNPIntegerGetter(screen, @"_artworkSubtype"));
    // The exclusion area decides the status bar layout in every app: a y > 0 rect selects the
    // island (DynamicSplit) provider, a y == 0 notch rect selects Split*. Expected notch:
    // {{114.333, 0}, {161.333, 33.667}}.
    id exclusion = DNPObjectGetter(screen, @"_exclusionArea");
    DNPLog(@"_exclusionArea=%s rect=%@", exclusion ? object_getClassName(exclusion) : "nil",
           DNPRectGetter(exclusion, @"rect"));
}

static BOOL DNPLogScenesAndWindows(void) {
    DNPLogSection(@"Scenes and windows");
    BOOL foundApertureWindow = NO;
    NSArray<UIScene *> *scenes = UIApplication.sharedApplication.connectedScenes.allObjects;
    DNPLog(@"%lu connected scenes", (unsigned long)scenes.count);
    for (UIScene *scene in scenes) {
        NSString *sceneLabel = [NSString stringWithFormat:@"%s(%@)", object_getClassName(scene),
                                scene.session.role];
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            DNPLog(@"scene %@ (not a window scene)", sceneLabel);
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        DNPLog(@"scene %@ windows=%lu", sceneLabel, (unsigned long)windowScene.windows.count);
        DNPLogInterestingIvars(windowScene, @"scene");
        for (UIWindow *window in windowScene.windows) {
            BOOL aperture = DNPIsApertureObject(window);
            DNPLog(@"  %@window %s frame=%@ level=%.1f hidden=%d alpha=%.2f rootVC=%s",
                   aperture ? @"[APERTURE] " : @"", object_getClassName(window), NSStringFromCGRect(window.frame),
                   window.windowLevel, window.hidden, window.alpha,
                   window.rootViewController ? object_getClassName(window.rootViewController) : "nil");
            if (!aperture) continue;
            foundApertureWindow = YES;
            DNPLogInterestingIvars(window.rootViewController, @"    rootVC");
            DNPLogDetail(@"-- view tree of %s (depth <= %lu)", object_getClassName(window),
                         (unsigned long)kDNPMaxTreeDepth);
            NSUInteger nodes = 0;
            DNPLogViewTree(window, 0, &nodes);
        }
    }
    return foundApertureWindow;
}

BOOL DNPLogLiveState(void) {
    if (!NSThread.isMainThread) {  // never assert inside SpringBoard; just refuse
        DNPLog(@"live state skipped: not on the main thread");
        return NO;
    }
    DNPLogScreen();
    BOOL found = DNPLogScenesAndWindows();
    DNPLogSection(@"SpringBoard application object");
    DNPLogInterestingIvars(UIApplication.sharedApplication, @"SpringBoard");
    return found;
}
