#import "DNTTrace.h"
#import "DNTLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <stdarg.h>
#import <stdatomic.h>

// -[SBActivityManager _activityStartedWithContentUpdate:]+0x2cc calls SBUIIsSystemApertureEnabled
// (RESEARCH.md §7.7). Its first island answer schedules the second state dump.
static const uint32_t kDNTActivityStartedCall = 0x25b980;

// Written once in DNTTraceConfigure, before the release store of `ready` in DNTInstallHooks.
static uintptr_t sSpringBoardBase, sUIServicesBase;
static BOOL sEnabledFrameVerified;

static _Atomic uintptr_t sSlots[DNTTraceSlotCount];
static atomic_bool sFullLogged, sGateDumped, sActivityDumped;

void DNTTraceConfigure(const DNTTargets *targets) {
    sSpringBoardBase = targets->springBoardBase;
    sUIServicesBase = targets->uiServicesBase;
    sEnabledFrameVerified = targets->enabledFrameVerified;
}

BOOL DNTTraceEnabledFrameVerified(void) {
    return sEnabledFrameVerified;
}

static BOOL DNTTraceFirst(uintptr_t key) {
    DNTTraceResult result = DNTTraceRecord(sSlots, DNTTraceSlotCount, key);
    if (result == DNTTraceFull && !atomic_exchange(&sFullLogged, true)) {
        DNTLog("trace: all %{public}d entries used; later new callers are not logged", DNTTraceSlotCount);
    }
    return result == DNTTraceNew;
}

// The call instruction (return address - 4) as "SB+0x…", "SBUI+0x…" or "<Apple image>+0x…".
static void DNTDescribeCall(uintptr_t returnAddress, char *buffer, size_t size) {
    uintptr_t call = returnAddress - 4;
    Dl_info info;
    if (!returnAddress || !dladdr((const void *)call, &info) || !info.dli_fbase || !info.dli_fname) {
        snprintf(buffer, size, "an unknown address");
        return;
    }
    uintptr_t base = (uintptr_t)info.dli_fbase;
    const char *name = base == sSpringBoardBase  ? "SB"
                       : base == sUIServicesBase ? "SBUI"
                       : DNTIsSystemImagePath(info.dli_fname) ? DNTLastComponent(info.dli_fname)
                                                               : NULL;
    if (!name) {
        snprintf(buffer, size, "a non-system image");
        return;
    }
    snprintf(buffer, size, "%s+0x%lx", name, (unsigned long)(call - base));
}

void DNTTraceUnlistedCall(uintptr_t returnAddress, const char *latch, int mainThread) {
    if (!DNTTraceFirst(DNTTraceKey(returnAddress, 0, 0))) return;
    char call[96];
    DNTDescribeCall(returnAddress, call, sizeof(call));
    DNTLog("trace: S native for unlisted call at %{public}s (latch %{public}s, %{public}s thread)", call, latch,
           mainThread ? "main" : "background");
}

#pragma mark - Activity observer state (main queue)

static void DNTScheduleDump(const char *when, int64_t delayNanoseconds);

void DNTTraceEnabledCall(uintptr_t callerReturnAddress, int island, const char *latch, int mainThread) {
    if (!DNTTraceFirst(DNTTraceKey(callerReturnAddress, island, 1))) return;
    char call[96];
    DNTDescribeCall(callerReturnAddress, call, sizeof(call));
    DNTLog("trace: SBUIIsSystemApertureEnabled %{public}s for call at %{public}s (latch %{public}s, %{public}s thread)",
           island ? "island (YES)" : "native (NO)", call, latch, mainThread ? "main" : "background");
    if (island && sSpringBoardBase && callerReturnAddress == sSpringBoardBase + kDNTActivityStartedCall + 4 &&
        !atomic_exchange(&sActivityDumped, true)) {
        DNTScheduleDump("1 s after the first activity start", NSEC_PER_SEC);
    }
}

void DNTTraceActivityGate(void) {
    if (!atomic_exchange(&sGateDumped, true)) DNTScheduleDump("after _enableActivities:", 0);
}

static const char *DNTClassLabel(Class cls) {
    if (!cls) return "nil";
    return DNTIsSystemImagePath(class_getImageName(cls)) ? class_getName(cls) : "a non-system class";
}

typedef struct {
    char text[800];
    size_t used;
    int part;
} DNTLine;

static void DNTLineFlush(DNTLine *line, const char *when, const char *label) {
    if (line->used == 0) return;
    DNTLog("activity (%{public}s): %{public}s ivars %{public}d: %{public}s", when, label, ++line->part, line->text);
    line->used = 0;
    line->text[0] = '\0';
}

static void DNTLineAppend(DNTLine *line, const char *when, const char *label, const char *format, ...)
    __attribute__((format(printf, 4, 5)));
static void DNTLineAppend(DNTLine *line, const char *when, const char *label, const char *format, ...) {
    char item[200];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(item, sizeof(item), format, arguments);
    va_end(arguments);
    size_t length = strlen(item);
    if (line->used + length + 2 > sizeof(line->text)) DNTLineFlush(line, when, label);
    if (line->used + length + 2 > sizeof(line->text)) return;
    if (line->used) line->text[line->used++] = ' ';
    memcpy(line->text + line->used, item, length + 1);
    line->used += length;
}

static BOOL DNTIsCollection(id value) {
    return [value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] ||
           [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSDictionary class]] ||
           [value isKindOfClass:[NSHashTable class]] || [value isKindOfClass:[NSMapTable class]];
}

static BOOL DNTCanContain(id value) {
    return [value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] ||
           [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSHashTable class]];
}

// Object-typed ivars of the object's own class: nil or the value's class, the count of Foundation
// collections, and whether a collection contains `member`. Reads with object_getIvar only.
static void DNTLogObjectIvars(const char *when, const char *label, id object, id member) {
    unsigned count = 0;
    Ivar *ivars = class_copyIvarList(object_getClass(object), &count);
    DNTLine line = { { 0 }, 0, 0 };
    for (unsigned i = 0; ivars && i < count; i++) {
        const char *type = ivar_getTypeEncoding(ivars[i]);
        const char *name = ivar_getName(ivars[i]);
        if (!type || type[0] != '@' || !name) continue;
        id value = object_getIvar(object, ivars[i]);
        if (!value) {
            DNTLineAppend(&line, when, label, "%s=nil", name);
        } else if (DNTIsCollection(value)) {
            const char *contains = !member || !DNTCanContain(value) ? ""
                                   : [value containsObject:member] ? ",has-observer"
                                                                   : ",no-observer";
            DNTLineAppend(&line, when, label, "%s=%s(%lu%s)", name, DNTClassLabel(object_getClass(value)),
                          (unsigned long)[value count], contains);
        } else {
            DNTLineAppend(&line, when, label, "%s=%s", name, DNTClassLabel(object_getClass(value)));
        }
    }
    free(ivars);
    if (line.used == 0 && line.part == 0) DNTLineAppend(&line, when, label, "(no object ivars)");
    DNTLineFlush(&line, when, label);
}

// The value of the first ivar declared on `cls` itself exactly as `encoding`, or nil.
static id DNTIvarValue(id object, Class cls, const char *encoding) {
    unsigned count = 0;
    Ivar *ivars = class_copyIvarList(cls, &count);
    id found = nil;
    for (unsigned i = 0; ivars && i < count && !found; i++) {
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (type && strcmp(type, encoding) == 0) found = object_getIvar(object, ivars[i]);
    }
    free(ivars);
    return found;
}

static void DNTDumpActivityState(const char *when) {
    Class springBoard = objc_getClass("SpringBoard");
    UIApplication *app = UIApplication.sharedApplication;
    if (!springBoard || ![app isKindOfClass:springBoard]) {
        DNTLog("activity (%{public}s): SpringBoard application object not found", when);
        return;
    }
    Ivar ivar = class_getInstanceVariable(springBoard, "_activitySystemApertureElementObserver");
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || strcmp(type, "@\"SBActivitySystemApertureElementObserver\"") != 0) {
        DNTLog("activity (%{public}s): observer ivar missing or of an unexpected type", when);
        return;
    }
    id observer = object_getIvar(app, ivar);
    DNTLog("activity (%{public}s): SpringBoard._activitySystemApertureElementObserver = %{public}s", when,
           DNTClassLabel(object_getClass(observer)));
    if (!observer) return;
    DNTLogObjectIvars(when, "observer", observer, nil);
    id manager = DNTIvarValue(observer, object_getClass(observer), "@\"SBActivityManager\"");
    if (!manager) manager = DNTIvarValue(app, springBoard, "@\"SBActivityManager\"");
    if (manager) {
        DNTLogObjectIvars(when, "SBActivityManager", manager, observer);
    } else {
        DNTLog("activity (%{public}s): no SBActivityManager ivar on the observer or SpringBoard", when);
    }
}

static void DNTScheduleDump(const char *when, int64_t delayNanoseconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delayNanoseconds), dispatch_get_main_queue(), ^{
        // Diagnostics must never take SpringBoard down: an exception from a collection message is
        // logged and dropped (without -fobjc-arc-exceptions it can leak, never over-release).
        @autoreleasepool {
            @try {
                DNTDumpActivityState(when);
            } @catch (NSException *exception) {
                DNTLogError("activity (%{public}s): state dump stopped by an exception", when);
            }
        }
    });
}
