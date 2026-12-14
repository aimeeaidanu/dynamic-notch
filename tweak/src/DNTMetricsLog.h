// DNTMetricsLog: one-time log of SBUISystemApertureLayoutMetrics values in this process (M2 tuning
// data). Read-only: calls only the metrics getters listed in DNTMetricsLog.m.
#pragma once

/// Logs every listed getter of +[SBUISystemApertureLayoutMetrics sharedInstanceForEmbeddedDisplay]
/// once per process. Main thread. Skips a getter whose type encoding differs.
void DNTLogLayoutMetricsOnce(void);
