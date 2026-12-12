TARGET := iphone:clang:latest:14.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := FMMenu

# No Substrate / ElleKit hooks needed: we start from a plain constructor,
# so the dylib can also be injected into a re-signed IPA.
FMMenu_USE_SUBSTRATE := 0

FMMenu_FILES := \
	FMMenuMain.mm \
	FMPatchEngine.mm \
	FMMenuUI.mm

FMMenu_FRAMEWORKS := UIKit Foundation CoreGraphics QuartzCore
FMMenu_CFLAGS := -fobjc-arc -O2 -Wno-deprecated-declarations -Wno-unused-parameter
FMMenu_LDFLAGS := -Wl,-undefined,dynamic_lookup
FMMenu_LDFLAGS += -install_name @executable_path/Frameworks/FMMenu.dylib

include $(THEOS_MAKE_PATH)/tweak.mk
