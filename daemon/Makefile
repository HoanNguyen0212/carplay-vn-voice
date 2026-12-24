THEOS_PACKAGE_SCHEME ?= rootless
THEOS_PACKAGE_ARCH = iphoneos-arm64
THEOS_PACKAGE_COMPRESSION_TYPE ?= gzip
TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TOOL_NAME = carplay-vn-voiced

carplay-vn-voiced_FILES = main.m CPVNVoiceEngine.m ../core/vn_voice_core.c
carplay-vn-voiced_CFLAGS = -fobjc-arc -Wall -Wextra -I../core -I.
carplay-vn-voiced_LDFLAGS = -Wl,-sectcreate,__TEXT,__info_plist,$(abspath Info.plist)
carplay-vn-voiced_FRAMEWORKS = Foundation AVFoundation Speech AudioToolbox
carplay-vn-voiced_CODESIGN_FLAGS = -Sentitlements.plist
carplay-vn-voiced_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
