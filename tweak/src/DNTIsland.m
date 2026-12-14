#import "DNTIsland.h"
#import "DNTIslandRules.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import "DNTStatusBar.h"

static NSHashTable<UIView *> *sContainers;  // weak: every container laid out so far
static DNTIslandSpan sLast;
static BOOL sHadSpan, sPublished;
static int sLogs;
enum { DNTIslandLogLimit = 40 };

static const char *DNTStateName(DNTIslandState state) {
    switch (state) {
        case DNTIslandIdle: return "idle";
        case DNTIslandActive: return "activity";
        case DNTIslandTransient: return "transient, status bar unchanged";
        default: return "none";
    }
}

// A running size or position animation on the container or its first two levels of subviews (Apple's
// island transition), if any.
static CAAnimation *DNTFindTiming(UIView *view, int depth) {
    CALayer *layer = view.layer;
    for (NSString *key in layer.animationKeys) {
        CAAnimation *animation = [layer animationForKey:key];
        if (![animation isKindOfClass:[CABasicAnimation class]]) continue;
        NSString *path = ((CABasicAnimation *)animation).keyPath;
        if ([path hasPrefix:@"bounds"] || [path hasPrefix:@"position"]) return animation;
    }
    if (depth >= 2) return nil;
    for (UIView *sub in view.subviews) {
        CAAnimation *found = DNTFindTiming(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

void DNTIslandNoteLayout(UIView *container) {
    if (!sContainers) sContainers = [NSHashTable weakObjectsHashTable];
    [sContainers addObject:container];
    DNTIslandSpan span = { INFINITY, -INFINITY, 0 };
    for (UIView *view in sContainers) {
        UIScreen *screen = view.window.screen;
        if (!screen || view.hidden || view.alpha < 0.01) continue;
        CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
        if (CGRectIsEmpty(frame) || CGRectGetMinY(frame) >= DNTIslandBand || CGRectGetHeight(frame) > DNTIslandBand) {
            continue;  // expanded (covers the whole status bar) or below it
        }
        span.minX = fmin(span.minX, CGRectGetMinX(frame));
        span.maxX = fmax(span.maxX, CGRectGetMaxX(frame));
        span.maxY = fmax(span.maxY, CGRectGetMaxY(frame));
    }
    BOOL any = span.maxX > span.minX;
    if (sPublished && any == sHadSpan &&
        (!any || (fabs(span.minX - sLast.minX) < 0.01 && fabs(span.maxX - sLast.maxX) < 0.01 &&
                  fabs(span.maxY - sLast.maxY) < 0.01))) {
        return;  // nothing new; the status bars follow their own item changes (DNTStatusBar)
    }
    sPublished = YES;
    sHadSpan = any;
    sLast = span;
    DNTIslandState state = DNTClassifySpan(any ? &span : NULL, DNTNotchX, DNTNotchX + DNTNotchWidth, DNTNotchHeight);
    if (sLogs < DNTIslandLogLimit) {
        sLogs++;
        if (any) {
            DNTLog("island: span x %{public}.2f–%{public}.2f, bottom %{public}.2f: %{public}s", span.minX, span.maxX,
                   span.maxY, DNTStateName(state));
        } else {
            DNTLog("island: no compact island in the status bar");
        }
    }
    if (state == DNTIslandTransient) return;
    DNTStatusBarSetSpan(state == DNTIslandActive ? &span : NULL, DNTFindTiming(container, 0));
}
