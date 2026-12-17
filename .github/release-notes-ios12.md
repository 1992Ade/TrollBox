**TrollBox for iOS 12 — test build (branch `ios12`)**

Tutorial, limitations and every file in one place:
**[Versions for iOS 12–13 (Jailbreak + AppSync)](https://github.com/1992Ade/Versions_for_iOS12-13_Jailbreak_and_AppSync)**.

Jailbroken iOS 12 only (tested on iPhone 5s, iOS 12.5.8, Amethyst). Not for
TrollStore: the regular iOS 14+ build stays on the
[latest release](https://github.com/__REPO__/releases/latest).

**Install (Amethyst)**
1. Sideload **Amethyst** (github.com/staturnzz/amethyst) with
   **Plume Impactor** (github.com/khcrysalis/PlumeImpactor) and jailbreak.
2. In Sileo, install **Filza** and **AppSync Unified** (repo
   `https://cydia.akemi.ai/`).
3. AirDrop `__TIPA__` (and the `.deb` below for Ad Blocking's local list)
   to the iPhone → open with **Filza** → it lands in
   `/var/mobile/Documents/Inbox/` → tap it → **Install**.

**App Store**: iOS 12 loses the App Store sign-in (Apple retired the old
address). Install the tweak **StoreAuthFix**
(https://computershik73.github.io/repo/apps/ru.computershik.storeauthfix/).

**Differences from the iOS 14+ build**
- **Tweaks** → guide: on iOS 12 we switch to Substrate (package manager,
  `/Library/MobileSubstrate/DynamicLibraries`, Choicy).
- **Kill All** → no widget and no *Close all apps* button: install
  **XSwitcher** (CUNSTUCK, BigBoss) — swipe down on a card → *Kill All*.
- **LocSim**: same screen as on iOS 15, rebuilt in UIKit.
- **Ad Blocking — local list**: `trollbox-pacd_<version>_iphoneos-arm.deb`
  (rootful), below or from the app.
- **Supervise**: restart the device after the toggle (a respring isn't
  enough).
- Material Design icons (no SF Symbols on iOS 12).
