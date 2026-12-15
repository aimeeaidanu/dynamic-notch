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

// 0.3.6 diagnostic (RESEARCH.md §8.42), once per launch: the first island that starts left of x 53.5 (the
// 310 pt charging or Focus alert) is listed with its subviews: class, screen frame, alpha, clipping, and
// for labels only the text length and the width the text wants (never the text).
static BOOL sWideDumped;
enum { DNTDumpLines = 48, DNTDumpDepth = 9 };

static void DNTDumpView(UIView *view, UIScreen *screen, int depth, int *lines) {
    if (*lines >= DNTDumpLines || depth > DNTDumpDepth || view.hidden) return;
    CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
    if (CGRectIsEmpty(frame)) return;
    (*lines)++;
    NSString *label = @"";
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)view;
        label = [NSString stringWithFormat:@" label %lu chars, wants %.1f", (unsigned long)l.text.length,
                                           l.intrinsicContentSize.width];
    }
    DNTLog("island:   %{public}d %{public}s x %{public}.1f–%{public}.1f y %{public}.1f–%{public}.1f a %{public}.2f%{public}s%{public}@",
           depth, object_getClassName(view), CGRectGetMinX(frame), CGRectGetMaxX(frame), CGRectGetMinY(frame),
           CGRectGetMaxY(frame), view.alpha, view.clipsToBounds ? " clips" : "", label);
    for (UIView *sub in view.subviews) DNTDumpView(sub, screen, depth + 1, lines);
}

static void DNTDumpWide(void) {
    if (sWideDumped) return;
    sWideDumped = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        for (UIView *view in sContainers) {
            UIScreen *screen = view.window.screen;
            if (!screen || view.hidden) continue;
            CGRect frame = [view convertRect:view.bounds toCoordinateSpace:screen.coordinateSpace];
            if (CGRectGetMinX(frame) >= 53.5 || CGRectGetMinY(frame) >= DNTIslandBand) continue;
            DNTLog("island: wide island subviews (once)");
            int lines = 0;
            DNTDumpView(view, screen, 0, &lines);
            return;
        }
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
    if (state == DNTIslandActive && span.minX < 53.5) DNTDumpWide();
    if (state == DNTIslandTransient) return;
    DNTStatusBarSetSpan(state == DNTIslandActive ? &span : NULL);
}
