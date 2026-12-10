include ../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

# The dylib must be named zDynamicNotch.dylib: it has to sort after every other TweakInject image
# (RESEARCH.md §7.6, §8.2 step 4), so TWEAK_NAME is the file name.
TWEAK_NAME = zDynamicNotch

zDynamicNotch_FILES = $(wildcard src/*.m)
# ../probe/src provides DNPDecodeRules.h (the pure stub decoder the probe's evidence was built with).
zDynamicNotch_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -I../probe/src
zDynamicNotch_FRAMEWORKS = UIKit Foundation CydiaSubstrate

# Deliberately no INSTALL_TARGET_PROCESSES: this repo never resprings anything by itself.

include $(THEOS_MAKE_PATH)/tweak.mk
