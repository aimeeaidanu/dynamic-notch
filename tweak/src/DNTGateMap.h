// DNTGateMap: M3 diagnostics (RESEARCH.md §8.35). Names the Objective-C code behind each island check
// the stage-1 allowlist leaves native, so a feature (charging, ringer, Face ID, AirPods, …) can be
// mapped to the gate that keeps it off. Read-only: it reads SpringBoard's code and the Objective-C
// runtime's class lists on a background queue, 35 s after launch, and never changes an answer.
#pragma once

#import <Foundation/Foundation.h>

/// Starts the map 35 s after launch. springBoardBase / uiServicesBase: the loaded image headers.
void DNTGateMapStart(uintptr_t springBoardBase, uintptr_t uiServicesBase);

/// A traced call (the call instruction's address) that got a native answer: attributed with the map.
/// Any thread; lock-free until the map has started.
void DNTGateMapNoteSite(uintptr_t callAddress);
