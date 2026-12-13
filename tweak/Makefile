include ../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

# The SpringBoard dylib must be named zDynamicNotch.dylib: it has to sort after every other
# TweakInject image (RESEARCH.md §7.6, §8.2 step 4), so TWEAK_NAME is the file name. The ClockAngel
# dylib (RESEARCH.md §8.14) sorts just before it ('-' < '.'), so that rule still holds.
TWEAK_NAME = zDynamicNotch zDynamicNotch-ClockAngel

zDynamicNotch_FILES = $(wildcard src/*.m)
# ../probe/src provides DNPDecodeRules.h (the pure stub decoder the probe's evidence was built with).
zDynamicNotch_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src
zDynamicNotch_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Injected only into com.apple.ClockAngel (its filter plist). Shares the arming, guard, log and
# memory helpers; none of the SpringBoard hooks, rules or fingerprints are compiled in except the
# shared pure headers.
zDynamicNotch-ClockAngel_FILES = src/clockangel/DNCTweak.m src/DNTCrashGuard.m src/DNTEnvironment.m \
    src/DNTLog.m src/DNTMemory.m
zDynamicNotch-ClockAngel_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src -DDNT_CLOCKANGEL=1
zDynamicNotch-ClockAngel_FRAMEWORKS = Foundation CydiaSubstrate

# Deliberately no INSTALL_TARGET_PROCESSES: this repo never resprings anything by itself.

include $(THEOS_MAKE_PATH)/tweak.mk
