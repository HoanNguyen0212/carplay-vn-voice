THEOS_PACKAGE_SCHEME ?= rootless
THEOS_PACKAGE_ARCH = iphoneos-arm64
THEOS_PACKAGE_COMPRESSION_TYPE ?= gzip
TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

SUBPROJECTS = tweak daemon

include $(THEOS_MAKE_PATH)/aggregate.mk

after-stage::
	mkdir -p "$(THEOS_STAGING_DIR)/usr/bin"
	ln -sf ../libexec/carplay-vn-voiced "$(THEOS_STAGING_DIR)/usr/bin/carplay-vn-voice-ctl"

before-package::
	chmod 0644 "$(THEOS_STAGING_DIR)/Library/LaunchDaemons/com.hoan.carplayvnvoice.plist"
	chmod 0755 "$(THEOS_STAGING_DIR)/DEBIAN/postinst" "$(THEOS_STAGING_DIR)/DEBIAN/prerm" "$(THEOS_STAGING_DIR)/DEBIAN/postrm"
	chmod 0755 "$(THEOS_STAGING_DIR)/Library/Application Support/CarPlayVNVoice" "$(THEOS_STAGING_DIR)/Library/Application Support/CarPlayVNVoice/voices"
	chmod 0644 "$(THEOS_STAGING_DIR)/Library/Application Support/CarPlayVNVoice/voices"/*.m4a
