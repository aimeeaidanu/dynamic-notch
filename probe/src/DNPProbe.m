// DynamicNotchProbe — read-only System Aperture diagnostic for SpringBoard.
//
// No hooks, no swizzling, no setters, no MobileGestalt writes. The probe:
//   1. does nothing unless running in SpringBoard on iPhone14,7 / iOS 16.4.1 / rootless;
//   2. waits until SpringBoard finished launching (+5 s) and runs once on the main thread;
//   3. guards against crash loops with a sentinel file: if a previous run never completed, it
//      skips itself until the sentinel is deleted by hand;
//   4. is one-shot: after a completed run it writes probe.done and stays inert on later launches
//      until that marker is deleted;
//   5. writes ~/Library/Logs/DynamicNotch/probe-report.txt and mirrors summaries to os_log.

#import "DNPEnvironment.h"
#import "DNPLiveState.h"
#import "DNPLog.h"
#import "DNPRuntime.h"
#import "DNPSymbols.h"
#import <UIKit/UIKit.h>

static NSString *const kDNPSentinelName = @"probe.inprogress";
static NSString *const kDNPDisableName = @"probe.disabled";
static NSString *const kDNPDoneName = @"probe.done";
static const int64_t kDNPDelaySeconds = 5;

static id sLaunchObserver;

static void DNPRunProbe(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = DNPLogDirectory();
    NSString *sentinel = [dir stringByAppendingPathComponent:kDNPSentinelName];
    NSString *disabled = [dir stringByAppendingPathComponent:kDNPDisableName];
    NSString *done = [dir stringByAppendingPathComponent:kDNPDoneName];

    // Status lines here go to os_log only: DNPLogWriteReport is not called, so a previous report
    // is never overwritten by a skip.
    DNPLogReset();
    if ([fm fileExistsAtPath:disabled]) {
        DNPLog(@"DynamicNotchProbe disabled by %@", disabled);
        return;
    }
    if ([fm fileExistsAtPath:done]) {
        DNPLog(@"DynamicNotchProbe already ran (%@). Delete it to run again.", done);
        return;
    }
    if ([fm fileExistsAtPath:sentinel]) {
        DNPLog(@"DynamicNotchProbe skipped: previous run did not finish (%@). "
               @"Inspect crash logs, then delete the sentinel to re-arm.", sentinel);
        return;
    }
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil] ||
        ![fm createFileAtPath:sentinel contents:nil attributes:nil]) {
        DNPLog(@"DynamicNotchProbe skipped: cannot create sentinel in %@", dir);
        return;
    }

    BOOL apertureWindow = NO;
    BOOL completed = NO;
    DNPLog(@"DynamicNotchProbe 0.0.1 read-only run at %@", NSDate.date);
    @try {
        DNPLogEnvironment();
        DNPLogGateSymbols();
        DNPLogRuntimeManifest();
        DNPLogFocusClassDumps();
        DNPLogApertureClassNames();
        apertureWindow = DNPLogLiveState();
        completed = YES;
    } @catch (NSException *exception) {
        DNPLog(@"[EXCEPTION] %@: %@", exception.name, exception.reason);
    }

    DNPLogSection(@"Summary");
    DNPLog(@"completed=%d systemApertureWindowPresent=%d", completed, apertureWindow);
    DNPLog(@"No state was modified. Collect %@/probe-report.txt for analysis.", dir);
    DNPLogWriteReport();
    // Remove the sentinel only after everything (including the report write) returned normally.
    [fm removeItemAtPath:sentinel error:nil];
    if (completed) [fm createFileAtPath:done contents:nil attributes:nil];
}

static void DNPScheduleProbe(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kDNPDelaySeconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        DNPRunProbe();
    });
}

__attribute__((constructor)) static void DNPProbeInit(void) {
    @autoreleasepool {
        NSString *reason = nil;
        if (!DNPIsExactTarget(&reason)) {
            // Single line, then stay completely inert.
            NSLog(@"[DynamicNotchProbe] inactive: %@", reason);
            return;
        }
        sLaunchObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification *note) {
                        [NSNotificationCenter.defaultCenter removeObserver:sLaunchObserver];
                        sLaunchObserver = nil;
                        DNPScheduleProbe();
                    }];
    }
}
