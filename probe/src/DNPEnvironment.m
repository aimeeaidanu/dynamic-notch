#import "DNPEnvironment.h"
#import "DNPBudget.h"
#import "DNPLog.h"
#import <limits.h>
#import <mach-o/dyld.h>
#import <stdlib.h>
#import <sys/sysctl.h>
#import <unistd.h>

// libMobileGestalt (exported, see SDK libMobileGestalt.tbd). Only queried, never modified.
// Community headers disagree on whether there is a second (options) parameter; declaring it and
// always passing NULL is correct for either real signature.
extern CFTypeRef MGCopyAnswer(CFStringRef property, CFDictionaryRef _Nullable options);

NSString *const DNPTargetProductType = @"iPhone14,7";
NSString *const DNPTargetBuild = @"20E252";  // excludes Rapid Security Response 16.4.1 (a)
const NSInteger DNPTargetMajor = 16, DNPTargetMinor = 4, DNPTargetPatch = 1;

static NSString *DNPSysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0 || size > 256) {
        return nil;
    }
    char buffer[257] = {0};
    if (sysctlbyname(name, buffer, &size, NULL, 0) != 0) {
        return nil;
    }
    return [NSString stringWithUTF8String:buffer];
}

BOOL DNPIsExactTarget(NSString **reason) {
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (![bundleID isEqualToString:@"com.apple.springboard"]) {
        if (reason) *reason = [NSString stringWithFormat:@"process is %@, not SpringBoard", bundleID];
        return NO;
    }
    NSString *machine = DNPSysctlString("hw.machine");
    if (![machine isEqualToString:DNPTargetProductType]) {
        if (reason) *reason = [NSString stringWithFormat:@"device is %@, not %@", machine, DNPTargetProductType];
        return NO;
    }
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    if (v.majorVersion != DNPTargetMajor || v.minorVersion != DNPTargetMinor ||
        v.patchVersion != DNPTargetPatch) {
        if (reason) {
            *reason = [NSString stringWithFormat:@"iOS %ld.%ld.%ld is not %ld.%ld.%ld",
                       (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion,
                       (long)DNPTargetMajor, (long)DNPTargetMinor, (long)DNPTargetPatch];
        }
        return NO;
    }
    NSString *build = DNPSysctlString("kern.osversion");
    if (![build isEqualToString:DNPTargetBuild]) {
        if (reason) *reason = [NSString stringWithFormat:@"build %@ is not %@", build, DNPTargetBuild];
        return NO;
    }
    if (access("/var/jb", F_OK) != 0) {
        if (reason) *reason = @"/var/jb missing (not a rootless jailbreak)";
        return NO;
    }
    return YES;
}

BOOL DNPIsAppleImage(const char *path, const struct mach_header *header) {
    if (!path) return NO;
    if (strncmp(path, "/System/", 8) == 0) return YES;  // sealed system volume
    return strncmp(path, "/usr/lib/", 9) == 0 && header && (header->flags & MH_DYLIB_IN_CACHE);
}

static NSString *DNPDescribe(CFTypeRef value) {
    if (!value) {
        return @"(null)";
    }
    NSString *description = [(__bridge id)value description];
    return [description stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
}

// On Dopamine, /var/jb is a symlink into /private/preboot/<boot-manifest-hash>/<random>/procursus.
// That hash is device-specific and adds nothing to the analysis, so it is rewritten to /var/jb.
// Any other preboot path has its first two components masked.
static NSString *DNPRedactPath(NSString *path) {
    static NSString *jbRoot;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char resolved[PATH_MAX];
        if (realpath("/var/jb", resolved)) jbRoot = @(resolved);
    });
    if (jbRoot.length > 1 && ([path isEqualToString:jbRoot] || [path hasPrefix:[jbRoot stringByAppendingString:@"/"]])) {
        return [@"/var/jb" stringByAppendingString:[path substringFromIndex:jbRoot.length]];
    }
    for (NSString *prefix in @[ @"/private/preboot/", @"/preboot/" ]) {
        if (![path hasPrefix:prefix]) continue;
        NSArray<NSString *> *parts = [[path substringFromIndex:prefix.length] pathComponents];
        if (parts.count <= 2) return [prefix stringByAppendingString:@"<redacted>"];
        NSArray<NSString *> *rest = [parts subarrayWithRange:NSMakeRange(2, parts.count - 2)];
        return [[prefix stringByAppendingString:@"<redacted>/"] stringByAppendingString:[NSString pathWithComponents:rest]];
    }
    return path;
}

static void DNPLogGestalt(void) {
    DNPLogSection(@"MobileGestalt (read-only, as seen by SpringBoard)");
    // ArtworkDeviceSubType is the key DynamicCowTS-style tools rewrite (2556 = 14 Pro).
    // The stock value for iPhone14,7 is expected to be 2532 (native height). A different value
    // here means another tweak (e.g. DynamicPeninsula) is spoofing it inside SpringBoard.
    NSArray<NSString *> *keys = @[
        @"ProductType", @"ProductVersion", @"BuildVersion",
        @"ArtworkDeviceSubType", @"ArtworkTraits", @"HWModelStr",
    ];
    for (NSString *key in keys) {
        CFTypeRef value = MGCopyAnswer((__bridge CFStringRef)key, NULL);
        DNPLog(@"MG %@ = %@", key, DNPDescribe(value));
        if (value) CFRelease(value);
    }
}

static void DNPLogLoadedImages(void) {
    DNPLogSection(@"Non-system images loaded in SpringBoard");
    NSArray<NSString *> *interesting = @[ @"peninsula", @"island", @"notch", @"aperture", @"gestalt", @"jindo", @"dynamicpen" ];
    uint32_t count = _dyld_image_count();
    NSUInteger nonSystem = 0;
    for (uint32_t i = 0; i < count; i++) {
        const char *cName = _dyld_get_image_name(i);
        if (!cName || DNPIsAppleImage(cName, _dyld_get_image_header(i))) continue;
        NSString *name = @(cName);
        if (!name) continue;  // non-UTF-8 path
        nonSystem++;
        name = DNPRedactPath(name);
        NSString *lower = name.lowercaseString;
        BOOL flagged = NO;
        for (NSString *needle in interesting) {
            if ([lower.lastPathComponent containsString:needle]) {
                flagged = YES;
                break;
            }
        }
        DNPLogDetail(@"%@ %@", flagged ? @"[RELEVANT]" : @"[image]   ", name);
    }
    DNPLog(@"%u images total, %lu not Apple (outside /System and the shared cache)", count, (unsigned long)nonSystem);
}

void DNPLogEnvironment(void) {
    DNPLogSection(@"Environment");
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    DNPLog(@"hw.machine=%@ hw.model=%@ kern.osversion=%@ iOS=%ld.%ld.%ld",
           DNPSysctlString("hw.machine"), DNPSysctlString("hw.model"),
           DNPSysctlString("kern.osversion"), (long)v.majorVersion, (long)v.minorVersion,
           (long)v.patchVersion);
    NSString *jbRoot = [[NSFileManager defaultManager] destinationOfSymbolicLinkAtPath:@"/var/jb" error:nil];
    // Only the last component of the symlink target is logged (e.g. "procursus"); the rest is the
    // device-specific preboot prefix.
    DNPLog(@"pid=%d uid=%d /var/jb -> %@", getpid(), getuid(),
           jbRoot ? [@"<preboot>/.../" stringByAppendingString:jbRoot.lastPathComponent] : @"(not a symlink)");
    DNPLogGestalt();
    DNPLogLoadedImages();
}

#pragma mark - Feature flag files

static const unsigned long long kDNPMaxFlagFileBytes = 1024 * 1024;
static const NSUInteger kDNPMaxFlagDirEntries = 64;
static const NSUInteger kDNPMaxFlagValueChars = 300;

static BOOL DNPIsApertureFlagKey(NSString *key) {
    NSString *lower = key.lowercaseString;
    return [lower containsString:@"jindo"] || [lower containsString:@"aperture"] || [lower containsString:@"island"];
}

// Reads one feature-flag plist (size-checked first) and logs its Jindo/aperture keys. Read-only;
// errors are logged and never fatal.
static void DNPLogFlagFile(NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    NSDictionary *attributes = [fm attributesOfItemAtPath:path error:&error];
    if (!attributes) {
        DNPLog(@"[flags] %@: unreadable (%@ %ld)", path, error.domain, (long)error.code);
        return;
    }
    if (![attributes.fileType isEqualToString:NSFileTypeRegular] || attributes.fileSize > kDNPMaxFlagFileBytes) {
        DNPLog(@"[flags] %@: skipped (type %@, %llu bytes)", path, attributes.fileType, attributes.fileSize);
        return;
    }
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                                 format:NULL error:&error] : nil;
    if (![plist isKindOfClass:NSDictionary.class]) {
        DNPLog(@"[flags] %@: not a dictionary plist (%@ %ld)", path, error.domain, (long)error.code);
        return;
    }
    NSDictionary *dict = plist;
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (id key in dict) {
        if ([key isKindOfClass:NSString.class] && DNPIsApertureFlagKey(key)) [keys addObject:key];
    }
    NSUInteger matched = keys.count;
    for (NSString *key in [keys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *value = [[dict[key] description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        if (value.length > kDNPMaxFlagValueChars) {
            value = [[value substringToIndex:kDNPMaxFlagValueChars] stringByAppendingString:@"...(truncated)"];
        }
        DNPLog(@"[flags] %@: %@ = %@", path.lastPathComponent, key, value);
    }
    DNPLog(@"[flags] %@: %lu keys, %lu Jindo/aperture/island keys", path, (unsigned long)dict.count,
           (unsigned long)matched);
}

void DNPLogFeatureFlagFiles(void) {
    DNPLogSection(@"Feature flag files (read-only)");
    if (DNPBudgetPast(DNPOptionalStopMs)) {
        DNPLog(@"[flags] skipped: time budget (%.0f ms elapsed)", DNPBudgetElapsedMs());
        return;
    }
    DNPLogFlagFile(@"/System/Library/FeatureFlags/Domain/SpringBoard.plist");
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in @[ @"/var/preferences/FeatureFlags", @"/var/preferences/FeatureFlags/Domain" ]) {
        NSError *error = nil;
        NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dir error:&error];
        if (!entries) {
            DNPLog(@"[flags] %@: not listed (%@ %ld)", dir, error.domain, (long)error.code);
            continue;
        }
        entries = [entries sortedArrayUsingSelector:@selector(compare:)];
        DNPLog(@"[flags] %@: %lu entries", dir, (unsigned long)entries.count);
        NSUInteger shown = 0;
        for (NSString *entry in entries) {
            if (shown++ >= kDNPMaxFlagDirEntries) {
                DNPLog(@"[flags] %@: listing truncated at %lu entries", dir, (unsigned long)kDNPMaxFlagDirEntries);
                break;
            }
            DNPLogDetail(@"[flags]    %@", entry);
            if ([entry.lowercaseString containsString:@"springboard"]) {
                if (DNPBudgetPast(DNPOptionalStopMs)) {
                    DNPLog(@"[flags] stopped: time budget (%.0f ms elapsed); remaining files not read",
                           DNPBudgetElapsedMs());
                    return;
                }
                DNPLogFlagFile([dir stringByAppendingPathComponent:entry]);
            }
        }
    }
}
