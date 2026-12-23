TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Solar
Solar_FILES = Tweak.xm SOLPrefs.m SOLClockOverlay.m SOLPosterBoard.xm
Solar_CFLAGS = -fobjc-arc -O2 -Wall -Wno-unused-variable -Wno-deprecated-declarations
Solar_FRAMEWORKS = UIKit Foundation QuartzCore CoreText

include $(THEOS_MAKE_PATH)/tweak.mk
