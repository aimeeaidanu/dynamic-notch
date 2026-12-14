// DNTCrashGuard: the launch-rate guard (RESEARCH.md §8.2 steps 3 and 6). The rules are in DNTRules.h;
// this file only reads and writes the guard file it is given (and creates its directory, one level).
// SpringBoard only (0.1.6 removed the client guard): /var/mobile/Library/Logs/DynamicNotch/tweak.launches.
#pragma once

#import <Foundation/Foundation.h>
#import "DNTRules.h"

/// Step 3, read-only. YES with *history (none or 1–2 times) if the launch may continue; NO (logged)
/// if the file is tripped, malformed or unreadable. Writes nothing.
BOOL DNTCrashGuardCheck(const char *_Nonnull path, DNTGuardState *_Nonnull history);

/// Step 6: decide and persist before the first native call. YES once this attempt is recorded; NO
/// (logged) if the guard trips now or the record cannot be written. Either way the file is the only
/// thing written.
BOOL DNTCrashGuardRecordAttempt(const char *_Nonnull path, const DNTGuardState *_Nonnull history);

/// The same two steps with another window (a multiple of 60 s; logged in minutes). The functions
/// above use DNTGuardWindowSeconds (10 minutes); the host rule tests use other windows.
BOOL DNTCrashGuardCheckWithin(const char *_Nonnull path, int64_t windowSeconds, DNTGuardState *_Nonnull history);
BOOL DNTCrashGuardRecordAttemptWithin(const char *_Nonnull path, int64_t windowSeconds,
                                      const DNTGuardState *_Nonnull history);

/// Removes the launch record once SpringBoard has run DNTGuardStableSeconds, so deliberate resprings
/// never accumulate; only quick repeated failures trip the guard (RESEARCH.md §8.23). Logged either way.
void DNTCrashGuardConfirm(const char *_Nonnull path);

