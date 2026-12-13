#import "DNTMemory.h"
#import "DNTRules.h"
#import <mach/mach.h>
#import <ptrauth.h>

BOOL DNTRead(uintptr_t address, void *buffer, size_t length) {
    if (address == 0 || length == 0) return NO;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)address, length, (vm_address_t)buffer, &outSize);
    return kr == KERN_SUCCESS && outSize == length;
}

uintptr_t DNTStrip(const void *pointer) {
    return (uintptr_t)ptrauth_strip(pointer, ptrauth_key_asia);
}

BOOL DNTCodeMatches(uintptr_t address, const uint32_t *expected, size_t count) {
    uint32_t words[64];
    if (count > sizeof(words) / sizeof(words[0]) || !DNTRead(address, words, count * sizeof(uint32_t))) return NO;
    return DNTWordsEqual(words, expected, count);
}

static BOOL DNTDecodeAt(uintptr_t pc, DNTStub *stub) {
    uint32_t words[4];
    stub->kind = DNPStubNone;
    stub->value = 0;
    if (!DNTRead(pc, words, sizeof(words))) return NO;
    *stub = DNTDecodeStub(words, pc);
    return stub->kind != DNPStubNone;
}

uintptr_t DNTResolveStub(uintptr_t stubAddress) {
    DNTStub stub;
    if (!DNTDecodeAt(stubAddress, &stub)) return 0;
    if (stub.kind == DNPStubHop && !DNTDecodeAt(stub.value, &stub)) return 0;
    if (stub.kind == DNPStubDirect) return stub.value;
    if (stub.kind == DNPStubSlot) {
        uint64_t pointer = 0;
        if (!DNTRead(stub.value, &pointer, sizeof(pointer))) return 0;
        return DNTStrip((const void *)(uintptr_t)pointer);
    }
    return 0;  // a second hop is not followed
}
