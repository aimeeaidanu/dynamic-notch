#import "DNPBudget.h"
#import <time.h>

const double DNPScanStopMs = 160.0;
const double DNPOptionalStopMs = 180.0;

static uint64_t sRunStartNs;

uint64_t DNPNowNs(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void DNPBudgetStart(void) {
    sRunStartNs = DNPNowNs();
}

double DNPBudgetElapsedMs(void) {
    if (!sRunStartNs) return 0;
    return (double)(DNPNowNs() - sRunStartNs) / 1e6;
}

BOOL DNPBudgetPast(double ms) {
    return DNPBudgetElapsedMs() > ms;
}
