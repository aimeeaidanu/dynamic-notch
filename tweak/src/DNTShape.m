#import "DNTShape.h"
#import "DNTEnable.h"
#import "DNTLog.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

// The notch silhouette (RESEARCH.md §8.22–§8.26). SBSystemApertureViewController re-parents each
// container's background views into shared parents, so the shape works on the container's background
// ivars wherever they are parented. Element content (_contentView) is never touched.
//
// While the island is attached to the top edge over the notch, each side is three sections, all
// measured from Apple's black fill (the visible edge, inset 0.667 pt inside the container):
//   1. a concave ear: a quarter circle tangent to the screen edge and to the fill's side;
//   2. the fill's straight side;
//   3. Apple's convex bottom corner (id0 curve), with a smaller radius.
// - Radii: the bottom corners of every island-sized background layer (fill, gain map, backdrop, key
//   lines, shadow, content clip) get the bottom radius plus their concentric offset; top corners square.
// - The bar and the two ears are black subviews of _backgroundGroupingView, below the fill, aligned to
//   the fill's frame. Autoresizing makes them follow Apple's animated resizes.
// - The key lines and shadow fade in below the ears (gradient mask), so the outline never starts with
//   a step at the ear.
// A detached island (the minimal one in the ear) gets Apple's radii back and its pieces fade out.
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

// Ear min(6, 0.18 h); bottom min(Apple's, 0.36 h). Compact (33.667): 6 / 15.5 straight / 12.1.
static const CGFloat kDNTEarRatio = 0.18, kDNTEarMax = 6.0, kDNTBottomRatio = 0.36;
static const CGFloat kDNTOverscan = 24.0;  // bar reach above the screen edge (bounces, squish)
static const CGFloat kDNTSeam = 1.0;       // overlap between black pieces, so no anti-aliased seam
static const CGFloat kDNTAttachedTop = 5.0;  // Apple's touch-down squish insets the island 4 pt
static const CGFloat kDNTSilhouetteSlack = 6.0;  // island-sized layers: fill −1.3 … key lines +3.3

enum { DNTLayerMaxDepth = 5 };

static const char *const kDNTBackgroundIvars[] = {
    "_backgroundGroupingView", "_subBackgroundGroupingView", "_blobEnablingBlackFillView", "_gainMapView",
    "_contentClippingView", "_darkBkgKeyLineView", "_lightBkgKeyLineView", "_shadowView",
};
enum { DNTBackgroundIvarCount = sizeof(kDNTBackgroundIvars) / sizeof(kDNTBackgroundIvars[0]) };
enum { DNTIvarGrouping = 0, DNTIvarBlackFill = 2, DNTIvarDarkKeyLine = 5, DNTIvarLightKeyLine = 6, DNTIvarShadow = 7 };

static DNTLayoutIMP sOriginalLayout;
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
    CALayer *content;  // element content: never touched
    CALayer *keep;     // the container's own layer: keeps Apple's radius, the reference
    CACornerMask mask;
    CGFloat radius;    // bottom radius at the container's size
    CGSize size;       // the container's size
} DNTCorners;

// Island-sized rounded layers only; each keeps its concentric offset (half its extra height).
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
        UIViewAutoresizing pinTop = UIViewAutoresizingFlexibleBottomMargin;
        piece.autoresizingMask = tag == DNTPieceBar        ? pinTop | UIViewAutoresizingFlexibleWidth
                                 : tag == DNTPieceRightEar ? pinTop | UIViewAutoresizingFlexibleLeftMargin
                                                           : pinTop;
        if (tag == DNTPieceBar) {
            piece.backgroundColor = color;
        } else {
            ((CAShapeLayer *)piece.layer).fillColor = color.CGColor;
        }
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

// Bar and ears, in _backgroundGroupingView's coordinates, aligned to the visible fill.
static void DNTLayoutPieces(UIView *container, UIScreen *screen, BOOL attached, CGFloat ear) {
    UIView *grouping = DNTBackgroundView(container, DNTIvarGrouping);
    if (!grouping) return;
    BOOL exists = NO;
    for (UIView *view in grouping.subviews) exists |= [view isKindOfClass:[DNTNotchPieceView class]];
    if (!attached && !exists) return;
    UIView *fill = DNTBackgroundView(container, DNTIvarBlackFill);
    CGRect edge = fill.superview == grouping ? [fill convertRect:fill.bounds toView:grouping]
                                             : [container convertRect:container.bounds toView:grouping];
    UIColor *color = fill.backgroundColor ?: UIColor.blackColor;
    UIView *bar = DNTPiece(grouping, DNTPieceBar, color);
    UIView *left = DNTPiece(grouping, DNTPieceLeftEar, color);
    UIView *right = DNTPiece(grouping, DNTPieceRightEar, color);
    CGFloat top = [grouping convertPoint:CGPointZero fromCoordinateSpace:screen.coordinateSpace].y;
    CGFloat barTop = MIN(top, CGRectGetMinY(edge)) - kDNTOverscan;
    CGFloat alpha = attached ? 1 : 0;
    DNTSetPiece(bar, CGRectMake(CGRectGetMinX(edge), barTop, CGRectGetWidth(edge),
                                CGRectGetMinY(edge) + 2 * kDNTSeam - barTop), alpha);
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
    CGSize size = container.bounds.size;
    CGFloat native = container.layer.cornerRadius;  // Apple's: half the island's height (tests 9–10)
    CGFloat ear = MIN(kDNTEarMax, kDNTEarRatio * size.height);
    DNTCorners corners = { [contentView isKindOfClass:[UIView class]] ? contentView.layer : nil, container.layer,
                           attached ? kDNTBottomCorners : kDNTAllCorners,
                           attached ? MIN(native, kDNTBottomRatio * size.height) : native, size };
    DNTApplyCorners(container.layer, &corners, 0);
    for (int i = 0; i < DNTBackgroundIvarCount; i++) {
        UIView *view = DNTBackgroundView(container, i);
        if (view) DNTApplyCorners(view.layer, &corners, 0);
    }
    DNTLayoutPieces(container, screen, attached, ear);
    DNTLayoutBand(container, screen, attached, ear);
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
