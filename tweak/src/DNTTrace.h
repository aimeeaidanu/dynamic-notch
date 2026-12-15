// DNTTrace: diagnostic caller trace for supervised tests (RESEARCH.md
// §8.11). Read-only: it changes no answer, installs no hook and calls no setter. Each line is logged
// once; offsets are image-relative, and images outside Apple's are not named (DNTLog.h).
#pragma once

#import "DNTResolve.h"

/// Step 9, before `ready`: image bases for log offsets and the SBUIIsSystemApertureEnabled check.
void DNTTraceConfigure(const DNTTargets *_Nonnull targets);

/// YES if SBUIIsSystemApertureEnabled matched kDNTEnabledWords, so that at site 6f18c the return
/// address one frame up is its caller's.
BOOL DNTTraceEnabledFrameVerified(void);

/// An S call from outside the allowlist (it got the native answer), first time per call address.
void DNTTraceUnlistedCall(uintptr_t returnAddress, const char *_Nonnull latch, int mainThread);

/// A call to SBUIIsSystemApertureEnabled, seen at its S call (6f18c): first time per caller and answer.
void DNTTraceEnabledCall(uintptr_t callerReturnAddress, int island, const char *_Nonnull latch, int mainThread);
