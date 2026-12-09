#import "DNPLog.h"
#import <os/log.h>

NSString *const DNPLogSubsystem = @"com.aimeeaidanu.dynamicnotch.probe";

// Hard cap so a runaway enumeration can never fill the disk.
static const NSUInteger kDNPMaxReportLength = 4 * 1024 * 1024;

static NSMutableString *sReport;
static BOOL sTruncated;

static os_log_t DNPOSLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(DNPLogSubsystem.UTF8String, "probe");
    });
    return log;
}

NSString *DNPLogDirectory(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/DynamicNotch"];
}

void DNPLogReset(void) {
    sReport = [NSMutableString stringWithCapacity:256 * 1024];
    sTruncated = NO;
}

static void DNPAppend(NSString *line) {
    if (!sReport) {
        DNPLogReset();
    }
    if (sTruncated) {
        return;
    }
    if (sReport.length + line.length + 1 > kDNPMaxReportLength) {
        sTruncated = YES;
        [sReport appendString:@"[DNP] report truncated at size cap\n"];
        return;
    }
    [sReport appendString:line];
    [sReport appendString:@"\n"];
}

void DNPLogSection(NSString *title) {
    NSString *line = [NSString stringWithFormat:@"\n==== %@ ====", title];
    os_log(DNPOSLog(), "%{public}@", title);
    DNPAppend(line);
}

void DNPLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    os_log(DNPOSLog(), "%{public}@", line);
    DNPAppend(line);
}

void DNPLogDetail(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    DNPAppend(line);
}

BOOL DNPLogWriteReport(void) {
    NSString *dir = DNPLogDirectory();
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:&error]) {
        os_log_error(DNPOSLog(), "cannot create %{public}@: %{public}@", dir, error);
        return NO;
    }
    NSString *path = [dir stringByAppendingPathComponent:@"probe-report.txt"];
    if (![sReport ?: @"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        os_log_error(DNPOSLog(), "cannot write %{public}@: %{public}@", path, error);
        return NO;
    }
    os_log(DNPOSLog(), "report written to %{public}@ (%lu bytes)", path,
           (unsigned long)sReport.length);
    return YES;
}
