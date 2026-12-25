THEOS_PACKAGE_SCHEME ?= rootless
THEOS_PACKAGE_ARCH = iphoneos-arm64
THEOS_PACKAGE_COMPRESSION_TYPE ?= gzip
TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CarPlayVNVoiceProbe

CarPlayVNVoiceProbe_FILES = CarPlayVNVoiceProbe.m
CarPlayVNVoiceProbe_CFLAGS = -fobjc-arc -Wall -Wextra
CarPlayVNVoiceProbe_FRAMEWORKS = Foundation UIKit QuartzCore
CarPlayVNVoiceProbe_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
