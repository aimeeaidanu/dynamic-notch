#import "DNPLog.h"
#import <os/log.h>

NSString *const DNPLogSubsystem = @"com.aimeeaidanu.dynamicnotch.probe";

// Hard cap so a runaway enumeration can never fill the disk. Counted in encoded UTF-8 bytes,
// the unit the report is written in.
const NSUInteger DNPMaxReportBytes = 4 * 1024 * 1024;

static NSString *const kDNPTruncationMarker = @"[DNP] report truncated at size cap\n";

static NSMutableString *sReport;
static NSUInteger sReportBytes;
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
    sReport = [NSMutableString string];
    sReportBytes = 0;
    sTruncated = NO;
}

void DNPLogDiscard(void) {
    sReport = nil;
    sReportBytes = 0;
    sTruncated = NO;
}

static void DNPAppend(NSString *line) {
    if (!sReport) {
        DNPLogReset();
    }
    if (sTruncated) {
        return;
    }
    NSUInteger bytes = [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;  // + newline
    NSUInteger markerBytes = [kDNPTruncationMarker lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    // Reserve room for the marker so the written file never exceeds the cap.
    if (sReportBytes + bytes + markerBytes > DNPMaxReportBytes) {
        sTruncated = YES;
        [sReport appendString:kDNPTruncationMarker];
        sReportBytes += markerBytes;
        return;
    }
    [sReport appendString:line];
    [sReport appendString:@"\n"];
    sReportBytes += bytes;
}

static NSString *DNPFormat(NSString *format, va_list args) NS_FORMAT_FUNCTION(1, 0);
static NSString *DNPFormat(NSString *format, va_list args) {
    return [[NSString alloc] initWithFormat:format arguments:args];
}

void DNPLogSection(NSString *title) {
    os_log(DNPOSLog(), "%{public}@", title);  // section titles are fixed strings
    DNPAppend([NSString stringWithFormat:@"\n==== %@ ====", title]);
}

void DNPLogStatus(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = DNPFormat(format, args);
    va_end(args);
    os_log(DNPOSLog(), "%{public}@", line);
    DNPAppend(line);
}

void DNPLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = DNPFormat(format, args);
    va_end(args);
    os_log(DNPOSLog(), "%{private}@", line);
    DNPAppend(line);
}

void DNPLogDetail(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = DNPFormat(format, args);
    va_end(args);
    DNPAppend(line);
}

BOOL DNPLogWasTruncated(void) {
    return sTruncated;
}

BOOL DNPLogWriteReport(void) {
    NSString *dir = DNPLogDirectory();
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:&error]) {
        os_log_error(DNPOSLog(), "cannot create report directory: %{public}@", error.localizedDescription);
        return NO;
    }
    NSString *path = [dir stringByAppendingPathComponent:@"probe-report.txt"];
    if (![sReport ?: @"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        os_log_error(DNPOSLog(), "cannot write report: %{public}@", error.localizedDescription);
        return NO;
    }
    os_log(DNPOSLog(), "report written (%lu bytes)", (unsigned long)sReportBytes);
    return YES;
}
