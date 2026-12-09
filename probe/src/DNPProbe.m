// DynamicNotchProbe — read-only System Aperture diagnostic for SpringBoard.
//
// No hooks, no swizzling, no setters, no MobileGestalt writes. The probe:
//   1. does nothing unless running in SpringBoard on iPhone14,7 / iOS 16.4.1 / rootless;
//   2. waits until SpringBoard finished launching (+5 s) and runs once on the main thread;
//   3. guards against crash loops with a sentinel file (probe.inprogress). It is created before the
//      run and removed only after a fully successful run: every section completed, no exception,
//      report written, probe.done created. After a crash, a caught exception or a failed report
//      write it stays behind, and every later launch skips the probe until it is deleted by hand;
//   4. is one-shot: after a successful run it writes probe.done and stays inert on later launches
//      until that marker is deleted;
//   5. writes ~/Library/Logs/DynamicNotch/probe-report.txt. Only status lines are public in os_log
//      (see DNPLog.h).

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

// Runs one section and records its wall time, so main-thread cost is visible in the report.
static void DNPTimed(NSString *name, void (^section)(void)) {
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    section();
    DNPLogDetail(@"[time] %@: %.0f ms", name, (CFAbsoluteTimeGetCurrent() - start) * 1000.0);
}

static void DNPRunProbeOnce(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = DNPLogDirectory();
    NSString *sentinel = [dir stringByAppendingPathComponent:kDNPSentinelName];
    NSString *disabled = [dir stringByAppendingPathComponent:kDNPDisableName];
    NSString *done = [dir stringByAppendingPathComponent:kDNPDoneName];

    // Skip paths log to os_log only. DNPLogWriteReport is not called, so a previous report is
    // never overwritten by a skip. The marker file names are fixed, so they are safe in public logs.
    DNPLogReset();
    if ([fm fileExistsAtPath:disabled]) {
        DNPLogStatus(@"DynamicNotchProbe disabled (%@ present)", kDNPDisableName);
        return;
    }
    if ([fm fileExistsAtPath:done]) {
        DNPLogStatus(@"DynamicNotchProbe already ran (%@ present). Delete it to run again.", kDNPDoneName);
        return;
    }
    if ([fm fileExistsAtPath:sentinel]) {
        DNPLogStatus(@"DynamicNotchProbe skipped: previous run did not finish successfully (%@ present). "
                     @"After a crash any probe-report.txt predates it. After a logged 'unsuccessful' run it is "
                     @"from that run only if reportWritten=1 (then check completed= and [EXCEPTION]); after "
                     @"'cannot create probe.done' it is from that run. Compare its 'run at' line with the "
                     @"sentinel's date, inspect, then delete it to re-arm.", kDNPSentinelName);
        return;
    }
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil] ||
        ![fm createFileAtPath:sentinel contents:nil attributes:nil]) {
        DNPLogStatus(@"DynamicNotchProbe skipped: cannot create %@", kDNPSentinelName);
        return;
    }

    __block BOOL apertureWindow = NO;
    BOOL completed = NO;
    DNPLogStatus(@"DynamicNotchProbe 0.0.2 read-only run at %@", NSDate.date);
    CFAbsoluteTime runStart = CFAbsoluteTimeGetCurrent();
    @try {
        DNPTimed(@"environment", ^{ DNPLogEnvironment(); });
        DNPTimed(@"gate symbols", ^{ DNPLogGateSymbols(); });
        DNPTimed(@"runtime manifest", ^{ DNPLogRuntimeManifest(); });
        DNPTimed(@"focus class dumps", ^{ DNPLogFocusClassDumps(); });
        DNPTimed(@"aperture class names", ^{ DNPLogApertureClassNames(); });
        DNPTimed(@"live state", ^{ apertureWindow = DNPLogLiveState(); });
        completed = YES;
    } @catch (NSException *exception) {
        // Remaining sections are skipped. The sentinel stays, so the probe will not run again.
        DNPLogStatus(@"[EXCEPTION] %@", exception.name);
        DNPLog(@"[EXCEPTION] reason: %@", exception.reason);
    }

    DNPLogSection(@"Summary");
    // Total main-thread time of all sections (excluding the report write that follows).
    DNPLogStatus(@"completed=%d systemApertureWindowPresent=%d sectionsMs=%.0f", completed, apertureWindow,
                 (CFAbsoluteTimeGetCurrent() - runStart) * 1000.0);
    DNPLog(@"No state was modified. Collect %@/probe-report.txt for analysis.", dir);
    BOOL written = DNPLogWriteReport();

    // Clear the sentinel only after a fully successful run with probe.done in place. Every other
    // outcome keeps it, so an unsuccessful run is never repeated automatically.
    if (!completed || !written) {
        DNPLogStatus(@"DynamicNotchProbe unsuccessful (completed=%d reportWritten=%d); %@ kept",
                     completed, written, kDNPSentinelName);
        return;
    }
    if (![fm createFileAtPath:done contents:nil attributes:nil]) {
        DNPLogStatus(@"DynamicNotchProbe: cannot create %@; %@ kept", kDNPDoneName, kDNPSentinelName);
        return;
    }
    [fm removeItemAtPath:sentinel error:nil];
    DNPLogStatus(@"DynamicNotchProbe finished");
}

static void DNPRunProbe(void) {
    DNPRunProbeOnce();
    DNPLogDiscard();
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
