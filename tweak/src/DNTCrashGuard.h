// DNTCrashGuard: the launch-rate guard (RESEARCH.md §8.2 steps 3 and 6). The rules are in DNTRules.h;
// this file only reads and writes /var/mobile/Library/Logs/DynamicNotch/tweak.launches.
#pragma once

#import <Foundation/Foundation.h>
#import "DNTRules.h"

/// Step 3, read-only. YES with *history (none or 1–2 times) if the launch may continue; NO (logged)
/// if the file is tripped, malformed or unreadable. Writes nothing.
BOOL DNTCrashGuardCheck(DNTGuardState *_Nonnull history);

/// Step 6: decide and persist before the first native call. YES once this attempt is recorded; NO
/// (logged) if the guard trips now or the record cannot be written. Either way the file is the only
/// thing written.
BOOL DNTCrashGuardRecordAttempt(const DNTGuardState *_Nonnull history);
