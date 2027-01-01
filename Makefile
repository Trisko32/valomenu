TARGET := iphone:clang:latest:14.0
ARCHS  := arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = valomenu

valomenu_FILES        = src/Tweak.m src/hide_dylib.m src/ac_bypass.m src/ue4_reader.m src/esp_view.m src/mod_menu.m src/fishhook.c
valomenu_CFLAGS       = -fobjc-arc -Isrc -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable -Wno-unused-label -Wno-unused-value -fvisibility=default
valomenu_CCFLAGS      = -fobjc-arc -Isrc -std=c++17 -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable -Wno-unused-label -fvisibility=default
valomenu_FRAMEWORKS   = UIKit Foundation CoreGraphics QuartzCore AudioToolbox
valomenu_LDFLAGS      = -Wl,-undefined,dynamic_lookup -Wl,-install_name,@executable_path/Frameworks/valomenu.dylib
valomenu_INSTALL_PATH = /usr/lib

include $(THEOS_MAKE_PATH)/library.mk
