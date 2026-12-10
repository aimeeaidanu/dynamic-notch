// DNTEnvironment: exact-target check (RESEARCH.md §8.2 step 1) and the arming files (step 2).
#pragma once

#import <Foundation/Foundation.h>
#import "DNTRules.h"

/// SpringBoard on iPhone14,7, iOS 16.4.1 build 20E252, with /var/jb. Same rules as the probe's
/// DNPIsExactTarget. On NO, *reason is a static description.
BOOL DNTIsExactTarget(const char *_Nonnull *_Nonnull reason);

/// Reads the kill switch and the arm file (lstat only, nothing is opened or written).
DNTArming DNTReadArming(void);

/// Short description for logs.
const char *_Nonnull DNTArmingName(DNTArming arming);
