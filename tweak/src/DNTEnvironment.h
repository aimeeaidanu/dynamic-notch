// DNTEnvironment: exact-target check (RESEARCH.md §8.2 step 1) and the arming files (step 2).
#pragma once

#import <Foundation/Foundation.h>
#import "DNTRules.h"

/// SpringBoard on iPhone14,7, iOS 16.4.1 build 20E252, with /var/jb. Same rules as the probe's
/// DNPIsExactTarget. On NO, *reason is a static description.
BOOL DNTIsExactTarget(const char *_Nonnull *_Nonnull reason);

/// The device, firmware and jailbreak part of DNTIsExactTarget, without the process check: the
/// ClockAngel dylib checks its own process identity first (DNCIdentity).
BOOL DNTIsExactDevice(const char *_Nonnull *_Nonnull reason);

/// Reads the kill switch and the arm file (lstat only, nothing is opened or written).
DNTArming DNTReadArming(void);

/// The same, also returning each lstat's errno (0 on success: legacy kill switch, kill switch, arm
/// file), so a sandboxed process can log why a file counts as "kill switch" or "not armed".
DNTArming DNTReadArmingErrors(int *_Nonnull legacyKillErrno, int *_Nonnull killErrno, int *_Nonnull armErrno);

/// Short description for logs.
const char *_Nonnull DNTArmingName(DNTArming arming);
