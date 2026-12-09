// DNPBudget: monotonic run clock for the probe's cooperative time budget.
//
// The budget is cooperative, not a hard cap: optional work checks the clock between bounded units
// (scan chunks of at most 4096 instructions, one class, one flag file, one printed call site) and
// stops at the next check after a threshold. A single unit can still overrun it slightly. Mandatory
// sections are never cut off.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Optional scanning (the SpringBoard and SpringBoardUIServices call-site scans) stops at the first
/// check past this many ms after run start.
extern const double DNPScanStopMs;
/// Every other optional step (IMP table, call-site attribution, feature-flag files) stops at the
/// first check past this many ms.
extern const double DNPOptionalStopMs;

/// Monotonic nanoseconds (CLOCK_UPTIME_RAW; does not jump with wall-clock changes).
uint64_t DNPNowNs(void);
/// Marks the start of the run. Elapsed times below are measured from here.
void DNPBudgetStart(void);
double DNPBudgetElapsedMs(void);
/// YES once more than `ms` have elapsed since DNPBudgetStart.
BOOL DNPBudgetPast(double ms);

NS_ASSUME_NONNULL_END
