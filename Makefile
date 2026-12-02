TARGET := iphone:clang:16.5:14.0
INSTALL_TARGET_PROCESSES = TrollBox

ARCHS = arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = TrollBox
LIBRARY_NAME     = libClearAllHook libUnseen

# ============================================================================
# 1) The wrapper app — TrollBox.app. Root-UID via TrollStore's platform-
# application so it can copy the Control Center bundle into
# /Library/ControlCenter/Bundles/, install LaunchDaemons, write mobile-
# configs, etc. Private frameworks (StoreKitUI for AppRepack, Preferences
# for shared cells on AppRepack's Settings-style UI) are linked here.
# ============================================================================
TrollBox_FILES = $(wildcard TrollBox/*.m)
TrollBox_FRAMEWORKS = UIKit CoreGraphics QuartzCore Photos CoreLocation IOKit SystemConfiguration CoreServices Security MapKit CoreImage
TrollBox_PRIVATE_FRAMEWORKS = StoreKitUI Preferences StoreServices
TrollBox_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new -Wno-arc-performSelector-leaks
TrollBox_CODESIGN_FLAGS = -Sentitlements.plist
TrollBox_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk

# ============================================================================
# 3) Hook dylibs — installed as jailbreak tweaks by TBTweakInstaller
#    (jailbreak required). They ship INSIDE TrollBox.app so the user can
#    install them with one toggle in Jailbreak Tweaks (Clear All, Unseen).
#    Everything that loads into SpringBoard / backboardd must carry an arm64e
#    slice (A12+ run those as arm64e and refuse arm64-only dylibs).
# ============================================================================
libClearAllHook_ARCHS = arm64 arm64e
libClearAllHook_FILES = HookDylib/ClearAllHook.m
libClearAllHook_FRAMEWORKS = UIKit Foundation
libClearAllHook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new
libClearAllHook_INSTALL_PATH = /Applications

# libUnseen — Lessica/82Flex's Unseen (MIT), vendored verbatim under
# Vendor/unseen. It neutralises CALayer disableUpdateMask in the render server
# (backboardd) and filters screenshot actions in SpringBoard, so it loads into
# BOTH those system processes via ElleKit (filter plist below). Uses Dobby
# (vendored static libdobby.a, arm64+arm64e) + Substrate (MSHookMessageEx).
# This is a jailbreak tweak — installed per-toggle by TBTweakInstaller.
libUnseen_ARCHS = arm64 arm64e
libUnseen_FILES = Vendor/unseen/Unseen.mm
libUnseen_FRAMEWORKS = Foundation CoreFoundation QuartzCore
libUnseen_LIBRARIES = dobby substrate
libUnseen_CFLAGS = -fobjc-arc -IVendor/unseen/include -Wno-deprecated-declarations -Wno-unguarded-availability-new
libUnseen_LDFLAGS = -LVendor/unseen/lib
libUnseen_INSTALL_PATH = /Applications


include $(THEOS_MAKE_PATH)/library.mk

# ============================================================================
# 4) TrollBoxWidget — iOS 14+ WidgetKit extension.
#    Two tiles: Kill All Apps, Clean up. Each is a Link that opens the
#    matching trollbox:// URL; the main app handles the actual work. The
#    extension lives at TrollBox.app/PlugIns/TrollBoxWidget.appex (iOS
#    convention for app extensions).
#    Built conditionally: if the Swift toolchain isn't available on the
#    build host (older CI), the widget step is skipped and the main app
#    still ships. The user re-adds the widget later via Theos.
# ============================================================================
# 2.0.8 — switched from raw `swiftc` to `xcrun -sdk iphoneos swiftc`.
# The raw swiftc on macos-latest targets macOS and can't resolve the
# iOS WidgetKit / SwiftUI module interfaces (what triggered the
# arm64-apple-ios.swiftinterface lookup failures in 2.0.7's CI run).
# xcrun routes through the iPhoneOS SDK and sets the right framework
# search path. HAS_WIDGET_TOOLCHAIN is YES when both xcrun AND the
# iphoneos SDK are present on the build host — otherwise the widget
# step is skipped cleanly and the main .tipa still ships.
HAS_WIDGET_TOOLCHAIN := $(shell command -v xcrun >/dev/null 2>&1 && xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 && echo yes)

# ============================================================================
# Packaging. Theos stages $(THEOS_STAGING_DIR)/Applications/TrollBox.app.
# The final .tipa carries ONLY Payload/TrollBox.app, with the hook dylibs and
# Ad Blocking assets embedded inside the .app — first-launch install code
# copies them where they need to go.
# ============================================================================
APP_BUNDLE     = $(THEOS_STAGING_DIR)/Applications/TrollBox.app
HOOK_CLEAR     = $(THEOS_STAGING_DIR)/Applications/libClearAllHook.dylib
HOOK_UNSEEN    = $(THEOS_STAGING_DIR)/Applications/libUnseen.dylib

after-stage::
	@echo "========== after-stage =========="
	@echo "Staged tree:"
	@find $(THEOS_STAGING_DIR) -maxdepth 4 -type d
	@# --- 3) App-level Info.plist and icons at the root of the .app bundle.
	@cp -f Info.plist $(APP_BUNDLE)/Info.plist
	@find Resources -maxdepth 1 -name 'icon-*.png' -exec cp -f {} $(APP_BUNDLE)/ \; 2>/dev/null || true
	@# Embed haoict's killall binary (from ResolutionSetterSwift 1.1 IPA) so
	@# ResSetter can respring via rootSpawn $(APP_BUNDLE)/killall SpringBoard.
	@# Our TBProcessUtils.forceRespring uses in-process kill+sysctl today
	@# which also works; this is a backup path for parity with upstream.
	@if [ -f Resources/killall ]; then \
	  cp -f Resources/killall $(APP_BUNDLE)/killall; \
	  chmod +x $(APP_BUNDLE)/killall; \
	  echo "Embedded killall helper for ResSetter."; \
	fi
	@# --- 3b) Embed the hook dylibs inside the .app so the UI can hand
	@# them to TBTweakInstaller at one tap (Jailbreak Tweaks → Clear All,
	@# Unseen). The dylibs land at $(APP_BUNDLE)/<leafname> which matches the
	@# path the installer probes. Each ships with a pre-generated ElleKit /
	@# MobileSubstrate filter .plist (ClearAll filters SpringBoard; Unseen
	@# filters backboardd + SpringBoard). TBTweakInstaller cp's them FROM THE
	@# BUNDLE (a non-virtualised path roothide's cp can read) instead of
	@# staging to /var/tmp, which roothide remaps.
	@if [ ! -f "$(HOOK_CLEAR)" ] || [ ! -f "$(HOOK_UNSEEN)" ]; then \
	  echo "ERROR: a hook dylib is missing from staging — cannot ship Clear All / Unseen"; \
	  exit 1; \
	fi
	@cp -f "$(HOOK_CLEAR)"  "$(APP_BUNDLE)/"
	@cp -f "$(HOOK_UNSEEN)" "$(APP_BUNDLE)/"
	@printf '%s' '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Filter</key><dict><key>Bundles</key><array><string>com.apple.springboard</string></array></dict></dict></plist>' > "$(APP_BUNDLE)/libClearAllHook.plist"
	@printf '%s' '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Filter</key><dict><key>Bundles</key><array><string>com.apple.backboardd</string><string>com.apple.springboard</string></array></dict></dict></plist>' > "$(APP_BUNDLE)/libUnseen.plist"
	@echo "Embedded hook dylibs + filter plists inside TrollBox.app."
	@# --- 3c) TweakTools: TrollFools' binaries (MIT) + CydiaSubstrate.framework.
	@# Tweaks runs these as root to write target apps' Frameworks and re-sign.
	@# They ship at the ROOT of TrollBox.app (next to the main executable and
	@# the `killall` helper), exactly like TrollFools — TrollStore re-signs and
	@# entitles every Mach-O at the bundle root at install time, so the tools
	@# can be spawned. In a subfolder they kept their ad-hoc signature and AMFI
	@# refused to launch them (the "ldid rc=-1" error). The @executable_path
	@# dylib refs (libcrypto.3.dylib …) resolve to their siblings at the root.
	@if [ ! -d "Resources/TweakTools" ]; then \
	  echo "ERROR: Resources/TweakTools missing — Tweaks injection can't ship"; \
	  exit 1; \
	fi
	@cp -f Resources/TweakTools/cp Resources/TweakTools/cp-15 Resources/TweakTools/mkdir \
	       Resources/TweakTools/chown Resources/TweakTools/rm Resources/TweakTools/mv \
	       Resources/TweakTools/mv-15 Resources/TweakTools/ldid Resources/TweakTools/ct_bypass \
	       Resources/TweakTools/insert_dylib Resources/TweakTools/install_name_tool \
	       Resources/TweakTools/optool Resources/TweakTools/libcrypto.3.dylib \
	       Resources/TweakTools/libintl.8.dylib Resources/TweakTools/libiosexec.1.dylib \
	       Resources/TweakTools/libxar.1.dylib "$(APP_BUNDLE)/"
	@unzip -oq Resources/TweakTools/CydiaSubstrate.framework.zip -d "$(APP_BUNDLE)/"
	@# Sign each tool WITH platform-application (+ no-container), like the
	@# killall helper that spawns fine. A bare `ldid -S` strips entitlements, so
	@# ldid (which ships with empty entitlements) ends up without
	@# platform-application and AMFI refuses to launch it — that's the
	@# "posix_spawn failed (errno 202)" / ldid rc=-1. Signing with the plist
	@# gives every tool the entitlement it needs to be spawned, TrollStore-only.
	@for b in cp cp-15 mkdir chown rm mv mv-15 ldid ct_bypass insert_dylib install_name_tool optool; do \
	  chmod +x "$(APP_BUNDLE)/$$b" 2>/dev/null || true; \
	  ldid -SResources/TweakTools/tool-entitlements.plist "$(APP_BUNDLE)/$$b" 2>/dev/null || true; \
	done
	@echo "Embedded TweakTools (TrollFools binaries + CydiaSubstrate) at TrollBox.app root, signed with platform-application."
	@# --- 4) Embed the Ad Blocking assets (4 PACs + 2 mobileconfig templates).
	@# These are read at runtime by ABMainViewController to build the user's
	@# chosen mobileconfig on-device.
	@mkdir -p $(APP_BUNDLE)/AdBlock/PAC
	@mkdir -p $(APP_BUNDLE)/AdBlock/Templates
	@cp -f MYbloXX/PAC/*.pac           $(APP_BUNDLE)/AdBlock/PAC/   2>/dev/null || echo "WARN: MYbloXX/PAC/ missing"
	@cp -f MYbloXX/Templates/*.plist   $(APP_BUNDLE)/AdBlock/Templates/ 2>/dev/null || echo "WARN: MYbloXX/Templates/ missing"
	@# 2.1.0 — pre-signed profiles (16 variants, built + CMS-signed by CI)
	@# and the build date of the bundled blocklist.
	@mkdir -p $(APP_BUNDLE)/AdBlock/Profiles
	@cp -f MYbloXX/Profiles/*.mobileconfig $(APP_BUNDLE)/AdBlock/Profiles/ 2>/dev/null || echo "WARN: MYbloXX/Profiles/ missing (CI generates them)"
	@date -u +%Y-%m-%d > $(APP_BUNDLE)/AdBlock/PAC/BUILD_DATE
	@# --- 4b) Embed the localisation bundles (8 languages, pre-generated).
	@# TBL10n reads these at runtime: <App>/TBLocalizationBundles/<lang>.lproj/
	@# TrollBox.strings. Keeping them under TBLocalizationBundles rather than
	@# the standard <lang>.lproj at the .app root means iOS doesn't try to
	@# auto-switch our UI based on the device language — TBL10n keeps full
	@# control over which .strings file is read.
	@if [ -d Resources/TBLocalizationBundles ]; then \
	  mkdir -p $(APP_BUNDLE)/TBLocalizationBundles; \
	  cp -R Resources/TBLocalizationBundles/* $(APP_BUNDLE)/TBLocalizationBundles/; \
	  echo "Embedded localisation bundles for 8 languages."; \
	else \
	  echo "WARN: Resources/TBLocalizationBundles missing"; \
	fi
	@echo "== Final .app bundle contents =="
	@ls -la $(APP_BUNDLE)
	@echo "== AdBlock assets =="
	@ls -la $(APP_BUNDLE)/AdBlock/PAC/ $(APP_BUNDLE)/AdBlock/Templates/ 2>/dev/null
	@# --- 4c) Build and embed the WidgetKit extension.
	@#
	@# 2.0.8 rewrite:
	@#   - swiftc → `xcrun -sdk iphoneos swiftc`, which routes through the
	@#     Xcode iOS toolchain. The 2.0.7 run used raw swiftc + the theos
	@#     iPhoneOS SDK which can't resolve WidgetKit / SwiftUI's generated
	@#     .swiftinterface files (the ldid errno=2 crash was downstream of
	@#     swiftc returning an empty output).
	@#   - exit code from swiftc is captured into a tmp var instead of
	@#     piped through sed (2.0.7's `swiftc ... 2>&1 | sed` swallowed
	@#     the rc; the `&&` kept going as if the build had succeeded).
	@#   - on failure, the empty .appex directory is removed, a note is
	@#     printed, and the main .tipa still ships without the widget.
	@#   - the .appex is signed with its own small entitlements set
	@#     (TrollBoxWidget/entitlements.plist — plain application-identifier
	@#     for extension loading) instead of inheriting the main app's full
	@#     platform-application entitlements.
	@#   - Swift runtime: iOS 13+ bakes libswiftCore.dylib into dyld shared
	@#     cache under /usr/lib/swift/, so no runtime bundling needed; we
	@#     still add an rpath there so older iOS 14 betas pick it up too.
	@if [ "$(HAS_WIDGET_TOOLCHAIN)" = "yes" ] && [ -d TrollBoxWidget ]; then \
	  echo "========== widget build =========="; \
	  mkdir -p $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex; \
	  IOS_SDK=$$(xcrun --sdk iphoneos --show-sdk-path); \
	  echo "  iOS SDK: $$IOS_SDK"; \
	  xcrun -sdk iphoneos swiftc \
	    -target arm64-apple-ios14.0 \
	    -emit-executable \
	    -parse-as-library \
	    -F $$IOS_SDK/System/Library/Frameworks \
	    -framework Foundation \
	    -framework UIKit \
	    -framework SwiftUI \
	    -framework WidgetKit \
	    -Xlinker -rpath -Xlinker /usr/lib/swift \
	    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
	    -o $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget \
	    TrollBoxWidget/TrollBoxWidget.swift; \
	  RC=$$?; \
	  if [ $$RC -eq 0 ] && [ -f $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget ]; then \
	    cp TrollBoxWidget/Info.plist \
	      $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/Info.plist; \
	    for lp in TrollBoxWidget/*.lproj; do \
	      [ -d "$$lp" ] || continue; \
	      cp -R "$$lp" $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/; \
	    done; \
	    echo "  🌐 Embedded $$(ls -d TrollBoxWidget/*.lproj 2>/dev/null | wc -l | tr -d ' ') widget localisations."; \
	    if [ -f TrollBoxWidget/entitlements.plist ]; then \
	      ldid -STrollBoxWidget/entitlements.plist \
	        $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget; \
	    else \
	      ldid -S \
	        $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget; \
	    fi; \
	    echo "  ✅ Built and embedded TrollBoxWidget.appex ($$(stat -f%z $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget 2>/dev/null || stat -c%s $(APP_BUNDLE)/PlugIns/TrollBoxWidget.appex/TrollBoxWidget) bytes)."; \
	  else \
	    echo "  ❌ Widget swiftc failed (rc=$$RC)."; \
	    exit 1; \
	  fi; \
	  echo "========== end widget build =========="; \
	else \
	  echo "ERROR: xcrun / iphoneos SDK unavailable — cannot build the widget."; \
	  exit 1; \
	fi
	@# --- 4d) 2.1.0 — LocSimUI.dylib: Andromeda's SwiftUI LocSim (+ AlertKit)
	@# compiled with the Xcode iOS toolchain into a dylib that TrollBox
	@# dlopen()s on iOS 15+ (see LocSimUI/README.md). Any failure stops the
	@# build — no silent skip.
	@if [ "$(HAS_WIDGET_TOOLCHAIN)" = "yes" ]; then \
	  echo "========== LocSimUI build =========="; \
	  mkdir -p $(APP_BUNDLE)/Frameworks; \
	  xcrun -sdk iphoneos swiftc \
	    -target arm64-apple-ios15.0 \
	    -emit-library \
	    -parse-as-library \
	    -module-name LocSimUI \
	    -O \
	    -import-objc-header LocSimUI/LocSimPrivateHeaders.h \
	    -framework CoreLocation -framework MapKit -framework SwiftUI -framework UIKit \
	    -Xlinker -install_name -Xlinker @rpath/LocSimUI.dylib \
	    -Xlinker -rpath -Xlinker /usr/lib/swift \
	    -o $(APP_BUNDLE)/Frameworks/LocSimUI.dylib \
	    $$(find LocSimUI -name '*.swift' | sort) || exit 1; \
	  ldid -S $(APP_BUNDLE)/Frameworks/LocSimUI.dylib || exit 1; \
	  echo "  ✅ Built LocSimUI.dylib"; \
	else \
	  echo "ERROR: xcrun / iphoneos SDK unavailable — cannot build LocSimUI."; \
	  exit 1; \
	fi
	@# --- 5) Convert to Payload/ layout for the .tipa. Theos stages the
	@# dylibs standalone at Applications/libClearShotHook.dylib + the Clear
	@# All twin — we only want them INSIDE the .app (step 3b above), not as
	@# siblings. rm -rf Applications after we moved the .app safely.
	@mkdir -p $(THEOS_STAGING_DIR)/Payload
	@mv $(APP_BUNDLE) $(THEOS_STAGING_DIR)/Payload/
	@rm -rf $(THEOS_STAGING_DIR)/Applications
	@rm -rf $(THEOS_STAGING_DIR)/Library
	@echo "========== end after-stage =========="
