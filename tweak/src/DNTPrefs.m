#import "DNTPrefs.h"
#import "DNTLog.h"
#import <errno.h>
#import <notify.h>
#import <stdatomic.h>

static atomic_uint sPrefs = DNTPrefDefaults;
static atomic_bool sReadErrorLogged;

void DNTPrefsLoad(void) {
    @autoreleasepool {
        unsigned bits = DNTPrefDefaults;
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:@kDNTPrefsPath options:0 error:&error];
        if (!data) {
            NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
            long code = [underlying.domain isEqualToString:NSPOSIXErrorDomain] ? (long)underlying.code : 0;
            if (code != ENOENT && !atomic_exchange(&sReadErrorLogged, true)) {
                DNTLogError("prefs: file not readable (errno %{public}ld); using the defaults", code);
            }
        } else {
            id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
            NSDictionary *values = [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
            for (int i = 0; i < DNTPrefKeyCount; i++) {
                id value = values[@(kDNTPrefKeys[i].key)];
                int flag = [value isKindOfClass:[NSNumber class]] ? ([value boolValue] ? 1 : 0) : -1;
                bits = DNTPrefApply(bits, kDNTPrefKeys[i].bit, flag);
            }
        }
        unsigned old = atomic_exchange(&sPrefs, bits);
        if (old == bits && data) return;  // a notification that changed nothing here
        char off[256] = "";
        for (int i = 0; i < DNTPrefKeyCount; i++) {
            if (bits & kDNTPrefKeys[i].bit) continue;
            strlcat(off, off[0] ? ", " : "", sizeof(off));
            strlcat(off, kDNTPrefKeys[i].key, sizeof(off));
        }
        DNTLog("prefs: %{public}s%{public}s", off[0] ? "off: " : "all on", off);
    }
}

unsigned DNTPrefs(void) {
    return atomic_load(&sPrefs);
}

void DNTPrefsObserve(void (^changed)(void)) {
    int token;
    void (^handler)(void) = [changed copy];
    uint32_t status = notify_register_dispatch(kDNTPrefsNotification, &token,
                                               dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(__unused int t) {
        DNTPrefsLoad();
        if (handler) dispatch_async(dispatch_get_main_queue(), handler);
    });
    if (status != NOTIFY_STATUS_OK) {
        DNTLogError("prefs: change notifications unavailable (status %{public}u); options apply at launch", status);
    }
}

void DNTPrefsPublishActive(bool active) {
    // notifyd keeps a name's state only while someone holds a registration: this token is never cancelled.
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID && notify_register_check(kDNTActiveNotification, &token) != NOTIFY_STATUS_OK) {
        token = NOTIFY_TOKEN_INVALID;
        return;
    }
    notify_set_state(token, active ? 1 : 0);
}
