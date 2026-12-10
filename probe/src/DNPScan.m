#import "DNPScan.h"
#import "DNPBudget.h"
#import "DNPCode.h"
#import "DNPDecodeRules.h"
#import "DNPLog.h"
#import "DNPRuntime.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <stdlib.h>

static const size_t kDNPChunkBytes = 64 * 1024;
static const size_t kDNPOverlapWords = 4;  // lookahead past a chunk end (subtype compares)
static const size_t kDNPClockEveryWords = 4096;
static const size_t kDNPMemoSlots = 16384;      // power of two
static const size_t kDNPMemoMaxInserts = 12288;  // 75% load
static const unsigned kDNPMaxSitesPerCategory = 48;
static const unsigned kDNPMaxSites = 256;
static const unsigned kDNPMaxClassRefSlots = 16;
static const unsigned kDNPMaxImageRanges = 4096;
static const unsigned kDNPMaxImpClasses = 600;
static const uint32_t kDNPSubtypes[] = { 2532, 2556, 2622, 2796, 2868 };

static const char *const kDNPClassRefClasses[] = {
    "SBSystemApertureStatusBarPillElementProvider",
    "SBSystemApertureController",
    "SBActivitySystemApertureElementObserver",
};
static const unsigned kDNPClassRefClassCount = sizeof(kDNPClassRefClasses) / sizeof(kDNPClassRefClasses[0]);

// Name filter for SpringBoard and SpringBoardUIServices classes indexed for attribution (§6.7 item
// 7, "Names").
static const char *const kDNPImpClassNeedles[] = {
    "SystemAperture", "Jindo", "StatusBarPill", "RecordingIndicator", "Activity", "Curtain",
};

// Categories 0..DNPKnownCount-1 are gate calls, one per known function, so frequent callers of one
// gate cannot crowd out another.
enum {
    DNPCategorySubtype = DNPKnownCount,
    DNPCategoryClassRef,
    DNPCategoryCount,
};

typedef struct {
    uintptr_t pc, target, resolved, arg0, arg1;
    uint32_t value;  // subtype immediate, or classref class index
    uint8_t category, isCall, viaStub;
} DNPSite;

typedef struct {
    uintptr_t start, end;
} DNPRange;

typedef struct {
    uintptr_t textStart, textEnd, objcStart, objcEnd;
    BOOL classRefs;
} DNPScanImage;

// An image the scan covered: its load address, __text bounds and path (owned by dyld).
typedef struct {
    uintptr_t base, start, end;
    const char *path;
} DNPScannedImage;

typedef struct {
    DNPRange *textRanges;  // __TEXT,__text of every loaded image, sorted
    unsigned textRangeCount;
    uintptr_t *memoKeys, *memoValues;
    size_t memoCount, memoSkipped;
    uintptr_t classSlots[kDNPMaxClassRefSlots];
    uint32_t classSlotClass[kDNPMaxClassRefSlots];
    unsigned classSlotCount;
    DNPSite *sites;
    unsigned siteCount, perCategory[DNPCategoryCount], dropped[DNPCategoryCount];
    unsigned long long bytesScanned, bytesPlanned;
    unsigned failedChunks, osFeatureCalls, osFeatureUnnamed;
} DNPScanState;

#pragma mark - Helpers

static BOOL DNPIsSubtype(uint32_t value) {
    for (size_t i = 0; i < sizeof(kDNPSubtypes) / sizeof(kDNPSubtypes[0]); i++) {
        if (kDNPSubtypes[i] == value) return YES;
    }
    return NO;
}

static int DNPCompareRanges(const void *a, const void *b) {
    uintptr_t x = ((const DNPRange *)a)->start, y = ((const DNPRange *)b)->start;
    return x < y ? -1 : x > y;
}

// __TEXT,__text of every loaded image, so "direct call into another image" needs no dladdr.
static void DNPBuildTextRanges(DNPScanState *s) {
    uint32_t count = MIN(_dyld_image_count(), (uint32_t)kDNPMaxImageRanges);
    s->textRanges = calloc(count ? count : 1, sizeof(DNPRange));
    if (!s->textRanges) return;
    for (uint32_t i = 0; i < count; i++) {
        DNPRange range;
        if (DNPSectionRange(_dyld_get_image_header(i), "__TEXT", "__text", &range.start, &range.end)) {
            s->textRanges[s->textRangeCount++] = range;
        }
    }
    qsort(s->textRanges, s->textRangeCount, sizeof(DNPRange), DNPCompareRanges);
}

static BOOL DNPInAnyText(const DNPScanState *s, uintptr_t address) {
    unsigned lo = 0, hi = s->textRangeCount;
    while (lo < hi) {
        unsigned mid = lo + (hi - lo) / 2;
        if (address < s->textRanges[mid].start) hi = mid;
        else if (address >= s->textRanges[mid].end) lo = mid + 1;
        else return YES;
    }
    return NO;
}

// Resolves an out-of-__text branch target once (DNPResolveStubTarget: memory reads only) and
// memoizes the result, 0 included. NO when the memo is full; the target is then counted as skipped.
static BOOL DNPMemoResolve(DNPScanState *s, uintptr_t target, uintptr_t *resolved) {
    size_t mask = kDNPMemoSlots - 1;
    size_t i = (size_t)(((uint64_t)target >> 2) * 0x9E3779B97F4A7C15ull >> 50) & mask;
    while (s->memoKeys[i]) {
        if (s->memoKeys[i] == target) {
            *resolved = s->memoValues[i];
            return YES;
        }
        i = (i + 1) & mask;
    }
    if (s->memoCount >= kDNPMemoMaxInserts) {
        s->memoSkipped++;
        *resolved = 0;
        return NO;
    }
    *resolved = DNPResolveStubTarget(target, NULL);
    s->memoKeys[i] = target;
    s->memoValues[i] = *resolved;
    s->memoCount++;
    return YES;
}

static void DNPAddSite(DNPScanState *s, DNPSite site) {
    if (s->siteCount >= kDNPMaxSites || s->perCategory[site.category] >= kDNPMaxSitesPerCategory) {
        s->dropped[site.category]++;
        return;
    }
    s->perCategory[site.category]++;
    s->sites[s->siteCount++] = site;
}

static BOOL DNPIsApertureFeatureName(NSString *name) {
    NSString *lower = name.lowercaseString;
    return [lower containsString:@"jindo"] || [lower containsString:@"aperture"] || [lower containsString:@"island"];
}

#pragma mark - Visiting

static void DNPCheckBranch(DNPScanState *s, const DNPScanImage *image, uintptr_t pc, uintptr_t target, BOOL isCall,
                           const uintptr_t regs[32]) {
    int known = DNPKnownIndexOf(target);
    uintptr_t resolved = target;
    BOOL viaStub = NO;
    if (known < 0) {
        if (target >= image->textStart && target < image->textEnd) return;  // ordinary in-image code
        if (target >= image->objcStart && target < image->objcEnd) return;  // objc_msgSend$<sel> stub
        if (DNPInAnyText(s, target)) return;  // direct call into another image, not a known gate
        if (!DNPMemoResolve(s, target, &resolved) || !resolved) return;
        known = DNPKnownIndexOf(resolved);
        if (known < 0) return;
        viaStub = YES;
    }
    DNPSite site = { .pc = pc, .target = target, .resolved = resolved, .category = (uint8_t)known,
                     .isCall = (uint8_t)isCall, .viaStub = (uint8_t)viaStub };
    if (known == DNPKnownOSFeatureEnabled) {
        // Only calls whose feature name (x1, from ADRP+ADD) mentions the aperture are recorded.
        s->osFeatureCalls++;
        NSString *feature = regs[1] ? DNPReadCString(regs[1], 64) : nil;
        if (!feature) {
            s->osFeatureUnnamed++;
            return;
        }
        if (!DNPIsApertureFeatureName(feature)) return;
        site.arg0 = regs[0];
        site.arg1 = regs[1];
    }
    DNPAddSite(s, site);
}

// A call whose result is compared with (or that is followed by a move of) an artwork subtype.
static void DNPCheckSubtype(DNPScanState *s, const uint32_t *words, size_t i, size_t have, uintptr_t pc,
                            uintptr_t target) {
    for (size_t k = 1; k <= 3 && i + k < have; k++) {
        uint32_t next = words[i + k], imm = 0;
        BOOL hit = (DNPIsCmpImmediate(next, &imm) && DNPRn(next) == 0 && DNPIsSubtype(imm)) ||
                   (DNPIsMovzUnshifted(next, &imm) && DNPIsSubtype(imm));
        if (hit) {
            DNPAddSite(s, (DNPSite){ .pc = pc, .target = target, .value = imm, .category = DNPCategorySubtype, .isCall = 1 });
            return;
        }
        if (DNPIsDirectCall(next) || DNPIsDirectBranch(next) || DNPIsIndirectCall(next) || DNPIsRet(next)) return;
    }
}

static void DNPVisit(DNPScanState *s, const DNPScanImage *image, const uint32_t *words, size_t i, size_t have,
                     uintptr_t pc, uintptr_t regs[32]) {
    uint32_t insn = words[i];
    if (DNPIsDirectBranch(insn) || DNPIsDirectCall(insn)) {
        BOOL isCall = DNPIsDirectCall(insn);
        uintptr_t target = DNPBranchImm26Target(insn, pc);
        DNPCheckBranch(s, image, pc, target, isCall, regs);
        if (isCall) {
            DNPCheckSubtype(s, words, i, have, pc, target);
            DNPForgetCallerSaved(regs);
        } else {
            memset(regs, 0, 32 * sizeof(uintptr_t));  // control leaves this straight-line run
        }
        return;
    }
    if (DNPIsRet(insn) || DNPIsIndirectBranch(insn)) {
        memset(regs, 0, 32 * sizeof(uintptr_t));
        return;
    }
    uintptr_t address = 0;
    DNPNote note = DNPTrackInstruction(insn, pc, regs, &address);
    if (note == DNPNoteLoad && image->classRefs) {
        for (unsigned k = 0; k < s->classSlotCount; k++) {
            if (s->classSlots[k] != address) continue;
            DNPAddSite(s, (DNPSite){ .pc = pc, .target = address, .value = s->classSlotClass[k],
                                     .category = DNPCategoryClassRef });
            break;
        }
    }
}

// Scans [start, end). Returns NO if the budget stopped it. Unreadable chunks are counted and skipped.
static BOOL DNPScanRange(DNPScanState *s, const DNPScanImage *image, uint32_t *buffer) {
    uintptr_t start = image->textStart, end = image->textEnd;
    s->bytesPlanned += end - start;
    uintptr_t regs[32] = {0};
    for (uintptr_t chunk = start; chunk < end; chunk += kDNPChunkBytes) {
        if (DNPBudgetPast(DNPScanStopMs)) return NO;
        size_t body = MIN(kDNPChunkBytes, (size_t)(end - chunk)) / 4;
        size_t have = MIN(body + kDNPOverlapWords, (size_t)(end - chunk) / 4);
        if (!DNPRead(chunk, buffer, have * 4)) {
            have = body;
            if (have == 0 || !DNPRead(chunk, buffer, have * 4)) {
                s->failedChunks++;
                memset(regs, 0, sizeof(regs));
                continue;
            }
        }
        for (size_t i = 0; i < body; i++) {
            if (i && i % kDNPClockEveryWords == 0 && DNPBudgetPast(DNPScanStopMs)) {
                s->bytesScanned += i * 4;
                return NO;
            }
            DNPVisit(s, image, buffer, i, have, chunk + i * 4, regs);
        }
        s->bytesScanned += body * 4;
    }
    return YES;
}

// __objc_classrefs slots that hold one of kDNPClassRefClasses.
static void DNPFindClassRefSlots(DNPScanState *s, const struct mach_header *header) {
    Class classes[kDNPClassRefClassCount];
    for (unsigned c = 0; c < kDNPClassRefClassCount; c++) classes[c] = objc_getClass(kDNPClassRefClasses[c]);
    static const char *const segments[] = { "__DATA_CONST", "__DATA", "__AUTH_CONST", "__AUTH", "__DATA_DIRTY" };
    for (size_t g = 0; g < sizeof(segments) / sizeof(segments[0]); g++) {
        uintptr_t start = 0, end = 0;
        if (!DNPSectionRange(header, segments[g], "__objc_classrefs", &start, &end)) continue;
        size_t bytes = MIN((size_t)(end - start), (size_t)(256 * 1024)) & ~(size_t)7;
        uint64_t *slots = malloc(bytes ? bytes : 8);
        if (!slots) continue;
        if (bytes && DNPRead(start, slots, bytes)) {
            for (size_t i = 0; i < bytes / 8; i++) {
                uintptr_t value = DNPStrip((uintptr_t)slots[i]);
                for (unsigned c = 0; c < kDNPClassRefClassCount; c++) {
                    if (!classes[c] || value != (uintptr_t)(__bridge void *)classes[c]) continue;
                    if (s->classSlotCount < kDNPMaxClassRefSlots) {
                        s->classSlots[s->classSlotCount] = start + i * 8;
                        s->classSlotClass[s->classSlotCount++] = c;
                    }
                }
            }
        } else {
            DNPLog(@"[scan] %s,__objc_classrefs unreadable", segments[g]);
        }
        free(slots);
    }
    for (unsigned k = 0; k < s->classSlotCount; k++) {
        DNPLogDetail(@"[scan] classref slot for %s at %@", kDNPClassRefClasses[s->classSlotClass[k]],
                     DNPSymbolize(s->classSlots[k]));
    }
    DNPLog(@"[scan] %u classref slot(s) found for %u classes", s->classSlotCount, kDNPClassRefClassCount);
}

#pragma mark - Attribution

typedef struct {
    uintptr_t imp;
    const char *className;
    SEL selector;
    BOOL isClassMethod;
} DNPImpEntry;

typedef struct {
    DNPImpEntry *entries;
    size_t count, capacity;
    unsigned classes;
    BOOL complete;
} DNPImpTable;

static int DNPCompareImps(const void *a, const void *b) {
    uintptr_t x = ((const DNPImpEntry *)a)->imp, y = ((const DNPImpEntry *)b)->imp;
    return x < y ? -1 : x > y;
}

static void DNPAddMethods(DNPImpTable *table, Class cls, const char *name, BOOL isClassMethod, const DNPRange *ranges,
                          unsigned rangeCount) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(isClassMethod ? object_getClass((id)cls) : cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        uintptr_t imp = DNPStrip((uintptr_t)method_getImplementation(methods[i]));
        BOOL inRange = NO;
        for (unsigned r = 0; r < rangeCount && !inRange; r++) inRange = imp >= ranges[r].start && imp < ranges[r].end;
        if (!inRange) continue;
        if (table->count == table->capacity) {
            size_t capacity = table->capacity ? table->capacity * 2 : 1024;
            DNPImpEntry *grown = realloc(table->entries, capacity * sizeof(DNPImpEntry));
            if (!grown) {
                table->complete = NO;
                break;
            }
            table->entries = grown;
            table->capacity = capacity;
        }
        table->entries[table->count++] = (DNPImpEntry){ imp, name, method_getName(methods[i]), isClassMethod };
    }
    free(methods);
}

// IMP table from a bounded class set (no objc_copyClassList): name-filtered classes of every scanned
// image, plus the manifest. objc_getClass does not run +initialize. Stops at the first per-class
// clock check past DNPOptionalStopMs.
static void DNPBuildImpTable(DNPImpTable *table, const DNPScannedImage *images, unsigned imageCount,
                             const DNPRange *ranges, unsigned rangeCount) {
    memset(table, 0, sizeof(*table));
    table->complete = YES;
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (unsigned m = 0; m < imageCount; m++) {
        if (!images[m].path) continue;
        unsigned int count = 0;
        const char **imageClasses = objc_copyClassNamesForImage(images[m].path, &count);
        for (unsigned int i = 0; i < count; i++) {
            // Swift classes (mangled "_Tt..." or "Module.Class" names) are skipped: looking them up can
            // initialize Swift metadata, and their methods are not named by the ObjC selector anyway.
            if (strncmp(imageClasses[i], "_Tt", 3) == 0 || strchr(imageClasses[i], '.')) continue;
            for (size_t n = 0; n < sizeof(kDNPImpClassNeedles) / sizeof(kDNPImpClassNeedles[0]); n++) {
                if (strstr(imageClasses[i], kDNPImpClassNeedles[n])) {
                    NSString *name = @(imageClasses[i]);
                    if (name) [names addObject:name];
                    break;
                }
            }
        }
        free(imageClasses);
    }
    [names addObject:@"UISDisplayContext"];
    [names addObject:@"UISDisplaySingleRectShape"];
    [names addObjectsFromArray:[DNPManifestClassNames() sortedArrayUsingSelector:@selector(compare:)]];
    for (NSString *name in names) {
        if (table->classes >= kDNPMaxImpClasses || DNPBudgetPast(DNPOptionalStopMs)) {
            table->complete = NO;
            break;
        }
        Class cls = objc_getClass(name.UTF8String);
        if (!cls) continue;
        table->classes++;
        const char *className = class_getName(cls);  // owned by the runtime, valid for the process
        DNPAddMethods(table, cls, className, NO, ranges, rangeCount);
        DNPAddMethods(table, cls, className, YES, ranges, rangeCount);
    }
    if (table->count) qsort(table->entries, table->count, sizeof(DNPImpEntry), DNPCompareImps);
}

// Exact dli_saddr match only; no nearest-preceding-IMP guess (RESEARCH.md §6.7 item 7).
static NSString *DNPAttribute(const DNPImpTable *table, uintptr_t pc) {
    Dl_info info;
    if (!DNPDladdr(pc, &info)) return @"(no image)";
    uintptr_t function = DNPStrip((uintptr_t)info.dli_saddr);
    if (function && table->count) {
        DNPImpEntry key = { .imp = function };
        const DNPImpEntry *hit = bsearch(&key, table->entries, table->count, sizeof(DNPImpEntry), DNPCompareImps);
        if (hit) {
            return [NSString stringWithFormat:@"%c[%s %s]+0x%lx", hit->isClassMethod ? '+' : '-', hit->className,
                    sel_getName(hit->selector), (unsigned long)(pc - function)];
        }
    }
    if (info.dli_sname && strcmp(info.dli_sname, "<redacted>") != 0 && function) {
        return [NSString stringWithFormat:@"%s+0x%lx", info.dli_sname, (unsigned long)(pc - function)];
    }
    return [NSString stringWithFormat:@"(unattributed) function %@", function ? DNPImageOffsetToken(function) : @"?"];
}

static NSString *DNPDescribeCallTarget(uintptr_t target) {
    BOOL isObjcStub = NO;
    NSString *selector = DNPObjcStubSelector(target, &isObjcStub);
    if (isObjcStub) return selector ? [NSString stringWithFormat:@"objc_msgSend$%@", selector] : @"(undecoded objc stub)";
    if (DNPInImageText(target)) return DNPSymbolize(target);
    uintptr_t resolved = DNPResolveStubTarget(target, NULL);
    return resolved ? [NSString stringWithFormat:@"stub %@ -> %@", DNPSymbolize(target), DNPSymbolize(resolved)]
                    : [NSString stringWithFormat:@"%@ (unresolved)", DNPSymbolize(target)];
}

static NSString *DNPCategoryName(unsigned category) {
    if (category < DNPKnownCount) return [NSString stringWithFormat:@"calls %s", DNPKnownName((DNPKnown)category)];
    return category == DNPCategorySubtype ? @"subtype-compare" : @"classref";
}

// "<image>_<offset>" of a site, from the scanned image's load address (no dladdr). Same format as
// DNPImageOffsetToken.
static NSString *DNPSiteToken(const DNPScannedImage *images, unsigned imageCount, uintptr_t pc) {
    for (unsigned m = 0; m < imageCount; m++) {
        if (!images[m].path || pc < images[m].start || pc >= images[m].end) continue;
        const char *slash = strrchr(images[m].path, '/');
        return [NSString stringWithFormat:@"%s_%lx", slash ? slash + 1 : images[m].path,
                (unsigned long)(pc - images[m].base)];
    }
    return DNPImageOffsetToken(pc);
}

// Prints one site. With `describe` NO (attribution time budget spent) only the token, category,
// constant facts and words are printed: no dladdr, no stub resolution.
static void DNPPrintSite(const DNPSite *site, const DNPImpTable *table, NSString *token, BOOL describe) {
    // "[found] <token>" first, so scripts/disasm-words.sh picks up the words below.
    DNPLogDetail(@"[found] site_%@ (%@) in %@", token, DNPCategoryName(site->category),
                 describe ? DNPAttribute(table, site->pc) : @"(not attributed: time budget)");
    if (site->category < DNPKnownCount) {
        NSString *how = !site->viaStub ? @"direct"
                        : describe     ? [NSString stringWithFormat:@"via stub %@", DNPSymbolize(site->target)]
                                       : @"via stub";
        NSString *args = @"";
        if (site->category == DNPKnownOSFeatureEnabled) {
            args = [NSString stringWithFormat:@" domain=\"%@\" feature=\"%@\"",
                    (site->arg0 ? DNPReadCString(site->arg0, 64) : nil) ?: @"?", DNPReadCString(site->arg1, 64) ?: @"?"];
        }
        DNPLogDetail(@"   %@ %s (%@)%@", site->isCall ? @"bl" : @"b ", DNPKnownName((DNPKnown)site->category), how, args);
    } else if (site->category == DNPCategorySubtype) {
        DNPLogDetail(@"   bl %@, then #%u", describe ? DNPDescribeCallTarget(site->target) : @"(target not described)",
                     site->value);
    } else {
        DNPLogDetail(@"   ldr classref %s%@", kDNPClassRefClasses[site->value % kDNPClassRefClassCount],
                     describe ? [NSString stringWithFormat:@" [%@]", DNPSymbolize(site->target)] : @"");
    }
    // Nine words from site-0x10 to site+0x10; the site instruction is the fifth.
    uint32_t w[9];
    if (DNPRead(site->pc - 16, w, sizeof(w))) {
        DNPLogDetail(@"   words -0x010: %08x %08x %08x %08x %08x %08x %08x %08x %08x", w[0], w[1], w[2], w[3], w[4], w[5],
                     w[6], w[7], w[8]);
    } else {
        DNPLogDetail(@"   (words unreadable)");
    }
}

#pragma mark - Entry point

static BOOL DNPScanImageForKnown(DNPScanState *s, DNPKnown gate, BOOL classRefs, uint32_t *buffer,
                                 DNPScannedImage *scanned) {
    uintptr_t gateAddress = DNPKnownAddress(gate);
    Dl_info info;
    if (!gateAddress || !DNPDladdr(gateAddress, &info) || !info.dli_fbase) {
        DNPLog(@"[scan] %s not found; its image is not scanned", DNPKnownName(gate));
        return NO;
    }
    const struct mach_header *header = (const struct mach_header *)info.dli_fbase;
    DNPScanImage image = { .classRefs = classRefs };
    if (!DNPSectionRange(header, "__TEXT", "__text", &image.textStart, &image.textEnd)) {
        DNPLog(@"[scan] %s: no __TEXT,__text", info.dli_fname ? info.dli_fname : "?");
        return NO;
    }
    DNPSectionRange(header, "__TEXT", "__objc_stubs", &image.objcStart, &image.objcEnd);
    if (classRefs) DNPFindClassRefSlots(s, header);
    *scanned = (DNPScannedImage){ (uintptr_t)info.dli_fbase, image.textStart, image.textEnd, info.dli_fname };
    double before = DNPBudgetElapsedMs();
    BOOL complete = DNPScanRange(s, &image, buffer);
    DNPLog(@"[scan] %@: %s in %.0f ms (%lu KiB __text)", @(info.dli_fname ?: "?").lastPathComponent,
           complete ? "scanned" : "truncated (time budget)", DNPBudgetElapsedMs() - before,
           (unsigned long)((image.textEnd - image.textStart) / 1024));
    return complete;
}

// Scans SpringBoard, then SpringBoardUIServices if time remains, and prints the sites.
static BOOL DNPRunScan(DNPScanState *s, uint32_t *buffer, unsigned *sitesDropped) {
    DNPBuildTextRanges(s);
    DNPScannedImage images[2] = { { 0, 0, 0, NULL }, { 0, 0, 0, NULL } };
    // SBEnableJindo locates SpringBoard; SBUIIsSystemApertureEnabled locates SpringBoardUIServices.
    BOOL complete = DNPScanImageForKnown(s, DNPKnownSBEnableJindo, YES, buffer, &images[0]);
    if (complete && !DNPBudgetPast(DNPScanStopMs)) {
        if (!DNPScanImageForKnown(s, DNPKnownSBUIIsSystemApertureEnabled, NO, buffer, &images[1])) complete = NO;
    } else {
        DNPLog(@"[scan] SpringBoardUIServices not scanned (%s, %.0f ms elapsed)",
               complete ? "time budget" : "SpringBoard scan incomplete", DNPBudgetElapsedMs());
        complete = NO;
    }
    complete = complete && s->failedChunks == 0 && s->memoSkipped == 0;

    DNPRange ranges[2];
    unsigned rangeCount = 0;
    for (unsigned m = 0; m < 2; m++) {
        if (images[m].start) ranges[rangeCount++] = (DNPRange){ images[m].start, images[m].end };
    }
    DNPImpTable table = { 0 };
    if (s->siteCount && rangeCount) DNPBuildImpTable(&table, images, 2, ranges, rangeCount);
    // Attribution (dladdr, stub resolution) is optional work: once past DNPOptionalStopMs the remaining
    // sites are printed with token, category and words only.
    unsigned notAttributed = 0;
    BOOL describe = YES;
    for (unsigned i = 0; i < s->siteCount; i++) {
        if (describe && DNPBudgetPast(DNPOptionalStopMs)) describe = NO;
        if (!describe) notAttributed++;
        DNPPrintSite(&s->sites[i], &table, DNPSiteToken(images, 2, s->sites[i].pc), describe);
    }
    free(table.entries);

    unsigned dropped = 0;
    NSMutableString *perCategory = [NSMutableString string];
    for (unsigned c = 0; c < DNPCategoryCount; c++) {
        [perCategory appendFormat:@" [%@]=%u", DNPCategoryName(c), s->perCategory[c]];
        if (s->dropped[c]) [perCategory appendFormat:@"(+%u dropped)", s->dropped[c]];
        dropped += s->dropped[c];
    }
    *sitesDropped = dropped;
    DNPLog(@"[scan] sites:%@", perCategory);
    DNPLog(@"[scan] osFeatureCalls=%u withoutTrackedName=%u impClasses=%u impMethods=%lu impTableComplete=%d "
           @"sitesDropped=%u sitesNotAttributed=%u",
           s->osFeatureCalls, s->osFeatureUnnamed, table.classes, (unsigned long)table.count,
           s->siteCount ? table.complete : YES, dropped, notAttributed);
    DNPLog(@"[scan] bytesScanned=%llu/%llu failedChunks=%u uniqueStubTargets=%lu memoSkipped=%lu scanComplete=%d "
           @"elapsedMs=%.0f",
           s->bytesScanned, s->bytesPlanned, s->failedChunks, (unsigned long)s->memoCount,
           (unsigned long)s->memoSkipped, complete, DNPBudgetElapsedMs());
    return complete;
}

BOOL DNPLogCallSiteScan(unsigned *sitesDropped) {
    *sitesDropped = 0;
    DNPLogSection(@"Call-site scan (static, bounded; nothing is called)");
    if (DNPBudgetPast(DNPScanStopMs)) {
        DNPLog(@"[scan] skipped: time budget (%.0f ms elapsed); scanComplete=0", DNPBudgetElapsedMs());
        return NO;
    }
    DNPLog(@"[scan] starting at %.0f ms elapsed (stops at the first check past %.0f ms)", DNPBudgetElapsedMs(),
           DNPScanStopMs);
    DNPScanState s = { 0 };
    uint32_t *buffer = malloc(kDNPChunkBytes + kDNPOverlapWords * 4);
    s.memoKeys = calloc(kDNPMemoSlots, sizeof(uintptr_t));
    s.memoValues = calloc(kDNPMemoSlots, sizeof(uintptr_t));
    s.sites = calloc(kDNPMaxSites, sizeof(DNPSite));
    BOOL complete = NO;
    if (buffer && s.memoKeys && s.memoValues && s.sites) {
        complete = DNPRunScan(&s, buffer, sitesDropped);
    } else {
        DNPLog(@"[scan] skipped: out of memory; scanComplete=0");
    }
    free(s.textRanges);
    free(s.memoKeys);
    free(s.memoValues);
    free(s.sites);
    free(buffer);
    return complete;
}
