ARCHS = arm64
TARGET = iphone:clang:12.4:12.0
INSTALL_TARGET_PROCESSES = SpringBoard
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = iPadHIDLegacy
iPadHIDLegacy_FILES = Tweak.m
iPadHIDLegacy_CFLAGS = -fobjc-arc
iPadHIDLegacy_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore
include $(THEOS_MAKE_PATH)/tweak.mk
