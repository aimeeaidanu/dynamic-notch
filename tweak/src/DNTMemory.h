// DNTMemory: fault-free code reads and stub resolution, shared by the SpringBoard and ClockAngel
// dylibs. Read-only: memory is read with vm_read_overwrite, nothing is called or written.
#pragma once

#import <Foundation/Foundation.h>

/// vm_read_overwrite; NO instead of a fault.
BOOL DNTRead(uintptr_t address, void *_Nonnull buffer, size_t length);

/// ptrauth_strip(pointer, ptrauth_key_asia).
uintptr_t DNTStrip(const void *_Nullable pointer);

/// YES if the `count` (at most 64) words at `address` equal `expected`.
BOOL DNTCodeMatches(uintptr_t address, const uint32_t *_Nonnull expected, size_t count);

/// Where a stub branches: direct, through a pointer slot (stripped), or one B hop to either. 0 if
/// `stubAddress` is not a stub.
uintptr_t DNTResolveStub(uintptr_t stubAddress);
