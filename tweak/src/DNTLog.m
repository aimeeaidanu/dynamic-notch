#import "DNTLog.h"
#import <dispatch/dispatch.h>

os_log_t DNTLogHandle(void) {
    static os_log_t handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = os_log_create("com.aimeeaidanu.dynamicnotch", "tweak");
    });
    return handle;
}
