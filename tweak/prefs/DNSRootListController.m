// DNSRootListController: the DynamicNotch Settings pane (0.4.0, RESEARCH.md §8.46). Plain Preferences.framework
// cells from Root.plist, so it looks and behaves like Apple's panes (dark mode included). The options live in
// one plist under the jailbreak root, where the sandboxed clients can read it (DNTPrefs.h); every change
// is written atomically and announced with a Darwin notification. Installs no hooks.
#import "DNSRootListController.h"
#import "../src/DNTPrefs.h"
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <sys/stat.h>

static NSString *const kDNSSourceURL = @"https://github.com/aimeeaidanu/dynamic-notch";
// The kill switches and the arm file (tweak/src/DNTEnvironment.m), read with lstat only.
static const char *const kDNSKillPaths[] = {
    "/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled",
    "/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled",
};
static const char kDNSArmPath[] = "/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed";

@implementation DNSRootListController

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

#pragma mark - Storage

- (NSMutableDictionary *)storedValues {
    NSDictionary *values = [NSDictionary dictionaryWithContentsOfFile:@kDNTPrefsPath];
    return [values isKindOfClass:[NSDictionary class]] ? [values mutableCopy] : [NSMutableDictionary dictionary];
}

- (BOOL)storeValues:(NSDictionary *)values {
    NSError *error = nil;
    BOOL saved = [values writeToURL:[NSURL fileURLWithPath:@kDNTPrefsPath] error:&error];
    if (saved) {
        notify_post(kDNTPrefsNotification);
    } else {
        [self showAlert:@"Could Not Save" message:error.localizedDescription ?: @"The settings file is not writable."];
    }
    return saved;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    id value = key ? [self storedValues][key] : nil;
    return [value isKindOfClass:[NSNumber class]] ? value : [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;
    NSMutableDictionary *values = [self storedValues];
    values[key] = value;
    if (![self storeValues:values]) {
        [self reloadSpecifier:specifier animated:YES];  // the switch goes back to the stored value
        return;
    }
    if ([key isEqualToString:@"enabled"]) [self reloadSpecifierID:@"status" animated:YES];
}

#pragma mark - Read-only rows

- (BOOL)fileExists:(const char *)path {
    struct stat info;
    return lstat(path, &info) == 0;
}

// What SpringBoard runs now (it holds this state while its hooks are ready) against what the files and
// the switch ask for at the next respring.
- (NSString *)statusValue:(PSSpecifier *)specifier {
    int token;
    uint64_t state = 0;
    if (notify_register_check(kDNTActiveNotification, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    id enabled = [self storedValues][@"enabled"];
    NSString *reason = nil;
    struct stat info;
    if ([self fileExists:kDNSKillPaths[0]] || [self fileExists:kDNSKillPaths[1]]) {
        reason = @"Kill Switch";
    } else if (lstat(kDNSArmPath, &info) != 0 || !S_ISREG(info.st_mode)) {
        reason = @"Not Armed";
    } else if ([enabled isKindOfClass:[NSNumber class]] && ![enabled boolValue]) {
        reason = @"Turned Off";
    }
    if (state == 1) return reason ? @"On Until Respring" : @"On";
    return reason ? [@"Off: " stringByAppendingString:reason] : @"Respring to Turn On";
}

- (NSString *)versionValue:(PSSpecifier *)specifier {
    return @DN_VERSION;
}

#pragma mark - Buttons

- (void)respring {
    [self confirm:@"Respring?" message:@"SpringBoard restarts. Open apps keep running." action:@"Respring"
       destructive:NO handler:^{ [self sendRespring]; }];
}

- (void)sendRespring {
    // Apple's relaunch action, sent the way SpringBoard's own clients send it: no process is spawned.
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY);
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
    Class actionClass = objc_getClass("SBSRelaunchAction");
    Class serviceClass = objc_getClass("FBSSystemService");
    SEL make = sel_registerName("actionWithReason:options:targetURL:");
    SEL shared = sel_registerName("sharedService");
    SEL send = sel_registerName("sendActions:withResult:");
    if (![actionClass respondsToSelector:make] || ![serviceClass respondsToSelector:shared]) {
        [self showAlert:@"Respring Unavailable" message:@"Respring from your package manager instead."];
        return;
    }
    // Options 4: fade to black, as a respring from Settings normally looks.
    id action = ((id (*)(Class, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)(actionClass, make,
                                                                                    @"RestartRenderServer", 4, nil);
    id service = ((id (*)(Class, SEL))objc_msgSend)(serviceClass, shared);
    if (!action || ![service respondsToSelector:send]) {
        [self showAlert:@"Respring Unavailable" message:@"Respring from your package manager instead."];
        return;
    }
    ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, send, [NSSet setWithObject:action], nil);
}

- (void)resetDefaults {
    [self confirm:@"Reset to Defaults?" message:@"Every option goes back to on. Turning DynamicNotch back on needs a respring."
           action:@"Reset" destructive:YES handler:^{
        if ([self storeValues:@{}]) [self reloadSpecifiers];
    }];
}

- (void)openSource {
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:kDNSSourceURL] options:@{} completionHandler:nil];
}

#pragma mark - Alerts

- (void)showAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirm:(NSString *)title message:(NSString *)message action:(NSString *)action destructive:(BOOL)destructive
        handler:(void (^)(void))handler {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:action
                                              style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) { handler(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
