# ios12 branch: iOS 12 build only (jailbreak + AppSync Unified install).
TARGET := iphone:clang:16.5:12.0
INSTALL_TARGET_PROCESSES = TrollBox

ARCHS = arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = TrollBox

# ============================================================================
# 1) The wrapper app — TrollBox.app. Root-UID via TrollStore's platform-
# application so it can copy the Control Center bundle into
# /Library/ControlCenter/Bundles/, install LaunchDaemons, write mobile-
# configs, etc. Private frameworks (StoreKitUI for AppRepack, Preferences
# for shared cells on AppRepack's Settings-style UI) are linked here.
# ============================================================================
TrollBox_FILES = $(wildcard TrollBox/*.m)
TrollBox_FRAMEWORKS = UIKit CoreGraphics QuartzCore Photos CoreLocation IOKit SystemConfiguration Security MapKit CoreImage
# iOS 12: UniformTypeIdentifiers (iOS 14) is absent and CoreServices isn't
# guaranteed — weak-link both so dyld doesn't refuse to launch the app.
TrollBox_LDFLAGS += -Wl,-weak_framework,UniformTypeIdentifiers -Wl,-weak_framework,CoreServices
TrollBox_PRIVATE_FRAMEWORKS = StoreKitUI Preferences StoreServices
TrollBox_CFLAGS = -DTB_LEGACY=1 -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new -Wno-arc-performSelector-leaks
TrollBox_CODESIGN_FLAGS = -Sentitlements.plist
TrollBox_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk

# ============================================================================
# TrollBoxWidget — iOS 14+ WidgetKit extension.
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
	@# --- 3c) ios12 build: NO TweakTools. TrollFools' binaries need iOS 14+
	@# (LC_BUILD_VERSION minos 14.0–17.5) and on a jailbroken iOS 12 the
	@# jailbreak's injector (Substrate) loads tweaks — Tweaks is a guide there.
	@# --- 3d) SF Symbols fallbacks (PNG templates, see Resources/SFCompat).
	@mkdir -p $(APP_BUNDLE)/SFCompat
	@cp -f Resources/SFCompat/*.png $(APP_BUNDLE)/SFCompat/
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
	@# v2.3 — jailbreak service packages (trollbox-pacd), built by CI
	@# (PACDaemon/build-debs.sh) and handed to Sileo/Zebra from Ad Blocking.
	@mkdir -p $(APP_BUNDLE)/AdBlock/Service
	@cp -f MYbloXX/Service/*.deb $(APP_BUNDLE)/AdBlock/Service/ 2>/dev/null || echo "WARN: MYbloXX/Service/ missing (CI builds the service .debs)"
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
	@# --- 4c/4d) ios12 build: no WidgetKit extension (iOS 14+) and no
	@# LocSimUI.dylib (SwiftUI, iOS 15+). LocSim uses the built-in ObjC screen;
	@# Reclaim points to a jailbreak kill-all tweak instead of the widget.
	@# --- 5) Convert to Payload/ layout for the .tipa. Theos stages the
	@# app under Applications/; we only want it INSIDE Payload/ for the .tipa,
	@# so move the .app and drop the leftover staging dirs.
	@mkdir -p $(THEOS_STAGING_DIR)/Payload
	@mv $(APP_BUNDLE) $(THEOS_STAGING_DIR)/Payload/
	@rm -rf $(THEOS_STAGING_DIR)/Applications
	@rm -rf $(THEOS_STAGING_DIR)/Library
	@echo "========== end after-stage =========="
