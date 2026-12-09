// DNPLog — report buffer for the read-only diagnostic probe.
//
// Summary lines go to os_log (subsystem below, visible in Console.app over USB) and to the
// report buffer. Detail lines go only to the report buffer. The buffer is written once, at the
// end of a run, to ~/Library/Logs/DynamicNotch/probe-report.txt (SpringBoard runs as mobile).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const DNPLogSubsystem;

/// Directory used for the report and the crash-loop sentinel.
NSString *DNPLogDirectory(void);

void DNPLogReset(void);
void DNPLogSection(NSString *title);
/// Summary line: os_log + report.
void DNPLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Detail line: report only.
void DNPLogDetail(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Writes the report atomically. Returns NO on failure (failure is also logged to os_log).
BOOL DNPLogWriteReport(void);

NS_ASSUME_NONNULL_END
