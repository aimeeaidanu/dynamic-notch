// DNPCode: read-only helpers for static inspection of code and data in SpringBoard's process.
//
// Memory is only read with vm_read_overwrite (a failed read returns NO instead of faulting).
// Nothing here calls into inspected code: gate functions are located with dlsym and compared as
// pointers, never called.

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach-o/loader.h>
#import "DNPDecodeRules.h"

NS_ASSUME_NONNULL_BEGIN

BOOL DNPRead(uintptr_t address, void *buffer, size_t length);
/// Removes the pointer-authentication signature (user-space pointers strip identically for every key).
uintptr_t DNPStrip(uintptr_t pointer);
/// dladdr, memoized per address for the run (misses included). Main thread only.
BOOL DNPDladdr(uintptr_t address, Dl_info *info);
/// Frees the DNPDladdr memo (end of the probe run).
void DNPDladdrCacheFree(void);
/// "image`symbol+0xoff", "image+0xoff", or "0x... (not in any image)". The absolute form is only
/// produced for addresses outside every image (DEVICE_TESTING.md §4.1).
NSString *DNPSymbolize(uintptr_t address);
/// YES if the address lies in an Apple image (see DNPIsAppleImage).
BOOL DNPIsSystemAddress(uintptr_t address);
/// Whitespace-free "<image>_<offset>" token, stable across boots; "anon_<address>" outside images.
NSString *DNPImageOffsetToken(uintptr_t address);
/// Printable C string, or nil. maxLength counts bytes read including the NUL terminator (at most 256), so the
/// string has 1..MIN(maxLength, 256) - 1 characters. Reads never cross into the next page in
/// one request, so a string at the end of a mapping is still found.
NSString *_Nullable DNPReadCString(uintptr_t address, size_t maxLength);

/// YES if the address lies inside the dyld shared cache range of this process.
BOOL DNPInSharedCache(uintptr_t address);
/// Distance in bytes from the address to the start and end of the shared cache range. NO if the
/// address is outside it or the range is unavailable.
BOOL DNPSharedCacheDistances(uintptr_t address, uint64_t *toStart, uint64_t *toEnd);
/// Bounds of a section in a loaded 64-bit image (getsectiondata). NO if absent or empty.
BOOL DNPSectionRange(const struct mach_header *header, const char *segment, const char *section,
                     uintptr_t *start, uintptr_t *end);

/// Gate functions the stub resolver and the call-site scan compare against (dlsym lookups only).
typedef enum {
    DNPKnownSBEnableJindo = 0,
    DNPKnownSBSEnableJindo,
    DNPKnownSBSIsSystemApertureAvailable,
    DNPKnownSBUIIsSystemApertureEnabled,
    DNPKnownSBFEffectiveArtworkSubtype,
    DNPKnownOSFeatureEnabled,  // _os_feature_enabled_impl
    DNPKnownCount
} DNPKnown;

const char *DNPKnownName(DNPKnown index);
/// Stripped address of a known function, or 0 if dlsym did not find it.
uintptr_t DNPKnownAddress(DNPKnown index);
/// Index of the known function at exactly this address, or -1.
int DNPKnownIndexOf(uintptr_t address);

/// Resolves a branch target through one import/branch stub (DNPDecodeStub), following at most one
/// leading B hop. Returns the stripped final address, or 0 if the target does not decode as a stub
/// or its pointer slot is unreadable or empty. `kind` receives the decoded shape (the shape after a
/// hop, or DNPStubHop when the hop target itself does not decode, which then returns that target).
uintptr_t DNPResolveStubTarget(uintptr_t target, DNPStubKind *_Nullable kind);
const char *DNPStubKindName(DNPStubKind kind);

/// YES if the address lies in the __TEXT,__text section of its image (an ordinary function, not a
/// stub). Only targets outside __text are decoded as stubs.
BOOL DNPInImageText(uintptr_t address);
/// Bounds of __TEXT,__objc_stubs of the image containing `address` (cached per image).
BOOL DNPObjcStubsRangeForAddress(uintptr_t address, uintptr_t *start, uintptr_t *end);
/// If `target` lies in its image's __TEXT,__objc_stubs, sets *isObjcStub and returns the selector
/// name of the objc_msgSend$<sel> stub, or nil if its words do not decode.
NSString *_Nullable DNPObjcStubSelector(uintptr_t target, BOOL *isObjcStub);

NS_ASSUME_NONNULL_END
