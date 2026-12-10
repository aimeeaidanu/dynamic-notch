#import "DNPRuntime.h"
#import "DNPLog.h"
#import <objc/runtime.h>

#pragma mark - Manifest

// Class -> selectors ("-" instance, "+" class). Sources:
//  [U] hooked by upstream VisibleIsland / DynamicNotLand / mineland (unverified on 16.4.1)
//  [M] hooked or used by the open-source iOS 16.5 injector hxfuxyy/ios-macan inject_island.m
//  [D] seen in iOS 17.6.1 / 18.2 decompiles (gate consumers, geometry, status bar)
//  [T] class exported by SDK (iOS 16.4, 20E238) SpringBoard/SystemApertureUI/SpringBoardUIServices TBDs
// Selectors are hypotheses until this probe reports them present with the expected encoding.
static NSDictionary<NSString *, NSArray<NSString *> *> *DNPManifest(void) {
    return @{
        // [U][M] controller: creation path (gated on artwork subtype in 18.2), content, restriction
        @"SBSystemApertureController" : @[
            @"-initWithWindowScene:", @"-systemApertureViewController:containsAnyContent:",
            @"-createHighLevelWindowSceneWithDisplayConfiguration:",
            @"-createSuperHighLevelCurtainWindowSceneWithDisplayConfiguration:",
            @"-_createHighLevelSystemApertureSceneWithIdentifier:sceneSpecificiation:displayConfiguration:atLevel:",
            @"-createHighLevelSystemApertureWindowWithWindowScene:", @"-registerElement:",
            @"-restrictSystemApertureToInertWithReason:", @"-restrictSystemApertureToDefaultLayoutWithReason:",
            @"-defaultIslandFrameInCoordinateSpace:",
        ],
        // [U][M] view controller: haptics, layout
        @"SBSystemApertureViewController" : @[
            @"+_sharedFeedbackGenerator", @"-_handleImpactFeedbackAction:", @"-initWithWindowScene:",
            @"-viewWillLayoutSubviews", @"-minimumSensorRegionFrame",
        ],
        // [M][D] hard-coded island geometry (sensor region 125 x 36.667, edge inset 11.333)
        @"SBUISystemApertureLayoutMetrics" : @[
            @"+sharedInstanceForEmbeddedDisplay", @"-sensorRegionSize", @"-minimumScreenEdgeInsets",
            @"-interSensorRegionInWindowSpace", @"-_minimumScreenEdgeInset",
        ],
        // [M][D] exclusion area that SpringBoard publishes to every app via UISDisplayContext
        @"UISDisplaySingleRectShape" : @[ @"+sb_thisDeviceDisplayShape", @"-initWithRect:", @"-rect" ],
        @"UISDisplayContext" : @[ @"+sb_embeddedDisplayDefaultContext", @"-exclusionArea", @"-artworkSubtype" ],
        @"UIScreen" : @[ @"-_exclusionArea", @"-_artworkSubtype", @"-_peripheryInsets", @"-_displayCornerRadius" ],
        // [M][D] status bar provider selection (notch Split* vs island DynamicSplit)
        @"_UIStatusBarVisualProvider_Phone" : @[ @"+visualProviderSubclassForScreen:visualProviderInfo:" ],
        @"_UIStatusBarVisualProvider_DynamicSplit" : @[ @"+height", @"-effectiveTargetDisplayWidth" ],
        @"_UIStatusBarVisualProvider_Split1170_Wide" : @[ @"+notchSize", @"+nativeDisplayWidth" ],
        @"SBEmbeddedDisplayWindowSceneDelegate" : @[ @"-_configureForConnectingWindowScene:windowSceneContext:" ],
        // [D] SpringBoard consumers of the 2556 artwork-subtype check (side-effect inventory)
        @"SBUIProudLockIconView" : @[],
        @"SBRecordingIndicatorManager" : @[],
        @"SBSystemApertureStatusBarPillElementProvider" : @[],
        @"CSDeviceDetermination" : @[],
        @"SBPlatformController" : @[],
        // [M] public-ish content API (custom elements, used by M2+ if ever needed)
        @"SBSystemApertureProvidedContentElement" : @[ @"-initWithIdentifier:contentProvider:" ],
        @"SBUISystemApertureCustomContentProvider" : @[ @"-initWithView:" ],
        @"SBActivityManager" : @[],
        // [U][M] geometry / chrome
        @"SBSystemApertureWindow" : @[ @"-layoutSubviews" ],
        @"SBSystemApertureContainerView" : @[
            @"-setFrame:", @"-setShadowStyle:", @"-layoutSubviews", @"-setRenderingConfiguration:",
        ],
        @"_SBSystemApertureContainerViewContentView" : @[ @"-layoutSubviews" ],
        @"_SBSystemApertureMagiciansCurtainView" : @[ @"-didMoveToWindow", @"-layoutSubviews" ],
        @"_SBGainMapView" : @[ @"+layerClass", @"-initWithFrame:", @"-layoutSubviews" ],
        @"_SBSystemApertureGainMapView" : @[ @"-setRenderingConfiguration:" ],
        @"SBFTouchPassThroughView" : @[ @"-layoutSubviews" ],
        @"SBBannerWindow" : @[ @"-frame", @"-setFrame:" ],
        @"SpringBoard" : @[ @"-applicationDidFinishLaunching:", @"-systemApertureControllerForMainDisplay" ],
        // [T] existence only; signatures come from the focus dumps
        @"SBSystemApertureSettings" : @[],
        @"SBSystemApertureDefaults" : @[ @"-suppressDynamicIslandCompletely" ],
        @"SBSystemApertureZStackPolicyAssistant" : @[],
        @"SBSystemApertureSceneElement" : @[],
        @"SBSystemApertureStatusBarPillElement" : @[],
        @"SBRecordingIndicatorSystemApertureElement" : @[],
        @"SBSystemApertureElementAuthority" : @[],
        @"SBSystemAperturePresentableManager" : @[],
        @"SBActivitySystemApertureElementObserver" : @[],
        @"SBSystemApertureCurtainViewController" : @[],
        @"SBSystemApertureWindowScene" : @[],
        @"SBSystemApertureSceneHoster" : @[],
        @"SBSystemApertureLayoutMonitorServer" : @[],
        @"SBSystemApertureAnimator" : @[],
        @"SBSystemApertureFluidAnimator" : @[],
        @"SBSystemApertureLongPressGestureRecognizer" : @[],
        @"SBSystemApertureResizeGestureRecognizer" : @[],
        @"_SBSystemApertureLayoutState" : @[],
        @"_SBSystemApertureElementLayoutState" : @[],
        @"SAUISystemApertureManager" : @[],
        @"SAUIElementView" : @[],
        @"SAUIElementViewController" : @[],
        @"SAUILayoutSpecifyingElementViewController" : @[],
        @"SBSSystemApertureLayoutMonitor" : @[],
    };
}

// Classes M1 is most likely to touch; dumped in full so hook signatures can be verified offline.
static NSArray<NSString *> *DNPFocusClasses(void) {
    return @[
        @"SBSystemApertureController", @"SBSystemApertureViewController", @"SBSystemApertureWindow",
        @"SBSystemApertureContainerView", @"SBSystemApertureSettings", @"SBSystemApertureDefaults",
        @"SBSystemApertureZStackPolicyAssistant", @"SBSystemApertureCurtainViewController",
        @"_SBSystemApertureMagiciansCurtainView", @"_SBGainMapView", @"_SBSystemApertureGainMapView",
        @"_SBSystemApertureLayoutState", @"SBSystemApertureStatusBarPillElement",
        @"SBRecordingIndicatorSystemApertureElement", @"SBSystemApertureSceneElement",
        @"SAUISystemApertureManager", @"SBUISystemApertureLayoutMetrics", @"UISDisplaySingleRectShape",
        @"SBSystemApertureStatusBarPillElementProvider", @"SBRecordingIndicatorManager",
    ];
}

static NSArray<NSString *> *DNPApertureImages(void) {
    return @[
        @"/System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard",
        @"/System/Library/PrivateFrameworks/SpringBoardFoundation.framework/SpringBoardFoundation",
        @"/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices",
        @"/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices",
        @"/System/Library/PrivateFrameworks/SystemAperture.framework/SystemAperture",
        @"/System/Library/PrivateFrameworks/SystemApertureUI.framework/SystemApertureUI",
        @"/System/Library/PrivateFrameworks/ActivityUIServices.framework/ActivityUIServices",
    ];
}

#pragma mark - Passive lookup

static NSString *DNPMethodTypeEncodingWithOwner(Class cls, SEL sel, BOOL isClassMethod, Class *owner) {
    Class current = isClassMethod ? object_getClass((id)cls) : cls;
    while (current) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(current, &count);
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(methods[i]) == sel) {
                const char *types = method_getTypeEncoding(methods[i]);
                NSString *result = types ? @(types) : @"?";
                free(methods);
                if (owner) *owner = current;
                return result;
            }
        }
        free(methods);
        current = class_getSuperclass(current);
    }
    return nil;
}

NSString *DNPMethodTypeEncoding(Class cls, SEL sel, BOOL isClassMethod) {
    return DNPMethodTypeEncodingWithOwner(cls, sel, isClassMethod, NULL);
}

static NSString *DNPSuperclassChain(Class cls) {
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (Class c = class_getSuperclass(cls); c && chain.count < 6; c = class_getSuperclass(c)) {
        NSString *n = @(class_getName(c));
        if (n) [chain addObject:n];
    }
    return [chain componentsJoinedByString:@" > "];
}

#pragma mark - Manifest check

void DNPLogRuntimeManifest(void) {
    DNPLogSection(@"Runtime manifest (classes / selectors)");
    NSDictionary<NSString *, NSArray<NSString *> *> *manifest = DNPManifest();
    NSUInteger missingClasses = 0, missingSelectors = 0, totalSelectors = 0;
    for (NSString *className in [manifest.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        Class cls = objc_getClass(className.UTF8String);
        if (!cls) {
            missingClasses++;
            DNPLog(@"[MISSING CLASS] %@", className);
            continue;
        }
        const char *image = class_getImageName(cls);
        DNPLog(@"[class] %@ : %@  (%@)", className, DNPSuperclassChain(cls),
               image ? @(image).lastPathComponent : @"?");
        for (NSString *entry in manifest[className]) {
            totalSelectors++;
            BOOL isClassMethod = [entry hasPrefix:@"+"];
            SEL sel = sel_registerName([entry substringFromIndex:1].UTF8String);
            Class owner = Nil;
            NSString *types = DNPMethodTypeEncodingWithOwner(cls, sel, isClassMethod, &owner);
            if (!types) {
                missingSelectors++;
                DNPLog(@"   [MISSING] %@", entry);
            } else {
                // Class methods are found on the metaclass, so compare against the lookup root.
                Class root = isClassMethod ? object_getClass((id)cls) : cls;
                DNPLog(@"   [ok] %@  %@%@", entry, types,
                       owner == root ? @"" : [NSString stringWithFormat:@"  (inherited from %s)", class_getName(owner)]);
            }
        }
    }
    DNPLog(@"manifest: %lu classes (%lu missing), %lu selectors (%lu missing)",
           (unsigned long)manifest.count, (unsigned long)missingClasses,
           (unsigned long)totalSelectors, (unsigned long)missingSelectors);
}

#pragma mark - Focus dumps

static void DNPDumpMethods(Class cls, NSString *prefix) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:count];
    for (unsigned int i = 0; i < count; i++) {
        const char *types = method_getTypeEncoding(methods[i]);
        [lines addObject:[NSString stringWithFormat:@"   %@%s  %s", prefix,
                          sel_getName(method_getName(methods[i])), types ?: "?"]];
    }
    free(methods);
    [lines sortUsingSelector:@selector(compare:)];
    for (NSString *line in lines) DNPLogDetail(@"%@", line);
}

static void DNPDumpClass(Class cls) {
    DNPLogDetail(@"-- %s : %@", class_getName(cls), DNPSuperclassChain(cls));

    unsigned int protocolCount = 0;
    Protocol *__unsafe_unretained *protocols = class_copyProtocolList(cls, &protocolCount);
    NSMutableArray<NSString *> *protocolNames = [NSMutableArray array];
    for (unsigned int i = 0; i < protocolCount; i++) {
        NSString *n = @(protocol_getName(protocols[i]));
        if (n) [protocolNames addObject:n];
    }
    free(protocols);
    if (protocolNames.count) DNPLogDetail(@"   protocols: %@", [protocolNames componentsJoinedByString:@", "]);

    unsigned int ivarCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &ivarCount);
    for (unsigned int i = 0; i < ivarCount; i++) {
        DNPLogDetail(@"   ivar %s  %s  @%td", ivar_getName(ivars[i]) ?: "?",
                     ivar_getTypeEncoding(ivars[i]) ?: "?", ivar_getOffset(ivars[i]));
    }
    free(ivars);

    unsigned int propertyCount = 0;
    objc_property_t *properties = class_copyPropertyList(cls, &propertyCount);
    for (unsigned int i = 0; i < propertyCount; i++) {
        DNPLogDetail(@"   property %s  %s", property_getName(properties[i]),
                     property_getAttributes(properties[i]) ?: "?");
    }
    free(properties);

    DNPDumpMethods(object_getClass((id)cls), @"+");
    DNPDumpMethods(cls, @"-");
}

void DNPLogFocusClassDumps(void) {
    DNPLogSection(@"Focus class dumps (report file only)");
    NSUInteger dumped = 0;
    for (NSString *className in DNPFocusClasses()) {
        Class cls = objc_getClass(className.UTF8String);
        if (!cls) {
            DNPLogDetail(@"-- %@ (missing)", className);
            continue;
        }
        DNPDumpClass(cls);
        dumped++;
    }
    DNPLog(@"dumped %lu of %lu focus classes", (unsigned long)dumped, (unsigned long)DNPFocusClasses().count);
}

#pragma mark - Class names per image

void DNPLogApertureClassNames(void) {
    DNPLogSection(@"System Aperture class names per image (report file only)");
    NSRegularExpression *filter = [NSRegularExpression
        regularExpressionWithPattern:@"aperture|jindo|^_?SBSA|^_?SAUI|curtain|gainmap|island|sensoractivity"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
    for (NSString *image in DNPApertureImages()) {
        unsigned int count = 0;
        const char **names = objc_copyClassNamesForImage(image.UTF8String, &count);
        if (!names) {
            DNPLog(@"%@: not loaded or no classes", image.lastPathComponent);
            continue;
        }
        NSMutableArray<NSString *> *matches = [NSMutableArray array];
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = @(names[i]);
            if (!name) continue;  // non-UTF-8 class name
            if ([filter firstMatchInString:name options:0 range:NSMakeRange(0, name.length)]) {
                [matches addObject:name];
            }
        }
        free(names);
        [matches sortUsingSelector:@selector(compare:)];
        DNPLog(@"%@: %u classes, %lu aperture-related", image.lastPathComponent, count,
               (unsigned long)matches.count);
        for (NSString *name in matches) DNPLogDetail(@"   %@", name);
    }
}

NSArray<NSString *> *DNPManifestClassNames(void) {
    return DNPManifest().allKeys;
}
