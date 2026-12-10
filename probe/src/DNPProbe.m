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
//      (see DNPLog.h);
//   6. keeps optional work inside a cooperative time budget (DNPBudget.h): the feature-flag files and
//      the call-site scan run last and stop at the first clock check past their threshold, saying so.
//
// The constructor and the launch observer also record dyld image counts and the connected-scene
// count (DNPLoadOrder.h), as evidence for the DynamicPeninsula guard design, but only while none of
// probe.disabled, probe.done and probe.inprogress exists. Nothing else runs there.

#import "DNPBudget.h"
#import "DNPCode.h"
#import "DNPEnvironment.h"
#import "DNPLiveState.h"
#import "DNPLoadOrder.h"
#import "DNPLog.h"
#import "DNPRuntime.h"
#import "DNPScan.h"
#import "DNPSymbols.h"
#import <UIKit/UIKit.h>
#import <sys/stat.h>

static NSString *const kDNPSentinelName = @"probe.inprogress";
static NSString *const kDNPDisableName = @"probe.disabled";
static NSString *const kDNPDoneName = @"probe.done";
static const int64_t kDNPDelaySeconds = 5;

static id sLaunchObserver;

// YES if probe.disabled, probe.done or probe.inprogress exists. The constructor and launch-time
// recording run only when this is NO, so the kill switch, the one-shot marker and the crash sentinel
// also cover them (stat only; nothing is created).
static BOOL DNPAnyMarkerPresent(void) {
    NSString *dir = DNPLogDirectory();
    for (NSString *name in @[ kDNPDisableName, kDNPDoneName, kDNPSentinelName ]) {
        struct stat st;
        const char *path = [dir stringByAppendingPathComponent:name].fileSystemRepresentation;
        if (!path || stat(path, &st) == 0) return YES;  // an unrepresentable path counts as present
    }
    return NO;
}

// Runs one section and records its monotonic duration, so main-thread cost is visible in the report.
static void DNPTimed(NSString *name, void (^section)(void)) {
    uint64_t start = DNPNowNs();
    section();
    DNPLogDetail(@"[time] %@: %.1f ms (at %.0f ms)", name, (double)(DNPNowNs() - start) / 1e6, DNPBudgetElapsedMs());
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

    __block BOOL apertureWindow = NO, scanComplete = NO;
    __block unsigned truncatedDumps = 0, sitesDropped = 0;
    BOOL completed = NO;
    DNPLogStatus(@"DynamicNotchProbe 0.0.3 read-only run at %@", NSDate.date);
    DNPBudgetStart();
    @try {
        DNPTimed(@"environment", ^{ DNPLogEnvironment(); });
        DNPTimed(@"gate symbols", ^{ truncatedDumps = DNPLogGateSymbols(); });
        DNPTimed(@"runtime manifest", ^{ DNPLogRuntimeManifest(); });
        DNPTimed(@"focus class dumps", ^{ DNPLogFocusClassDumps(); });
        DNPTimed(@"aperture class names", ^{ DNPLogApertureClassNames(); });
        DNPTimed(@"live state", ^{ apertureWindow = DNPLogLiveState(); });
        DNPTimed(@"load order", ^{ DNPLogLoadOrder(); });
        DNPTimed(@"feature flag files", ^{ DNPLogFeatureFlagFiles(); });
        DNPTimed(@"call-site scan", ^{ scanComplete = DNPLogCallSiteScan(&sitesDropped); });
        completed = YES;
    } @catch (NSException *exception) {
        // Remaining sections are skipped. The sentinel stays, so the probe will not run again.
        DNPLogStatus(@"[EXCEPTION] %@", exception.name);
        DNPLog(@"[EXCEPTION] reason: %@", exception.reason);
    }

    DNPLogSection(@"Summary");
    // Total main-thread time of all sections (monotonic; excluding the report write that follows).
    // scanComplete=0, sitesDropped>0 or truncatedDumps>0 mean incomplete evidence, not a failed run.
    DNPLogStatus(@"completed=%d systemApertureWindowPresent=%d sectionsMs=%.0f scanComplete=%d sitesDropped=%u "
                 @"truncatedDumps=%u reportTruncated=%d",
                 completed, apertureWindow, DNPBudgetElapsedMs(), scanComplete, sitesDropped, truncatedDumps,
                 DNPLogWasTruncated());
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
    DNPDladdrCacheFree();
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
        // Load-order evidence is recorded only on a launch where the probe would run.
        BOOL record = !DNPAnyMarkerPresent();
        if (record) DNPRecordConstructorState();
        sLaunchObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification *note) {
                        [NSNotificationCenter.defaultCenter removeObserver:sLaunchObserver];
                        sLaunchObserver = nil;
                        if (record && !DNPAnyMarkerPresent()) DNPRecordLaunchState();
                        DNPScheduleProbe();
                    }];
    }
}
