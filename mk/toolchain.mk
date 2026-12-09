# Project-local Theos configuration shared by every package in this repository.
# Include this file *before* $(THEOS)/makefiles/common.mk.
#
# Exclusive target: iPhone 14 (iPhone14,7), iOS 16.4.1, Dopamine rootless, arm64e.
# No other device, firmware or packaging scheme is supported.

THEOS ?= $(HOME)/theos

# theos/sdks ships this SDK as "iPhoneOS16.5.sdk", but its SDKSettings/SystemVersion say iOS 16.4
# (build 20E238), the closest available match to the target's 16.4.1 (20E252). Deployment target
# 16.4 gives LC_BUILD_VERSION minos=16.4 (and sdk=16.4, read from SDKSettings).
TARGET := iphone:clang:16.5:16.4

# A15 only. SpringBoard is arm64e; an arm64 slice would be dead weight.
ARCHS := arm64e

# Dopamine is rootless: /var/jb prefix, iphoneos-arm64 package architecture.
THEOS_PACKAGE_SCHEME := rootless

# Reproducible payload. ld64 derives LC_UUID from the output including the debug map (stabs),
# which records object-file mtimes and absolute source/object paths, before Theos strips it. So:
#   - ZERO_AR_DATE zeroes the recorded mtimes;
#   - -fdebug-compilation-dir=. records "." instead of the absolute build directory. It is a
#     constant, so Theos's object-file tag (a hash of the CFLAGS) does not depend on the path;
#   - -oso_prefix makes object paths in the debug map relative to the project directory, where
#     dsymutil runs, so .dSYM generation still finds them.
# Result: the same commit built with the same toolchain gives a byte-identical dylib wherever it
# is checked out. The .deb itself is not reproducible (tar mtimes); compare the payload digests
# printed by scripts/verify-package.sh instead.
export ZERO_AR_DATE := 1
ADDITIONAL_CFLAGS += -fdebug-compilation-dir=.
ADDITIONAL_LDFLAGS += -Wl,-oso_prefix,$(realpath $(CURDIR))/

# --- Command Line Tools-only toolchain ------------------------------------------------------
# With CLT (no Xcode.app), `xcrun -sdk iphoneos -f <tool>` fails because there is no iPhoneOS
# platform, so Theos would resolve every TARGET_* tool to an empty string. The CLT clang/ld are
# the same Apple LLVM used by Xcode and can target iOS when given an iPhoneOS sysroot, which Theos
# supplies from $(THEOS)/sdks via -isysroot. We only override the tool *paths*; flags, target
# triple and ABI are left entirely to Theos/clang defaults.
ifeq ($(shell xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 && echo yes),)
_DN_CLT_BIN := $(patsubst %/,%,$(dir $(shell xcrun -f clang 2>/dev/null)))
ifeq ($(_DN_CLT_BIN),)
$(error Could not locate clang via xcrun; install the Xcode Command Line Tools)
endif
TARGET_CC := $(_DN_CLT_BIN)/clang
TARGET_CXX := $(_DN_CLT_BIN)/clang++
TARGET_LD := $(_DN_CLT_BIN)/clang
TARGET_LIPO := $(_DN_CLT_BIN)/lipo
TARGET_STRIP := $(_DN_CLT_BIN)/strip
TARGET_CODESIGN_ALLOCATE := $(_DN_CLT_BIN)/codesign_allocate
TARGET_LIBTOOL := $(_DN_CLT_BIN)/libtool
TARGET_DSYMUTIL := $(_DN_CLT_BIN)/dsymutil
endif

# --- Device safety rail ---------------------------------------------------------------------
# Never push to a device from this repo unless the owner explicitly approves it for that session.
# Primary rail: parse-time error for any goal ending in "install" (install, internal-install,
# before-install, after-install, ...) or "do". It cannot race with parallel builds.
# Secondary rail: this file is included before common.mk, so this double-colon recipe runs before
# Theos's own internal-install recipe even if the goal is reached indirectly.
ifneq ($(DN_ALLOW_DEVICE_INSTALL),1)
ifneq ($(filter %install do,$(MAKECMDGOALS)),)
$(error Refusing to install: device installs require explicit owner approval. See docs/DEVICE_TESTING.md)
endif
internal-install::
	@echo "Refusing to install: device installs require explicit owner approval." >&2; exit 1
# Clearing .DEFAULT_GOAL lets the next parsed rule (Theos's `all`) become the default again.
.DEFAULT_GOAL :=
endif
