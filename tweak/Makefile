include ../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

# The SpringBoard dylib must be named zDynamicNotch.dylib: it has to sort after every other
# TweakInject image (RESEARCH.md §7.6, §8.2 step 4), so TWEAK_NAME is the file name. The client
# dylib sorts just before it ('-' < '.'), so that rule still holds.
TWEAK_NAME = zDynamicNotch zDynamicNotch-Client

zDynamicNotch_FILES = $(wildcard src/*.m)
# ../probe/src provides DNPDecodeRules.h (the pure stub decoder the probe's evidence was built with).
zDynamicNotch_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src
zDynamicNotch_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Client dylib: enables the allowlisted renderers (kDNCClients: ClockAngel, MediaRemoteUI, Maps, BluetoothUIService,
# InCallService), which the filter plist names exactly (0.3.7). Shares the arming, log and memory helpers.
zDynamicNotch-Client_FILES = src/client/DNCTweak.m src/client/DNCControls.m src/DNTEnvironment.m src/DNTLog.m src/DNTMemory.m src/DNTPrefs.m
zDynamicNotch-Client_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src -DDNT_CLIENT=1
zDynamicNotch-Client_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Deliberately no INSTALL_TARGET_PROCESSES: this repo never resprings anything by itself.

# 0.4.0: the Settings pane (prefs/), its own bundle in the same package.
SUBPROJECTS += prefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
