# DynamicNotchProbe — read-only SpringBoard diagnostic (M0). Build: gmake package FINALPACKAGE=1
include ../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DynamicNotchProbe

DynamicNotchProbe_FILES = $(wildcard src/*.m)
DynamicNotchProbe_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter
DynamicNotchProbe_FRAMEWORKS = UIKit Foundation
DynamicNotchProbe_LIBRARIES = MobileGestalt

# Deliberately no INSTALL_TARGET_PROCESSES: this repo never resprings anything by itself.

include $(THEOS_MAKE_PATH)/tweak.mk
