#import "DNTGateMap.h"
#import "DNTGateRules.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <dlfcn.h>
#import <mach-o/getsect.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <ptrauth.h>
#import <stdatomic.h>
#import <stdlib.h>

// For each unattributed gate function (DNTGateRules.h) and each traced native call:
// - the nearest Objective-C method at or before it in the same image ("after -[X y]+0x…"), which for a
//   block or a static helper is usually the method that owns it (a heuristic: the compiler emits blocks
//   after their method);
// - the code that calls it, tail-calls it or forms its address (a block's invoke), and for an address
//   found only in a constant block literal, the code that forms the literal's address.
// Everything runs on one serial utility queue; the indexes live for the process.

enum { DNTMaxIndexedImages = 8, DNTPendingSlots = 48, DNTSiteLogLimit = 64 };

typedef struct {
    uintptr_t imp;
    __unsafe_unretained Class cls;
    SEL sel;
    BOOL meta;
} DNTMethodEntry;

typedef struct {
    uintptr_t base;
    const char *name;
    uintptr_t textStart;
    size_t textSize;
    DNTMethodEntry *methods;
    size_t count;
} DNTImageIndex;

static dispatch_queue_t sQueue;
static uintptr_t sBases[2];
static DNTImageIndex sImages[DNTMaxIndexedImages];  // queue only
static int sImageCount, sSiteLogs;                  // queue only
static _Atomic uintptr_t sPending[DNTPendingSlots];
static atomic_bool sStarted;

#pragma mark - Indexes (queue)

static int DNTCompareMethods(const void *a, const void *b) {
    uintptr_t x = ((const DNTMethodEntry *)a)->imp, y = ((const DNTMethodEntry *)b)->imp;
    return x < y ? -1 : x > y;
}

static const char *DNTShortName(uintptr_t base, const char *path) {
    if (base == sBases[0]) return "SB";
    if (base == sBases[1]) return "SBUI";
    return DNTLastComponent(path);
}

static DNTImageIndex *DNTIndexFor(uintptr_t address) {
    Dl_info info;
    if (!dladdr((const void *)address, &info) || !info.dli_fbase || !info.dli_fname || !DNTIsSystemImagePath(info.dli_fname)) {
        return NULL;
    }
    uintptr_t base = (uintptr_t)info.dli_fbase;
    for (int i = 0; i < sImageCount; i++) {
        if (sImages[i].base == base) return &sImages[i];
    }
    if (sImageCount >= DNTMaxIndexedImages) return NULL;
    DNTImageIndex *index = &sImages[sImageCount++];
    memset(index, 0, sizeof(*index));
    index->base = base;
    index->name = DNTShortName(base, info.dli_fname);
    unsigned long size = 0;
    uint8_t *text = getsectiondata((const struct mach_header_64 *)base, "__TEXT", "__text", &size);
    index->textStart = (uintptr_t)text;
    index->textSize = text ? size : 0;
    unsigned int classCount = 0;
    const char **names = objc_copyClassNamesForImage(info.dli_fname, &classCount);
    size_t capacity = 0;
    for (unsigned int c = 0; names && c < classCount; c++) {
        Class cls = objc_getClass(names[c]);
        for (int meta = 0; cls && meta < 2; meta++) {
            Class owner = meta ? object_getClass(cls) : cls;
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(owner, &methodCount);
            for (unsigned int m = 0; m < methodCount; m++) {
                uintptr_t imp = (uintptr_t)ptrauth_strip((void *)method_getImplementation(methods[m]),
                                                         ptrauth_key_function_pointer);
                if (imp < index->textStart || imp >= index->textStart + index->textSize) continue;
                if (index->count == capacity) {
                    capacity = capacity ? capacity * 2 : 4096;
                    DNTMethodEntry *grown = realloc(index->methods, capacity * sizeof(DNTMethodEntry));
                    if (!grown) break;
                    index->methods = grown;
                }
                index->methods[index->count++] = (DNTMethodEntry){ imp, cls, method_getName(methods[m]), (BOOL)meta };
            }
            free(methods);
        }
    }
    free(names);
    if (index->count) qsort(index->methods, index->count, sizeof(DNTMethodEntry), DNTCompareMethods);
    DNTLog("gatemap: %{public}s indexed (%{public}u classes, %{public}zu methods)", index->name, classCount, index->count);
    return index;
}

// "SB+0x…, after -[X y]+0x…".
static void DNTDescribe(uintptr_t address, char *buffer, size_t size) {
    DNTImageIndex *index = DNTIndexFor(address);
    if (!index) {
        snprintf(buffer, size, "0x%lx (not a system image)", (unsigned long)address);
        return;
    }
    size_t lo = 0, hi = index->count;  // last entry with imp <= address
    while (lo < hi) {
        size_t mid = (lo + hi) / 2;
        if (index->methods[mid].imp <= address) lo = mid + 1;
        else hi = mid;
    }
    if (lo == 0) {
        snprintf(buffer, size, "%s+0x%lx (no method before it)", index->name, (unsigned long)(address - index->base));
        return;
    }
    const DNTMethodEntry *entry = &index->methods[lo - 1];
    snprintf(buffer, size, "%s+0x%lx, after %c[%s %s]+0x%lx", index->name, (unsigned long)(address - index->base),
             entry->meta ? '+' : '-', class_getName(entry->cls), sel_getName(entry->sel),
             (unsigned long)(address - entry->imp));
}

#pragma mark - References (queue)

static int DNTCodeRefs(const DNTImageIndex *index, uintptr_t target, uintptr_t *refs, DNTRefKind *kinds, int max) {
    const uint32_t *words = (const uint32_t *)index->textStart;
    size_t count = index->textSize / 4;
    int found = 0;
    for (size_t i = 0; i < count && found < max; i++) {
        DNTRefKind kind = DNTCodeRefersTo(words, count, i, index->textStart + 4 * i, target);
        if (kind == DNTRefNone) continue;
        refs[found] = index->textStart + 4 * i;
        kinds[found++] = kind;
    }
    return found;
}

// A constant block literal whose invoke slot (offset 16) holds target, in the image's constant data.
static uintptr_t DNTBlockLiteral(const DNTImageIndex *index, uintptr_t target) {
    static const char *const sections[][2] = { { "__AUTH_CONST", "__const" }, { "__DATA_CONST", "__const" }, { "__DATA", "__const" } };
    for (size_t s = 0; s < sizeof(sections) / sizeof(sections[0]); s++) {
        unsigned long size = 0;
        uint8_t *data = getsectiondata((const struct mach_header_64 *)index->base, sections[s][0], sections[s][1], &size);
        const uintptr_t *slots = (const uintptr_t *)data;
        for (size_t i = 2; data && i < size / sizeof(uintptr_t); i++) {
            if ((uintptr_t)ptrauth_strip((void *)slots[i], ptrauth_key_asia) == target) return (uintptr_t)&slots[i - 2];
        }
    }
    return 0;
}

static const char *DNTRefName(DNTRefKind kind) {
    switch (kind) {
        case DNTRefCall: return "called from";
        case DNTRefBranch: return "tail-called from";
        default: return "address formed at";
    }
}

static void DNTLogRefs(const DNTImageIndex *index, uintptr_t target, const char *what) {
    uintptr_t refs[DNTGateRefLimit];
    DNTRefKind kinds[DNTGateRefLimit];
    int n = DNTCodeRefs(index, target, refs, kinds, DNTGateRefLimit);
    char where[200];
    for (int i = 0; i < n; i++) {
        DNTDescribe(refs[i], where, sizeof(where));
        DNTLog("gatemap:   %{public}s%{public}s %{public}s", what, DNTRefName(kinds[i]), where);
    }
    if (n) return;
    uintptr_t literal = DNTBlockLiteral(index, target);
    if (!literal) {
        DNTLog("gatemap:   %{public}sno direct reference in %{public}s", what, index->name);
        return;
    }
    n = DNTCodeRefs(index, literal, refs, kinds, DNTGateRefLimit);
    DNTLog("gatemap:   %{public}sinvoke of a block literal at %{public}s+0x%{public}lx (%{public}d uses)", what,
           index->name, (unsigned long)(literal - index->base), n);
    for (int i = 0; i < n; i++) {
        DNTDescribe(refs[i], where, sizeof(where));
        DNTLog("gatemap:     literal %{public}s %{public}s", DNTRefName(kinds[i]), where);
    }
}

static void DNTMapFunction(const DNTGateFunction *gate) {
    uintptr_t base = sBases[gate->image];
    if (!base) return;
    uintptr_t start = base + gate->start;
    DNTImageIndex *index = DNTIndexFor(start);
    if (!index) return;
    char where[200];
    DNTDescribe(start, where, sizeof(where));
    DNTLog("gatemap: function %{public}s (%{public}s)", where, gate->checks);
    DNTLogRefs(index, start, "");
}

static void DNTMapSite(uintptr_t call) {
    if (sSiteLogs >= DNTSiteLogLimit) return;
    sSiteLogs++;
    char where[200];
    DNTDescribe(call, where, sizeof(where));
    DNTLog("gatemap: native site %{public}s", where);
}

#pragma mark - API

void DNTGateMapStart(uintptr_t springBoardBase, uintptr_t uiServicesBase) {
    if (sQueue) return;
    sBases[0] = springBoardBase;
    sBases[1] = uiServicesBase;
    sQueue = dispatch_queue_create("com.aimeeaidanu.dynamicnotch.gatemap",
                                   dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(35 * NSEC_PER_SEC)), sQueue, ^{
        @autoreleasepool {
            DNTLog("gatemap: start (%{public}d gate functions)", DNTGateFunctionCount);
            for (int i = 0; i < DNTGateFunctionCount; i++) DNTMapFunction(&kDNTGateFunctions[i]);
            atomic_store(&sStarted, true);
            for (int i = 0; i < DNTPendingSlots; i++) {
                uintptr_t call = atomic_exchange(&sPending[i], 0);
                if (call) DNTMapSite(call);
            }
            DNTLog("gatemap: done; later native sites are mapped as they appear");
        }
    });
}

void DNTGateMapNoteSite(uintptr_t callAddress) {
    if (!sQueue || !callAddress) return;
    if (atomic_load(&sStarted)) {
        dispatch_async(sQueue, ^{
            @autoreleasepool {
                DNTMapSite(callAddress);
            }
        });
        return;
    }
    for (int i = 0; i < DNTPendingSlots; i++) {
        uintptr_t expected = 0;
        if (atomic_compare_exchange_strong(&sPending[i], &expected, callAddress)) return;
    }
}
