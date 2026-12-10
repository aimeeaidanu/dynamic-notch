#import "DNPCode.h"
#import "DNPEnvironment.h"
#import <dlfcn.h>
#import <mach-o/getsect.h>
#import <mach/mach.h>
#import <ptrauth.h>

// Exported by libdyld (libSystem.B.tbd); declared in dyld's private dyld_priv.h as
// `const void* _dyld_get_shared_cache_range(size_t* length)`. A read-only query of the cache mapping.
extern const void *_dyld_get_shared_cache_range(size_t *length);

#pragma mark - Memory

BOOL DNPRead(uintptr_t address, void *buffer, size_t length) {
    if (address == 0 || length == 0) return NO;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)address, length, (vm_address_t)buffer, &outSize);
    return kr == KERN_SUCCESS && outSize == length;
}

uintptr_t DNPStrip(uintptr_t pointer) {
    return (uintptr_t)ptrauth_strip((void *)pointer, ptrauth_key_asia);
}

// dladdr walks the loaded images and is the most expensive call the probe makes (worst for an
// address in no image). The same addresses recur across dumps, stub lines and scan sites, so results
// (misses included) are memoized per address. Images never unload from SpringBoard during the run,
// so the cached name pointers stay valid. Only the main-thread probe run uses this table; it is
// allocated on first use and freed by DNPDladdrCacheFree. When it is full or cannot be allocated,
// lookups fall through to dladdr uncached.
typedef struct {
    uintptr_t address;
    Dl_info info;
    BOOL found;
} DNPDlEntry;

static const size_t kDNPDlSlots = 2048;      // power of two
static const size_t kDNPDlMaxInserts = 1536;  // 75% load
static DNPDlEntry *sDlTable;
static size_t sDlUsed;

void DNPDladdrCacheFree(void) {
    free(sDlTable);
    sDlTable = NULL;
    sDlUsed = 0;
}

BOOL DNPDladdr(uintptr_t address, Dl_info *info) {
    memset(info, 0, sizeof(*info));
    if (!address) return NO;
    if (!sDlTable) sDlTable = calloc(kDNPDlSlots, sizeof(DNPDlEntry));
    if (!sDlTable) return dladdr((const void *)address, info) != 0;
    size_t mask = kDNPDlSlots - 1;
    size_t i = (size_t)(((uint64_t)address >> 2) * 0x9E3779B97F4A7C15ull >> 53) & mask;
    while (sDlTable[i].address) {
        if (sDlTable[i].address == address) {
            *info = sDlTable[i].info;
            return sDlTable[i].found;
        }
        i = (i + 1) & mask;
    }
    BOOL found = dladdr((const void *)address, info) != 0;
    if (!found) memset(info, 0, sizeof(*info));
    if (sDlUsed < kDNPDlMaxInserts) {
        sDlTable[i] = (DNPDlEntry){ address, *info, found };
        sDlUsed++;
    }
    return found;
}

NSString *DNPSymbolize(uintptr_t address) {
    Dl_info info;
    if (address == 0 || !DNPDladdr(address, &info)) {
        return [NSString stringWithFormat:@"0x%lx (not in any image)", (unsigned long)address];
    }
    NSString *image = info.dli_fname ? @(info.dli_fname).lastPathComponent : @"?";
    if (info.dli_sname && info.dli_saddr) {
        uintptr_t delta = address - (uintptr_t)info.dli_saddr;
        return delta ? [NSString stringWithFormat:@"%@`%s+0x%lx", image, info.dli_sname, (unsigned long)delta]
                     : [NSString stringWithFormat:@"%@`%s", image, info.dli_sname];
    }
    return [NSString stringWithFormat:@"%@+0x%lx", image, (unsigned long)(address - (uintptr_t)info.dli_fbase)];
}

// Tweaks on this rootless target load from /var/jb (or its /private/preboot realpath); ElleKit
// trampolines live in anonymous memory. Neither matches DNPIsAppleImage.
BOOL DNPIsSystemAddress(uintptr_t address) {
    Dl_info info;
    if (address == 0 || !DNPDladdr(address, &info)) return NO;
    return DNPIsAppleImage(info.dli_fname, (const struct mach_header *)info.dli_fbase);
}

NSString *DNPImageOffsetToken(uintptr_t address) {
    Dl_info info;
    if (address && DNPDladdr(address, &info) && info.dli_fname && info.dli_fbase) {
        NSString *image = [@(info.dli_fname).lastPathComponent stringByReplacingOccurrencesOfString:@" "
                                                                                          withString:@"_"];
        return [NSString stringWithFormat:@"%@_%lx", image, (unsigned long)(address - (uintptr_t)info.dli_fbase)];
    }
    return [NSString stringWithFormat:@"anon_%lx", (unsigned long)address];
}

NSString *DNPReadCString(uintptr_t address, size_t maxLength) {
    char buffer[257] = {0};
    size_t limit = MIN(maxLength, sizeof(buffer) - 1), have = 0;
    // Read up to the next 4 KiB boundary at a time (every 16 KiB page boundary is one), so the read
    // never spans a mapped and an unmapped page.
    while (have < limit) {
        uintptr_t at = address + have;
        size_t chunk = MIN(limit - have, (size_t)(0x1000 - (at & 0xFFF)));
        if (!DNPRead(at, buffer + have, chunk)) break;
        if (memchr(buffer + have, 0, chunk)) {
            have += chunk;
            break;
        }
        have += chunk;
    }
    size_t i = 0;
    for (; i < have && buffer[i]; i++) {
        if (buffer[i] < 0x20 || buffer[i] > 0x7e) return nil;
    }
    if (i == 0 || i >= have) return nil;  // empty, unreadable, or no terminator within maxLength
    buffer[i] = 0;
    return @(buffer);
}

#pragma mark - Images and sections

static BOOL DNPSharedCacheRange(uintptr_t *start, uintptr_t *end) {
    static uintptr_t sStart, sEnd;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        size_t length = 0;
        const void *base = _dyld_get_shared_cache_range(&length);
        if (base && length) {
            sStart = (uintptr_t)base;
            sEnd = sStart + length;
        }
    });
    *start = sStart;
    *end = sEnd;
    return sStart != 0;
}

BOOL DNPInSharedCache(uintptr_t address) {
    uintptr_t start, end;
    return DNPSharedCacheRange(&start, &end) && address >= start && address < end;
}

BOOL DNPSharedCacheDistances(uintptr_t address, uint64_t *toStart, uint64_t *toEnd) {
    uintptr_t start, end;
    if (!DNPSharedCacheRange(&start, &end) || address < start || address >= end) return NO;
    *toStart = address - start;
    *toEnd = end - address;
    return YES;
}

BOOL DNPSectionRange(const struct mach_header *header, const char *segment, const char *section,
                     uintptr_t *start, uintptr_t *end) {
    *start = *end = 0;
    if (!header || header->magic != MH_MAGIC_64) return NO;
    unsigned long size = 0;
    uint8_t *data = getsectiondata((const struct mach_header_64 *)header, segment, section, &size);
    if (!data || size == 0) return NO;
    *start = (uintptr_t)data;
    *end = (uintptr_t)data + size;
    return YES;
}

#pragma mark - Known functions

static const char *const kDNPKnownNames[DNPKnownCount] = {
    "SBEnableJindo",
    "SBSEnableJindo",
    "SBSIsSystemApertureAvailable",
    "SBUIIsSystemApertureEnabled",
    "SBFEffectiveArtworkSubtype",
    // dlsym adds the leading underscore, so this finds the Mach-O symbol __os_feature_enabled_impl.
    "_os_feature_enabled_impl",
};

static const uintptr_t *DNPKnownTable(void) {
    static uintptr_t table[DNPKnownCount];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (unsigned i = 0; i < DNPKnownCount; i++) {
            table[i] = DNPStrip((uintptr_t)dlsym(RTLD_DEFAULT, kDNPKnownNames[i]));  // lookup only
        }
    });
    return table;
}

const char *DNPKnownName(DNPKnown index) {
    return (unsigned)index < DNPKnownCount ? kDNPKnownNames[index] : "?";
}

uintptr_t DNPKnownAddress(DNPKnown index) {
    return (unsigned)index < DNPKnownCount ? DNPKnownTable()[index] : 0;
}

int DNPKnownIndexOf(uintptr_t address) {
    if (!address) return -1;
    const uintptr_t *table = DNPKnownTable();
    for (int i = 0; i < DNPKnownCount; i++) {
        if (table[i] == address) return i;
    }
    return -1;
}

#pragma mark - Stubs

static DNPStubKind DNPDecodeAt(uintptr_t address, uintptr_t *value) {
    uint32_t w[4] = {0};
    *value = 0;
    // Stubs are at least two instructions; a 16-byte read can fail at the end of a mapping.
    if (!DNPRead(address, w, sizeof(w)) && !DNPRead(address, w, 8)) return DNPStubNone;
    return DNPDecodeStub(w, address, value);
}

static uintptr_t DNPFinishStub(DNPStubKind kind, uintptr_t value) {
    if (kind == DNPStubDirect) return value;
    if (kind == DNPStubSlot) {
        uint64_t pointer = 0;
        if (!DNPRead(value, &pointer, sizeof(pointer)) || pointer == 0) return 0;
        return DNPStrip((uintptr_t)pointer);
    }
    return 0;
}

uintptr_t DNPResolveStubTarget(uintptr_t target, DNPStubKind *kind) {
    uintptr_t value = 0;
    DNPStubKind first = DNPDecodeAt(target, &value);
    if (kind) *kind = first;
    if (first != DNPStubHop) return DNPFinishStub(first, value);
    uintptr_t hop = value, second = 0;
    DNPStubKind next = DNPDecodeAt(hop, &second);
    if (next == DNPStubSlot || next == DNPStubDirect) {
        if (kind) *kind = next;
        return DNPFinishStub(next, second);
    }
    return hop;  // one hop only; a second B (or no stub shape) ends resolution at the hop target
}

const char *DNPStubKindName(DNPStubKind kind) {
    switch (kind) {
        case DNPStubSlot: return "slot";
        case DNPStubDirect: return "direct";
        case DNPStubHop: return "hop";
        default: return "none";
    }
}

#pragma mark - __objc_stubs

typedef struct {
    uintptr_t base, textStart, textEnd, objcStart, objcEnd;
} DNPImageSections;

// Section bounds of the image containing `address`. Images never unload from SpringBoard during the
// run, so a small cache avoids repeating getsectiondata for every branch, and an address inside a
// cached image's __text or __objc_stubs needs no dladdr at all. Images past the cache size are
// looked up uncached. NO if the address is in no image.
static BOOL DNPImageSectionsForAddress(uintptr_t address, DNPImageSections *out) {
    static DNPImageSections cache[16];
    static unsigned used;
    memset(out, 0, sizeof(*out));
    if (!address) return NO;
    for (unsigned i = 0; i < used; i++) {
        if ((address >= cache[i].textStart && address < cache[i].textEnd) ||
            (address >= cache[i].objcStart && address < cache[i].objcEnd)) {
            *out = cache[i];
            return YES;
        }
    }
    Dl_info info;
    if (!DNPDladdr(address, &info) || !info.dli_fbase) return NO;
    uintptr_t base = (uintptr_t)info.dli_fbase;
    for (unsigned i = 0; i < used; i++) {
        if (cache[i].base == base) {
            *out = cache[i];
            return YES;
        }
    }
    const struct mach_header *header = (const struct mach_header *)info.dli_fbase;
    out->base = base;
    DNPSectionRange(header, "__TEXT", "__text", &out->textStart, &out->textEnd);
    DNPSectionRange(header, "__TEXT", "__objc_stubs", &out->objcStart, &out->objcEnd);
    if (used < sizeof(cache) / sizeof(cache[0])) cache[used++] = *out;
    return YES;
}

BOOL DNPObjcStubsRangeForAddress(uintptr_t address, uintptr_t *start, uintptr_t *end) {
    DNPImageSections sections;
    DNPImageSectionsForAddress(address, &sections);
    *start = sections.objcStart;
    *end = sections.objcEnd;
    return *start != 0;
}

BOOL DNPInImageText(uintptr_t address) {
    DNPImageSections sections;
    return DNPImageSectionsForAddress(address, &sections) && address >= sections.textStart &&
           address < sections.textEnd;
}

NSString *DNPObjcStubSelector(uintptr_t target, BOOL *isObjcStub) {
    uintptr_t start = 0, end = 0;
    *isObjcStub = DNPObjcStubsRangeForAddress(target, &start, &end) && target >= start && target < end;
    if (!*isObjcStub) return nil;
    uint32_t w[8] = {0};
    size_t length = MIN(sizeof(w), (size_t)(end - target)) & ~(size_t)3;
    if (length < 12 || !DNPRead(target, w, length)) return nil;
    uintptr_t address = 0;
    DNPSelectorKind kind = DNPDecodeObjcStub(w, target, &address);
    if (kind == DNPSelectorRef) {
        uint64_t pointer = 0;
        if (!DNPRead(address, &pointer, sizeof(pointer)) || !pointer) return nil;
        return DNPReadCString(DNPStrip((uintptr_t)pointer), 256);
    }
    if (kind == DNPSelectorString) return DNPReadCString(address, 256);
    return nil;
}
