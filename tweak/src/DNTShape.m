#import "DNTShape.h"
#import "DNTEnable.h"
#import "DNTIsland.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// The notch silhouette (RESEARCH.md §8.22–§8.27). SBSystemApertureViewController re-parents each
// container's background views into shared parents, so the shape works on the container's background
// ivars wherever they are parented. Element content (_contentView) is never touched.
//
// Reference: the physical notch. Apple's iPhone X notch template is 30 pt tall with 6 pt concave top
// corners and 20 pt convex bottom corners, all circular; scaled to this notch's measured 33.667 pt
// height that is 6.733 and 22.444 pt, leaving a 4.49 pt straight side. While the island is attached to
// the top edge over the notch, each side is exactly that, at every width and height:
//   1. a concave circular ear, tangent to the screen edge and to the fill's side (a black piece);
//   2. the fill's straight side;
//   3. a circular bottom corner of the notch's radius.
// Core Animation limits a radius to half the layer's height, and the island is only 33.667 pt tall, so
// Apple's island-sized background views (fill, gain map, key lines, shadow) are extended 24 pt above the
// screen edge: the top is covered, and the bottom corners can take the notch's radius. Each keeps its
// concentric offset (half its extra width). Frames are set in Apple's layout pass, so they animate with it.
// The key lines and shadow fade in below the ears (gradient mask).
// A detached island (the minimal one in the ear) gets Apple's frames, radii and curve back.
typedef void (*DNTLayoutIMP)(__unsafe_unretained UIView *, SEL);

@interface DNTNotchPieceView : UIView
@end

@implementation DNTNotchPieceView
+ (Class)layerClass {
    return [CAShapeLayer class];
}
@end

enum { DNTPieceLeftEar = 0x444E5402, DNTPieceRightEar };
static NSString *const kDNTBandMaskName = @"DNTNotchBand";

// Physical notch reference (iPhone X template, scaled by the measured notch height, DNTRules.h).
static const CGFloat kDNTTemplateHeight = 30.0, kDNTTemplateEar = 6.0, kDNTTemplateBottom = 20.0;
static const CGFloat kDNTOverscan = 24.0;        // background extension above the island's top
static const CGFloat kDNTSeam = 1.0;             // ear overlap onto the fill, so no anti-aliased seam
static const CGFloat kDNTAttachedTop = 5.0;      // Apple's touch-down squish insets the island 4 pt
static const CGFloat kDNTSilhouetteSlack = 6.0;  // island-sized layers: fill −1.3 … key lines +3.3

enum { DNTLayerMaxDepth = 5 };

static const char *const kDNTBackgroundIvars[] = {
    "_backgroundGroupingView", "_subBackgroundGroupingView", "_blobEnablingBlackFillView", "_gainMapView",
    "_contentClippingView", "_darkBkgKeyLineView", "_lightBkgKeyLineView", "_shadowView",
};
enum { DNTBackgroundIvarCount = sizeof(kDNTBackgroundIvars) / sizeof(kDNTBackgroundIvars[0]) };
enum {
    DNTIvarGrouping = 0, DNTIvarBlackFill = 2, DNTIvarGainMap = 3, DNTIvarDarkKeyLine = 5,
    DNTIvarLightKeyLine = 6, DNTIvarShadow = 7,
};
// The views extended above the screen edge: everything island-sized that draws, not the content clip.
static const int kDNTExtendedIvars[] = { DNTIvarBlackFill, DNTIvarGainMap, DNTIvarDarkKeyLine, DNTIvarLightKeyLine,
                                         DNTIvarShadow };

static DNTLayoutIMP sOriginalLayout;
static CALayerCornerCurve sNativeCurve;  // Apple's curve (id0 on 16.4.1), read before the first change
static Ivar sContentViewIvar;
static Ivar sBackgroundIvars[DNTBackgroundIvarCount];

static const CACornerMask kDNTAllCorners =
    kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
static const CACornerMask kDNTBottomCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

static UIView *DNTBackgroundView(UIView *container, int index) {
    UIView *view = sBackgroundIvars[index] ? object_getIvar(container, sBackgroundIvars[index]) : nil;
    return [view isKindOfClass:[UIView class]] ? view : nil;
}

typedef struct {
    CALayer *content;          // element content: never touched
    CALayer *keep;             // the container's own layer: keeps Apple's radius and curve
    CACornerMask mask;
    CALayerCornerCurve curve;  // circular while attached; nil: Apple's own curve
    CGFloat radius;            // bottom radius at the container's width
    CGSize size;               // the container's size
    CGFloat extension;         // how far the extended views reach above the island (0 when detached)
} DNTCorners;

// Island-sized rounded layers only (either Apple's height or extended); each keeps its concentric
// offset, half its extra width.
static void DNTApplyCorners(CALayer *layer, const DNTCorners *c, int depth) {
    if (!layer || layer == c->content || depth > DNTLayerMaxDepth) return;
    CGSize size = layer.bounds.size;
    CGFloat dw = size.width - c->size.width, dh = size.height - c->size.height;
    if (layer.cornerRadius > 0 && fabs(dw) <= kDNTSilhouetteSlack &&
        (fabs(dh) <= kDNTSilhouetteSlack || fabs(dh - c->extension) <= kDNTSilhouetteSlack)) {
        if (layer.maskedCorners != c->mask) layer.maskedCorners = c->mask;
        if (layer != c->keep) {
            CGFloat radius = MAX(0.5, c->radius + dw / 2);
            if (fabs(layer.cornerRadius - radius) > 0.01) layer.cornerRadius = radius;
            if (!sNativeCurve && ![layer.cornerCurve isEqualToString:kCACornerCurveCircular]) {
                sNativeCurve = layer.cornerCurve;
            }
            CALayerCornerCurve curve = c->curve ?: sNativeCurve;
            if (curve && ![layer.cornerCurve isEqualToString:curve]) layer.cornerCurve = curve;
        }
    }
    DNTApplyCorners(layer.mask, c, depth + 1);
    for (CALayer *sublayer in layer.sublayers) DNTApplyCorners(sublayer, c, depth + 1);
}

// Apple's frame for an island-sized view is the island's rect outset by half its extra width; attached,
// its top is raised by `extension`. Computed from the island every time, so it never accumulates.
static void DNTExtend(UIView *view, UIView *container, CGFloat extension) {
    UIView *parent = view.superview;
    if (!parent) return;
    CGRect island = [container convertRect:container.bounds toView:parent];
    CGFloat outset = (CGRectGetWidth(view.frame) - CGRectGetWidth(island)) / 2;
    if (fabs(outset) > kDNTSilhouetteSlack / 2) return;  // not laid out for this island yet
    CGRect frame = CGRectMake(CGRectGetMinX(view.frame), CGRectGetMinY(island) - outset - extension,
                              CGRectGetWidth(view.frame), CGRectGetHeight(island) + 2 * outset + extension);
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
}

// Concave ear, in an (e + seam) × e piece: black between the screen edge, the side and a quarter
// circle tangent to both. The seam column lies over the fill.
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
        // Follow Apple's animated resizes of the grouping view (the fill keeps fixed insets in it).
        piece.autoresizingMask = UIViewAutoresizingFlexibleBottomMargin |
                                 (tag == DNTPieceRightEar ? UIViewAutoresizingFlexibleLeftMargin : 0);
        ((CAShapeLayer *)piece.layer).fillColor = color.CGColor;
        [grouping insertSubview:piece atIndex:0];  // below Apple's black fill
    }];
    return piece;
}

// Paths don't follow UIKit animations, so the ear path changes only with its radius.
static void DNTSetEarRadius(UIView *ear, CGFloat radius) {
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

// The ears, in _backgroundGroupingView's coordinates, tangent to the visible fill's sides.
static void DNTLayoutEars(UIView *container, UIScreen *screen, BOOL attached, CGFloat ear) {
    UIView *grouping = DNTBackgroundView(container, DNTIvarGrouping);
    if (!grouping) return;
    BOOL exists = NO;
    for (UIView *view in grouping.subviews) exists |= [view isKindOfClass:[DNTNotchPieceView class]];
    if (!attached && !exists) return;
    UIView *fill = DNTBackgroundView(container, DNTIvarBlackFill);
    CGRect edge = fill.superview == grouping ? [fill convertRect:fill.bounds toView:grouping]
                                             : [container convertRect:container.bounds toView:grouping];
    UIColor *color = fill.backgroundColor ?: UIColor.blackColor;
    UIView *left = DNTPiece(grouping, DNTPieceLeftEar, color);
    UIView *right = DNTPiece(grouping, DNTPieceRightEar, color);
    CGFloat top = [grouping convertPoint:CGPointZero fromCoordinateSpace:screen.coordinateSpace].y;
    CGFloat alpha = attached ? 1 : 0;
    DNTSetEarRadius(left, ear);
    DNTSetEarRadius(right, ear);
    DNTSetPiece(left, CGRectMake(CGRectGetMinX(edge) - ear, top, ear + kDNTSeam, ear), alpha);
    DNTSetPiece(right, CGRectMake(CGRectGetMaxX(edge) - kDNTSeam, top, ear + kDNTSeam, ear), alpha);
}

// Key lines and shadow: hidden above the ears' lower end, then faded in over one ear radius.
static void DNTLayoutBand(UIView *container, UIScreen *screen, BOOL attached, CGFloat ear) {
    static const int views[] = { DNTIvarDarkKeyLine, DNTIvarLightKeyLine, DNTIvarShadow };
    static const CGFloat size = 6000;  // wider and taller than any island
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
            CAGradientLayer *band = (CAGradientLayer *)mask;
            if (!ours) {
                band = [CAGradientLayer layer];
                band.name = kDNTBandMaskName;
                band.colors = @[ (id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor ];
                view.layer.mask = band;
            }
            CGFloat y = [view convertPoint:CGPointZero fromCoordinateSpace:screen.coordinateSpace].y + ear;
            CGRect frame = CGRectMake(-size / 3, y, size, size);
            if (!CGRectEqualToRect(band.frame, frame)) band.frame = frame;
            NSArray *locations = @[ @0, @(ear / size) ];
            if (![band.locations isEqualToArray:locations]) band.locations = locations;
        }
        [CATransaction commit];
    }
}

static void DNTContainerLayout(__unsafe_unretained UIView *container, SEL _cmd) {
    sOriginalLayout(container, _cmd);
    if (!DNTLatchIsYes() || !container.window) return;
    UIScreen *screen = container.window.screen;
    if (!screen) return;
    CGRect frame = [container convertRect:container.bounds toCoordinateSpace:screen.coordinateSpace];
    // Attached to the top edge over the notch: not the detached minimal island in the ear.
    CGFloat notchX = CGRectGetMidX(screen.bounds);
    BOOL attached = CGRectGetMinY(frame) <= kDNTAttachedTop && CGRectGetMinX(frame) < notchX &&
                    CGRectGetMaxX(frame) > notchX;
    UIView *contentView = object_getIvar(container, sContentViewIvar);
    CGFloat scale = DNTNotchHeight / kDNTTemplateHeight;
    CGFloat ear = kDNTTemplateEar * scale, bottom = kDNTTemplateBottom * scale;
    CGFloat extension = attached ? kDNTOverscan : 0;
    for (size_t i = 0; i < sizeof(kDNTExtendedIvars) / sizeof(kDNTExtendedIvars[0]); i++) {
        UIView *view = DNTBackgroundView(container, kDNTExtendedIvars[i]);
        if (view) DNTExtend(view, container, extension);
    }
    DNTCorners corners = {
        [contentView isKindOfClass:[UIView class]] ? contentView.layer : nil, container.layer,
        attached ? kDNTBottomCorners : kDNTAllCorners,
        attached ? kCACornerCurveCircular : nil,
        attached ? bottom : container.layer.cornerRadius,  // detached: Apple's own radius
        container.bounds.size, extension,
    };
    DNTApplyCorners(container.layer, &corners, 0);
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = DNTBackgroundView(container, i);
        if (view) DNTApplyCorners(view.layer, &corners, 0);
    }
    DNTLayoutEars(container, screen, attached, ear);
    DNTLayoutBand(container, screen, attached, ear);
    DNTIslandNoteLayout(container);  // 0.2.7: the span for the status bars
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
    DNTIslandActivate();
}
