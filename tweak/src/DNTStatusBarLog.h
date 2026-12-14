// DNTStatusBarLog: read-only runtime description of the status-bar classes in SpringBoard (0.2.4, the first
// step of status-bar option B, RESEARCH.md §8.25). Introspection only: it sends no messages to any
// status-bar object and changes nothing.
#pragma once

/// Logs, once and 20 s after the call, the status-bar class names in SpringBoard's main image, UIKitCore
/// and the StatusKit/SpringBoard frameworks, then the ivars and methods of the aggregator, publisher and
/// split-layout classes among them.
void DNTScheduleStatusBarLog(void);
