include ../../mk/toolchain.mk
include $(THEOS)/makefiles/common.mk

# The Settings pane (0.4.0, RESEARCH.md §8.46): Preferences.framework cells only, no hooks.
BUNDLE_NAME = DynamicNotch

DynamicNotch_FILES = DNSRootListController.m
DynamicNotch_INSTALL_PATH = /Library/PreferenceBundles
DynamicNotch_FRAMEWORKS = UIKit Foundation
DynamicNotch_PRIVATE_FRAMEWORKS = Preferences
DynamicNotch_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -DDN_VERSION='"$(shell sed -n 's/^Version: //p' ../control)"'

include $(THEOS_MAKE_PATH)/bundle.mk

# PreferenceLoader lists the pane in Settings from this entry.
internal-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences"$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/DynamicNotch.plist"$(ECHO_END)
