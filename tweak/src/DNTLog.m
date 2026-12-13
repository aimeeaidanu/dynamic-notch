#import "DNTLog.h"
#import <dispatch/dispatch.h>

os_log_t DNTLogHandle(void) {
    static os_log_t handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // One subsystem for both dylibs; the category says which one logged (DNT_CLOCKANGEL: Makefile).
#if DNT_CLOCKANGEL
        handle = os_log_create("com.aimeeaidanu.dynamicnotch", "clockangel");
#else
        handle = os_log_create("com.aimeeaidanu.dynamicnotch", "tweak");
#endif
    });
    return handle;
}
