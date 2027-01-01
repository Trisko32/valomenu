TARGET := iphone:clang:latest:14.0
ARCHS  := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = valomenu

valomenu_FILES        = src/Tweak.mm src/hide_dylib.m src/ac_bypass.m src/ue4_reader.m src/esp_view.m src/mod_menu.m src/fishhook.c
valomenu_CFLAGS       = -fobjc-arc -Isrc -Wno-deprecated-declarations
valomenu_CCFLAGS      = -fobjc-arc -Isrc -std=c++17
valomenu_FRAMEWORKS   = UIKit Foundation CoreGraphics QuartzCore
valomenu_LDFLAGS      = -Wl,-undefined,dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk
