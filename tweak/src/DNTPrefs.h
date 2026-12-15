// DNTPrefs: the Settings pane's options, read by both dylibs (0.4.0, RESEARCH.md §8.46). The pane writes a
// plist next to the kill switch, under the jailbreak root, because the sandboxed clients cannot see
// /var/mobile/Library/Preferences (DNTEnvironment.m). The pane posts kDNTPrefsNotification after each change.
// A file that is missing or unreadable gives the defaults (DNTPrefDefaults: 0.3.8's behavior).
#pragma once

#import <Foundation/Foundation.h>
#import "DNTPrefsRules.h"

#define kDNTPrefsPath "/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.plist"
#define kDNTPrefsNotification "com.aimeeaidanu.dynamicnotch/preferences"
// SpringBoard's notify state on this name: 1 while its hooks are ready, 0 from the start of a launch until then.
// Only the pane's status row reads it.
#define kDNTActiveNotification "com.aimeeaidanu.dynamicnotch/active"

/// Reads the file and stores the options (any thread). Logs the options that are off, and a read error once.
void DNTPrefsLoad(void);

/// The options last loaded (DNTPrefDefaults before the first load). Any thread.
unsigned DNTPrefs(void);

/// Reloads on every kDNTPrefsNotification, then runs `changed` (may be NULL) on the main queue.
void DNTPrefsObserve(void (^_Nullable changed)(void));

/// SpringBoard only: publishes whether the hooks are ready (kDNTActiveNotification).
void DNTPrefsPublishActive(bool active);
