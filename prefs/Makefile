TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

# Standalone rootless package: bundle.mk then stages the bundle under
# /var/jb/Library/PreferenceBundles and relocates layout/Library/... to
# /var/jb/Library/... . (When built as a subproject of the main Makefile,
# the exported value is the same.)
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SolarPrefs
SolarPrefs_FILES = SOLPrefsRootController.m SOLPrefsUI.m SOLPrefsCells.m
SolarPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
SolarPrefs_PRIVATE_FRAMEWORKS = Preferences
SolarPrefs_INSTALL_PATH = /Library/PreferenceBundles
SolarPrefs_RESOURCE_DIRS = Resources
SolarPrefs_CFLAGS = -fobjc-arc -O2 -Wall -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/bundle.mk

INSTALL_TARGET_PROCESSES = Preferences
