#import "DNTStatusBarLog.h"
#import "DNTLog.h"
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

enum { DNTChunk = 900, DNTMaxDumpedClasses = 16 };

// Images whose classes are listed (last path component).
static const char *const kDNTImages[] = {
    "SpringBoard", "UIKitCore", "StatusKit", "StatusKitUI", "SpringBoardFoundation", "SpringBoardUIServices",
    "SpringBoardServices",
};

// Name fragments of the classes whose ivars and methods are dumped.
static const char *const kDNTDumpFragments[] = {
    "StateAggregator", "DataPublisher", "DataAggregator", "VisualProvider_Split", "VisualProvider_DynamicSplit",
    "StatusBarManager", "StatusBarOverride", "StatusBarServer",
};

// Logs `items` joined by "; " in lines of at most DNTChunk characters, each prefixed by `title`.
static void DNTLogJoined(NSString *title, NSArray<NSString *> *items) {
    NSMutableString *line = [NSMutableString string];
    for (NSString *item in items) {
        if (line.length && line.length + item.length > DNTChunk) {
            DNTLog("statusbar: %{public}@ %{public}@", title, line);
            [line setString:@""];
        }
        [line appendFormat:@"%@%@", line.length ? @"; " : @"", item];
    }
    if (line.length || !items.count) DNTLog("statusbar: %{public}@ %{public}@", title, line);
}

static NSArray<NSString *> *DNTMethods(Class cls) {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        const char *types = method_getTypeEncoding(methods[i]);
        [items addObject:[NSString stringWithFormat:@"%s %s", sel_getName(method_getName(methods[i])), types ?: "?"]];
    }
    free(methods);
    return items;
}

static void DNTDumpClass(const char *name) {
    Class cls = objc_lookUpClass(name);
    if (!cls) return;
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (Class c = class_getSuperclass(cls); c; c = class_getSuperclass(c)) [chain addObject:@(class_getName(c))];
    DNTLog("statusbar: class %{public}s : %{public}@", name, [chain componentsJoinedByString:@" > "]);
    NSMutableArray<NSString *> *ivars = [NSMutableArray array];
    unsigned int count = 0;
    Ivar *list = class_copyIvarList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        [ivars addObject:[NSString stringWithFormat:@"%s %s", ivar_getName(list[i]), ivar_getTypeEncoding(list[i]) ?: "?"]];
    }
    free(list);
    NSString *title = @(name);
    DNTLogJoined([title stringByAppendingString:@" ivars:"], ivars);
    DNTLogJoined([title stringByAppendingString:@" +"], DNTMethods(object_getClass(cls)));
    DNTLogJoined([title stringByAppendingString:@" -"], DNTMethods(cls));
}

static void DNTLogStatusBarClasses(void) {
    NSMutableArray<NSString *> *dump = [NSMutableArray array];
    uint32_t images = _dyld_image_count();
    for (uint32_t i = 0; i < images; i++) {
        const char *path = _dyld_get_image_name(i);
        const char *last = path ? strrchr(path, '/') : NULL;
        if (!last) continue;
        BOOL wanted = NO;
        for (size_t k = 0; k < sizeof(kDNTImages) / sizeof(kDNTImages[0]); k++) wanted |= strcmp(last + 1, kDNTImages[k]) == 0;
        if (!wanted) continue;
        unsigned int count = 0;
        const char **names = objc_copyClassNamesForImage(path, &count);
        NSMutableArray<NSString *> *found = [NSMutableArray array];
        for (unsigned int n = 0; n < count; n++) {
            if (!strstr(names[n], "StatusBar")) continue;
            [found addObject:@(names[n])];
            for (size_t k = 0; k < sizeof(kDNTDumpFragments) / sizeof(kDNTDumpFragments[0]); k++) {
                if (strstr(names[n], kDNTDumpFragments[k]) && dump.count < DNTMaxDumpedClasses) {
                    [dump addObject:@(names[n])];
                    break;
                }
            }
        }
        free(names);
        [found sortUsingSelector:@selector(compare:)];
        DNTLogJoined([NSString stringWithFormat:@"classes in %s (%lu):", last + 1, (unsigned long)found.count], found);
    }
    for (NSString *name in dump) DNTDumpClass(name.UTF8String);
    DNTLog("statusbar: done (%{public}lu classes described)", (unsigned long)dump.count);
}

void DNTScheduleStatusBarLog(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        @autoreleasepool {
            DNTLogStatusBarClasses();
        }
    });
}
