#import "DNPEnvironment.h"
#import "DNPLog.h"
#import <mach-o/dyld.h>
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

static NSString *DNPDescribe(CFTypeRef value) {
    if (!value) {
        return @"(null)";
    }
    NSString *description = [(__bridge id)value description];
    return [description stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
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
    NSArray<NSString *> *interesting = @[ @"peninsula", @"island", @"notch", @"aperture", @"gestalt", @"jindo" ];
    uint32_t count = _dyld_image_count();
    NSUInteger nonSystem = 0;
    for (uint32_t i = 0; i < count; i++) {
        const char *cName = _dyld_get_image_name(i);
        if (!cName) continue;
        NSString *name = @(cName);
        if (!name) continue;  // non-UTF-8 path
        if ([name hasPrefix:@"/System/"] || [name hasPrefix:@"/usr/lib/"]) continue;
        nonSystem++;
        NSString *lower = name.lowercaseString;
        BOOL flagged = NO;
        for (NSString *needle in interesting) {
            if ([lower.lastPathComponent containsString:needle]) {
                flagged = YES;
                break;
            }
        }
        DNPLog(@"%@ %@", flagged ? @"[RELEVANT]" : @"[image]   ", name);
    }
    DNPLog(@"%u images total, %lu outside /System and /usr/lib", count, (unsigned long)nonSystem);
}

void DNPLogEnvironment(void) {
    DNPLogSection(@"Environment");
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    DNPLog(@"hw.machine=%@ hw.model=%@ kern.osversion=%@ iOS=%ld.%ld.%ld",
           DNPSysctlString("hw.machine"), DNPSysctlString("hw.model"),
           DNPSysctlString("kern.osversion"), (long)v.majorVersion, (long)v.minorVersion,
           (long)v.patchVersion);
    NSString *jbRoot = [[NSFileManager defaultManager] destinationOfSymbolicLinkAtPath:@"/var/jb" error:nil];
    DNPLog(@"pid=%d uid=%d /var/jb -> %@", getpid(), getuid(), jbRoot ?: @"(not a symlink)");
    DNPLogGestalt();
    DNPLogLoadedImages();
}
