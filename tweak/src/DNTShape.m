#import "DNTShape.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import "DNTMetricsLog.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// The visible island is not drawn inside the container's own subview tree: SBSystemApertureViewController
// re-parents each container's background views into its shared _containerBackgroundParent and
// _containerSubBackgroundParent (test 9, RESEARCH.md §8.22). So the shape is applied to the layer trees
// of the container's background ivars, wherever they are parented. _contentView (element content) is
// never touched.
//
// While the island is attached to the top edge over the notch (0.2.2, RESEARCH.md §8.23):
// - every rounded background layer keeps Apple's radius and curve on the bottom corners only;
// - three black pieces inside _backgroundGroupingView (below Apple's black fill) extend it to the screen
//   edge and add concave "ears" like the physical notch's. They are subviews, so they move with
//   Apple's own animations of that view, and their frames are set in the same layout pass as Apple's;
// - the key lines and shadow get a band mask that hides their top band, so the outline and shadow
//   start where the ears meet the island's sides.
// A detached island (the minimal one in the ear) keeps all four corners; its pieces fade out.
typedef void (*DNTLayoutIMP)(__unsafe_unretained UIView *, SEL);

@interface DNTNotchPieceView : UIView
@end

@implementation DNTNotchPieceView
+ (Class)layerClass {
    return [CAShapeLayer class];
}
@end

enum { DNTPieceBar = 0x444E5401, DNTPieceLeftEar, DNTPieceRightEar };
static NSString *const kDNTBandMaskName = @"DNTNotchBand";

// Each attached side is three sections, like the physical notch (0.2.3, RESEARCH.md §8.24): a concave
// top ear, a straight edge, and Apple's convex bottom corner with a smaller radius. Both radii follow the
// island's height and are capped so the straight edge always separates them (no S-curve). Compact
// (33.667 pt): ear 6, straight 15.5, bottom 12.1. Expanded (82 pt): ear 6, straight 46.5, bottom 29.5.
static const CGFloat kDNTEarRatio = 0.18, kDNTEarMax = 6.0;
static const CGFloat kDNTBottomRatio = 0.36;
// How far the bar reaches above the screen edge, so transforms and bounces never uncover the top.
static const CGFloat kDNTOverscan = 24.0;
// Overlap between adjacent black pieces, so anti-aliased edges never leave a seam.
static const CGFloat kDNTSeam = 1.0;

enum { DNTLayerMaxDepth = 5, DNTFrameLogSlots = 24, DNTDumpMaxLines = 48 };

static const char *const kDNTBackgroundIvars[] = {
    "_backgroundGroupingView", "_subBackgroundGroupingView", "_blobEnablingBlackFillView", "_gainMapView",
    "_contentClippingView", "_darkBkgKeyLineView", "_lightBkgKeyLineView", "_shadowView",
};
enum { DNTBackgroundIvarCount = sizeof(kDNTBackgroundIvars) / sizeof(kDNTBackgroundIvars[0]) };
enum { DNTIvarGrouping = 0, DNTIvarBlackFill = 2, DNTIvarDarkKeyLine = 5, DNTIvarLightKeyLine = 6, DNTIvarShadow = 7 };

// A top edge within this distance of the screen edge counts as attached: Apple's touch-down squish
// insets the island by 4 pt (test 9), and the corners should not flip during it.
static const CGFloat kDNTAttachedTop = 5.0;

static DNTLayoutIMP sOriginalLayout;
static Ivar sContentViewIvar;
static Ivar sBackgroundIvars[DNTBackgroundIvarCount];
static CGSize sLoggedSizes[DNTFrameLogSlots];
static int sLoggedSizeCount;
static BOOL sDumped;
static int sDumpLines;

static const CACornerMask kDNTAllCorners =
    kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
static const CACornerMask kDNTBottomCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

static UIView *DNTBackgroundView(UIView *container, int index) {
    UIView *view = sBackgroundIvars[index] ? object_getIvar(container, sBackgroundIvars[index]) : nil;
    return [view isKindOfClass:[UIView class]] ? view : nil;
}

typedef struct {
    CALayer *content;   // element content: never touched
    CALayer *keep;      // the container's own layer: keeps Apple's radius, the reference for the rest
    CACornerMask mask;
    CGFloat radius;     // bottom radius for a layer of the island's height
    CGSize size;        // the island's size
} DNTCorners;

// Only the island's own silhouette layers: rounded, and within 6 pt of the island's size in both
// directions (fill −1.3, key lines +3.3, shadow −2; test 10). Smaller rounded layers that may sit in
// these trees keep Apple's shape.
static const CGFloat kDNTSilhouetteSlack = 6.0;

// Every rounded layer (and rounded mask layer) of a background view; stops at the element content.
// Apple's layers are concentric with the island (radius + half their extra height: key lines +1.667,
// fill −0.667, shadow −1), so each keeps that offset from the new radius.
static void DNTApplyCorners(CALayer *layer, const DNTCorners *c, int depth) {
    if (!layer || layer == c->content || depth > DNTLayerMaxDepth) return;
    CGSize size = layer.bounds.size;
    if (layer.cornerRadius > 0 && fabs(size.width - c->size.width) <= kDNTSilhouetteSlack &&
        fabs(size.height - c->size.height) <= kDNTSilhouetteSlack) {
        if (layer.maskedCorners != c->mask) layer.maskedCorners = c->mask;
        if (layer != c->keep) {
            CGFloat radius = MAX(0.5, c->radius + (size.height - c->size.height) / 2);
            if (fabs(layer.cornerRadius - radius) > 0.01) layer.cornerRadius = radius;
        }
    }
    DNTApplyCorners(layer.mask, c, depth + 1);
    for (CALayer *sublayer in layer.sublayers) DNTApplyCorners(sublayer, c, depth + 1);
}

// One-time description of the background layers, in case a layer draws the silhouette another way.
static void DNTDumpLayer(CALayer *layer, CALayer *content, int depth, const char *role) {
    if (!layer || layer == content || depth > 3 || sDumpLines >= DNTDumpMaxLines) return;
    sDumpLines++;
    NSString *filters = layer.filters.count ? [layer.filters componentsJoinedByString:@" "] : @"";
    DNTLog("shape: layer %{public}.*s%{public}s%{public}s %{public}.1fx%{public}.1f r %{public}.3f %{public}s mc %{public}lu "
           "clip %{public}d mask %{public}s shadow %{public}.2f%{public}s filters %{public}.160s",
           depth * 2, "          ", role, NSStringFromClass([layer class]).UTF8String, layer.bounds.size.width,
           layer.bounds.size.height, layer.cornerRadius, layer.cornerCurve.UTF8String,
           (unsigned long)layer.maskedCorners, layer.masksToBounds,
           layer.mask ? NSStringFromClass([layer.mask class]).UTF8String : "-", layer.shadowOpacity,
           layer.shadowPath ? " path" : "", filters.UTF8String);
    DNTDumpLayer(layer.mask, content, depth + 1, "(mask) ");
    for (CALayer *sublayer in layer.sublayers) DNTDumpLayer(sublayer, content, depth + 1, "");
}

static void DNTDumpBackground(UIView *container, CALayer *content) {
    sDumped = YES;
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = DNTBackgroundView(container, i);
        if (!view) continue;
        UIView *parent = view.superview;
        DNTLog("shape: %{public}s %{public}s in %{public}s (in container: %{public}d, parent filters %{public}.160s)",
               kDNTBackgroundIvars[i], NSStringFromClass([view class]).UTF8String,
               parent ? NSStringFromClass([parent class]).UTF8String : "-", [view isDescendantOfView:container],
               parent.layer.filters.count ? [parent.layer.filters componentsJoinedByString:@" "].UTF8String : "");
        DNTDumpLayer(view.layer, content, 1, "");
    }
}

// Main thread (layoutSubviews). Each distinct container size once, up to DNTFrameLogSlots.
static void DNTLogFrame(CGRect frame, CGFloat radius) {
    CGSize size = CGSizeMake(round(frame.size.width * 2) / 2, round(frame.size.height * 2) / 2);
    for (int i = 0; i < sLoggedSizeCount; i++) {
        if (CGSizeEqualToSize(sLoggedSizes[i], size)) return;
    }
    if (sLoggedSizeCount >= DNTFrameLogSlots) return;
    sLoggedSizes[sLoggedSizeCount++] = size;
    DNTLog("shape: island {{%{public}.3f, %{public}.3f}, {%{public}.3f, %{public}.3f}} corner radius %{public}.3f",
           frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, radius);
}

// Concave ear, in a (e + seam) × e piece: black between the screen edge, the island's side and a
// quarter circle tangent to both. The seam column overlaps the island.
static CGPathRef DNTCreateEarPath(BOOL left, CGFloat e) {
    const CGFloat k = 0.5523 * e, w = e + kDNTSeam;
    CGMutablePathRef path = CGPathCreateMutable();
    if (left) {
        CGPathMoveToPoint(path, NULL, 0, 0);
        CGPathAddLineToPoint(path, NULL, w, 0);
        CGPathAddLineToPoint(path, NULL, w, e);
        CGPathAddLineToPoint(path, NULL, e, e);
        CGPathAddCurveToPoint(path, NULL, e, e - k, k, 0, 0, 0);
    } else {
        CGPathMoveToPoint(path, NULL, 0, 0);
        CGPathAddLineToPoint(path, NULL, w, 0);
        CGPathAddCurveToPoint(path, NULL, w - k, 0, kDNTSeam, e - k, kDNTSeam, e);
        CGPathAddLineToPoint(path, NULL, 0, e);
    }
    CGPathCloseSubpath(path);
    return path;
}

static UIView *DNTPiece(UIView *grouping, NSInteger tag, UIColor *color) {
    for (UIView *view in grouping.subviews) {
        if (view.tag == tag && [view isKindOfClass:[DNTNotchPieceView class]]) return view;
    }
    __block UIView *piece = nil;
    [UIView performWithoutAnimation:^{
        piece = [[DNTNotchPieceView alloc] initWithFrame:CGRectZero];
        piece.tag = tag;
        piece.userInteractionEnabled = NO;
        piece.alpha = 0;
        // Follow Apple's own animated resizes of the grouping view: the bar stretches, the right ear
        // rides the right edge, everything stays pinned to the top.
        UIViewAutoresizing pinTop = UIViewAutoresizingFlexibleBottomMargin;
        piece.autoresizingMask = tag == DNTPieceBar        ? pinTop | UIViewAutoresizingFlexibleWidth
                                 : tag == DNTPieceRightEar ? pinTop | UIViewAutoresizingFlexibleLeftMargin
                                                           : pinTop;
        CAShapeLayer *layer = (CAShapeLayer *)piece.layer;
        if (tag == DNTPieceBar) {
            piece.backgroundColor = color;
        } else {
            layer.fillColor = color.CGColor;
        }
        [grouping insertSubview:piece atIndex:0];  // below Apple's black fill
    }];
    return piece;
}

// The ear path is static (paths don't follow UIKit animations); rebuilt only when the radius changes.
static void DNTSetEar(UIView *ear, CGFloat radius) {
    CAShapeLayer *layer = (CAShapeLayer *)ear.layer;
    if (layer.path && fabs(CGPathGetBoundingBox(layer.path).size.height - radius) < 0.01) return;
    CGPathRef path = DNTCreateEarPath(ear.tag == DNTPieceLeftEar, radius);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.path = path;
    [CATransaction commit];
    CGPathRelease(path);
}

static void DNTSetPiece(UIView *piece, CGRect frame, CGFloat alpha) {
    if (!CGRectEqualToRect(piece.frame, frame)) piece.frame = frame;
    if (piece.alpha != alpha) piece.alpha = alpha;
}

// The top extension and ears, in _backgroundGroupingView's coordinates. `top` is the screen edge.
static void DNTLayoutPieces(UIView *container, UIScreen *screen, BOOL attached, CGFloat ear) {
    UIView *grouping = DNTBackgroundView(container, DNTIvarGrouping);
    if (!grouping) return;
    BOOL exists = NO;
    for (UIView *view in grouping.subviews) exists |= [view isKindOfClass:[DNTNotchPieceView class]];
    if (!attached && !exists) return;
    UIColor *color = DNTBackgroundView(container, DNTIvarBlackFill).backgroundColor ?: UIColor.blackColor;
    UIView *bar = DNTPiece(grouping, DNTPieceBar, color);
    UIView *left = DNTPiece(grouping, DNTPieceLeftEar, color);
    UIView *right = DNTPiece(grouping, DNTPieceRightEar, color);
    CGRect island = [container convertRect:container.bounds toView:grouping];
    CGFloat top = [grouping convertPoint:CGPointZero fromCoordinateSpace:screen.coordinateSpace].y;
    CGFloat barTop = MIN(top, CGRectGetMinY(island)) - kDNTOverscan;
    CGFloat alpha = attached ? 1 : 0;
    DNTSetPiece(bar, CGRectMake(CGRectGetMinX(island), barTop, CGRectGetWidth(island),
                                CGRectGetMinY(island) + 2 * kDNTSeam - barTop), alpha);
    DNTSetEar(left, ear);
    DNTSetEar(right, ear);
    DNTSetPiece(left, CGRectMake(CGRectGetMinX(island) - ear, top, ear + kDNTSeam, ear), alpha);
    DNTSetPiece(right, CGRectMake(CGRectGetMaxX(island) - kDNTSeam, top, ear + kDNTSeam, ear), alpha);
}

// Key lines and shadow: while attached, a mask hides everything above the ears' lower end.
static void DNTLayoutBand(UIView *container, UIScreen *screen, BOOL attached, CGFloat ear) {
    static const int views[] = { DNTIvarDarkKeyLine, DNTIvarLightKeyLine, DNTIvarShadow };
    for (size_t i = 0; i < sizeof(views) / sizeof(views[0]); i++) {
        UIView *view = DNTBackgroundView(container, views[i]);
        CALayer *mask = view.layer.mask;
        BOOL ours = [mask.name isEqualToString:kDNTBandMaskName];
        if (!view || (mask && !ours)) continue;  // never replace a mask Apple set
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!attached) {
            if (ours) view.layer.mask = nil;
        } else {
            if (!ours) {
                mask = [CALayer layer];
                mask.name = kDNTBandMaskName;
                mask.backgroundColor = UIColor.blackColor.CGColor;
                view.layer.mask = mask;
            }
            CGPoint edge = [view convertPoint:CGPointZero fromCoordinateSpace:screen.coordinateSpace];
            CGFloat y = edge.y + ear;
            CGRect frame = CGRectMake(-2000, y, 6000, 6000);  // wider and taller than any island
            if (!CGRectEqualToRect(mask.frame, frame)) mask.frame = frame;
        }
        [CATransaction commit];
    }
}

static void DNTContainerLayout(__unsafe_unretained UIView *container, SEL _cmd) {
    sOriginalLayout(container, _cmd);
    if (!DNTLatchIsYes() || !container.window) return;
    DNTLogLayoutMetricsOnce();
    UIScreen *screen = container.window.screen;
    if (!screen) return;
    CGRect frame = [container convertRect:container.bounds toCoordinateSpace:screen.coordinateSpace];
    DNTLogFrame(frame, container.layer.cornerRadius);
    UIView *contentView = object_getIvar(container, sContentViewIvar);
    CALayer *content = [contentView isKindOfClass:[UIView class]] ? contentView.layer : nil;
    // Attached to the top edge over the notch: not the detached minimal island in the ear.
    CGFloat notchX = CGRectGetMidX(screen.bounds);
    BOOL attached = CGRectGetMinY(frame) <= kDNTAttachedTop && CGRectGetMinX(frame) < notchX &&
                    CGRectGetMaxX(frame) > notchX;
    // Apple's radius is half the island's height (tests 9–10); detached, every layer gets it back.
    CGFloat height = CGRectGetHeight(container.bounds), native = container.layer.cornerRadius;
    CGFloat ear = MIN(kDNTEarMax, kDNTEarRatio * height);
    DNTCorners corners = { content, container.layer, attached ? kDNTBottomCorners : kDNTAllCorners,
                           attached ? MIN(native, kDNTBottomRatio * height) : native, container.bounds.size };
    DNTApplyCorners(container.layer, &corners, 0);
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = DNTBackgroundView(container, i);
        if (view) DNTApplyCorners(view.layer, &corners, 0);
    }
    DNTLayoutPieces(container, screen, attached, ear);
    DNTLayoutBand(container, screen, attached, ear);
    if (attached && !sDumped && frame.size.width > 200) DNTDumpBackground(container, content);
}

static Ivar DNTObjectIvar(Class cls, const char *name) {
    Ivar ivar = class_getInstanceVariable(cls, name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return type && type[0] == '@' ? ivar : NULL;
}

void DNTInstallShapeHook(uintptr_t springBoardBase) {
    Class cls = objc_getClass("SBSystemApertureContainerView");
    SEL sel = @selector(layoutSubviews);
    Method method = NULL;
    unsigned int count = 0;
    Method *methods = cls ? class_copyMethodList(cls, &count) : NULL;  // own method, not UIView's
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) method = methods[i];
    }
    free(methods);
    Ivar contentIvar = cls ? DNTObjectIvar(cls, "_contentView") : NULL;
    Ivar groupingIvar = cls ? DNTObjectIvar(cls, "_backgroundGroupingView") : NULL;
    Dl_info info;
    IMP imp = method ? method_getImplementation(method) : NULL;
    if (!method || strcmp(method_getTypeEncoding(method), "v16@0:8") != 0 || !contentIvar || !groupingIvar ||
        !imp || !dladdr((const void *)imp, &info) || (uintptr_t)info.dli_fbase != springBoardBase) {
        DNTLogError("shape: SBSystemApertureContainerView layout or ivars not as expected; native shape");
        return;
    }
    sContentViewIvar = contentIvar;
    int found = 0;
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        sBackgroundIvars[i] = DNTObjectIvar(cls, kDNTBackgroundIvars[i]);
        found += sBackgroundIvars[i] != NULL;
    }
    MSHookMessageEx(cls, sel, (IMP)DNTContainerLayout, (IMP *)&sOriginalLayout);
    if (!sOriginalLayout) {
        DNTLogError("shape: hook not installed; native shape");
        return;
    }
    DNTLog("shape: notch corners installed (%d of %d background views)", found, DNTBackgroundIvarCount);
}
