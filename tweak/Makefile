include ../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

# The SpringBoard dylib must be named zDynamicNotch.dylib: it has to sort after every other
# TweakInject image (RESEARCH.md §7.6, §8.2 step 4), so TWEAK_NAME is the file name. The client
# and status-bar dylibs sort just before it ('-' < '.'), so that rule still holds.
TWEAK_NAME = zDynamicNotch zDynamicNotch-Client zDynamicNotch-StatusBar

zDynamicNotch_FILES = $(wildcard src/*.m)
# ../probe/src provides DNPDecodeRules.h (the pure stub decoder the probe's evidence was built with).
zDynamicNotch_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src
zDynamicNotch_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Live Activity client dylib: injected only into the allowlisted renderers (filter plist and
# kDNCClients: ClockAngel, MediaRemoteUI). Shares the arming, log and memory helpers.
zDynamicNotch-Client_FILES = src/client/DNCTweak.m src/client/DNCControls.m src/DNTEnvironment.m src/DNTLog.m src/DNTMemory.m
zDynamicNotch-Client_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src -DDNT_CLIENT=1
zDynamicNotch-Client_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Status bar dylib (0.2.7): every UIKit .app process, SpringBoard included. The notch status bar's
# cutout follows the island span that the SpringBoard dylib publishes (RESEARCH.md §8.28).
zDynamicNotch-StatusBar_FILES = src/statusbar/DNSStatusBar.m src/DNTEnvironment.m src/DNTLog.m
zDynamicNotch-StatusBar_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src
zDynamicNotch-StatusBar_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Deliberately no INSTALL_TARGET_PROCESSES: this repo never resprings anything by itself.

include $(THEOS_MAKE_PATH)/tweak.mk
