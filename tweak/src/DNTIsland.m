#import "DNTIsland.h"
#import "DNTIslandRules.h"
#import "DNTLog.h"
#import <notify.h>

static NSHashTable<UIView *> *sContainers;  // weak: every container laid out since activation
static uint64_t sPublished;
static BOOL sActive;
static int sLogs;
enum { DNTIslandLogLimit = 24 };

static void DNTIslandPublish(uint64_t state) {
    int token;
    if (notify_register_check(DNTIslandNotifyName, &token) != NOTIFY_STATUS_OK) {
        DNTLogError("island: notify registration failed; status bars stay native");
        return;
    }
    uint32_t status = notify_set_state(token, state);
    notify_cancel(token);
    if (status != NOTIFY_STATUS_OK) {
        DNTLogError("island: notify state not set (%{public}u)", status);
        return;
    }
    sPublished = state;
    notify_post(DNTIslandNotifyName);
}

void DNTIslandClear(void) {
    DNTIslandPublish(0);
}

void DNTIslandActivate(void) {
    sContainers = [NSHashTable weakObjectsHashTable];
    sActive = YES;
    DNTIslandPublish(DNTIslandEncode(1, NULL));
}

void DNTIslandNoteLayout(UIView *container) {
    if (!sActive) return;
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
    uint64_t state = DNTIslandEncode(1, any ? &span : NULL);
    if (state == sPublished) return;
    DNTIslandPublish(state);
    if (sLogs < DNTIslandLogLimit) {
        sLogs++;
        if (any) DNTLog("island: span x %{public}.2f–%{public}.2f, bottom %{public}.2f", span.minX, span.maxX, span.maxY);
        else DNTLog("island: no compact island in the status bar");
    }
}
