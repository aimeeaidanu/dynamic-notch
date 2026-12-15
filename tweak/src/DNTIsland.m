#import "DNTIsland.h"
#import "DNTIslandRules.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import "DNTStatusBar.h"

static NSHashTable<UIView *> *sContainers;  // weak: every container laid out so far
static DNTIslandSpan sLast;
static BOOL sHadSpan, sPublished;
static int sLogs;
enum { DNTIslandLogLimit = 100 };

// 0.3.7 diagnostic (RESEARCH.md §8.43), once per launch: the first expanded island (taller than the status
// bar), listed with its subviews: class, screen frame, alpha, clipping, a mask, and for labels only the text
// length and the width the text wants (never the text). For the expanded call, whose speaker button sits
// under the notch with a round bite: does SpringBoard draw anything there, or only the call's scene?
static BOOL sExpandedDumped;
enum { DNTDumpLines = 60, DNTDumpDepth = 14 };

static void DNTDumpView(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= DNTDumpLines || depth > DNTDumpDepth || view.hidden) return;
    CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
    if (!CGRectIsEmpty(frame)) {  // an empty view is not listed, but its subviews are
        (*lines)++;
        NSString *label = @"";
        if ([view isKindOfClass:[UILabel class]]) {
            UILabel *l = (UILabel *)view;
            label = [NSString stringWithFormat:@" label %lu chars, wants %.1f", (unsigned long)l.text.length,
                                               l.intrinsicContentSize.width];
        }
        CALayer *mask = view.layer.mask;
        DNTLog("island:   %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f a %{public}.2f%{public}s%{public}s%{public}s%{public}@",
               depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
               CGRectGetMaxY(frame), view.alpha, view.clipsToBounds ? " clips" : "", mask ? " mask " : "",
               mask ? object_getClassName(mask) : "", label);
    }
    for (UIView *sub in view.subviews) DNTDumpView(sub, screen, depth + 1, lines);
}

static void DNTDumpExpanded(UIView *container) {
    sExpandedDumped = YES;
    __weak UIView *weakContainer = container;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = weakContainer;
        UIScreen *screen = view.window.screen;
        if (!screen || view.hidden) return;
        DNTLog("island: expanded island subviews (once)");
        int lines = 0;
        DNTDumpView(view, screen, 0, &lines);
    });
}

static const char *DNTStateName(DNTIslandState state) {
    switch (state) {
        case DNTIslandIdle: return "idle";
        case DNTIslandActive: return "activity";
        case DNTIslandTransient: return "transient, status bar unchanged";
        default: return "none";
    }
}

void DNTIslandNoteLayout(UIView *container) {
    if (!sContainers) sContainers = [NSHashTable weakObjectsHashTable];
    [sContainers addObject:container];
    DNTIslandSpan span = { INFINITY, -INFINITY, 0 };
    for (UIView *view in sContainers) {
        UIScreen *screen = view.window.screen;
        if (!screen || view.hidden || view.alpha < 0.01) continue;
        CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
        if (CGRectIsEmpty(frame) || CGRectGetMinY(frame) >= DNTIslandBand) continue;  // below the status bar
        if (CGRectGetHeight(frame) > DNTIslandBand) {  // expanded: covers the whole status bar
            if (!sExpandedDumped) DNTDumpExpanded(view);
            continue;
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
    DNTStatusBarSetSpan(state == DNTIslandActive ? &span : NULL);
}
