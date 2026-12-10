// DNPLog: report buffer for the read-only diagnostic probe.
//
// The report is the primary output. It is written once, at the end of a run, to
// ~/Library/Logs/DynamicNotch/probe-report.txt (SpringBoard runs as mobile).
//
// os_log privacy:
//   - DNPLogStatus lines are public. They hold run status, skip reasons and the summary only:
//     no addresses, image paths or tweak names.
//   - DNPLog lines are mirrored to os_log as %{private}, so Console/sysdiagnose redact them
//     unless private logging has been explicitly enabled on the device.
//   - DNPLogDetail lines go to the report only.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const DNPLogSubsystem;

/// Size cap of the report in UTF-8 bytes. Lines past the cap are dropped and a marker is appended.
extern const NSUInteger DNPMaxReportBytes;

/// Directory used for the report and the marker files.
NSString *DNPLogDirectory(void);

void DNPLogReset(void);
void DNPLogSection(NSString *title);
/// Public status line: public os_log + report.
void DNPLogStatus(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Summary line: private os_log + report.
void DNPLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Detail line: report only.
void DNPLogDetail(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// YES once a line was dropped at the size cap.
BOOL DNPLogWasTruncated(void);
/// Writes the report atomically. Returns NO on failure (failure is also logged to os_log).
BOOL DNPLogWriteReport(void);
/// Releases the report buffer so it does not stay in SpringBoard's heap after the run.
void DNPLogDiscard(void);

NS_ASSUME_NONNULL_END
