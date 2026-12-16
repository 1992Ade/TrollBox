**TrollBox for iOS 12 — test build (branch `ios12`)**

Jailbroken iOS 12 only (tested target: iPhone 5s, Amethyst). Not for
TrollStore: the regular iOS 14+ build stays on the
[latest release](https://github.com/__REPO__/releases/latest).

**Install**
1. In Sileo / Zebra / Cydia, add Karen's repo `https://cydia.akemi.ai/` and
   install **AppSync Unified**.
2. Download `__TIPA__` below and install it with an IPA installer
   (e.g. **Filza**: tap the file → *Install*).

AppSync lets iOS accept TrollBox's own signature and entitlements, which the
jailbreak then honours — the same rights TrollStore gives on iOS 14+.

**What differs from the iOS 14+ build**
- **Tweaks** → guide only: on a jailbroken iOS 12 device tweaks are loaded
  by Cydia Substrate (or your jailbreak's injector); use your package
  manager, `/Library/MobileSubstrate/DynamicLibraries` and Choicy.
- **No Home Screen widget** (iOS 14+). Reclaim → *Kill All in the app
  switcher* explains how to install the free tweak **XSwitcher**; *Close all
  apps* still works without it.
- **LocSim** uses the built-in screen (Andromeda's needs iOS 15).
- **Ad Blocking — local list**: install
  `trollbox-pacd_<version>_iphoneos-arm.deb` (rootful) with Sileo / Zebra /
  Cydia, or from TrollBox → Ad Blocking.
- No dark mode on iOS 12's system controls; icons are Material Design
  fallbacks (no SF Symbols on iOS 12).

**To test**: everything — first open **About Device** and check the
diagnostics (root helper, writable paths), then each section. Badge Color in
particular is untested on iOS 12.
