<p align="center">
  <img src=".github/assets/icon.png" width="128" alt="TrollBox icon">
</p>

# TrollBox

> *A single-icon re-bundle of iOS 14-16 TrollStore utilities I use daily.*

**TrollBox** is a re-bundle of various existing TrollStore utilities I find
useful and functional on iOS 14-16 (device of reference: iPhone SE 1st-gen
on iOS 15.8.8). Other similar tools exist, but these are the ones I actually
use; rather than switching between ten apps I put mine under one icon.
Install once, pick what you need from the home grid.

**TrollStore is all you need — with one optional exception.** Every section
runs under TrollStore alone. The only part that needs a jailbreak is the
**local list of Ad Blocking**: it is served by a small TrollBox jailbreak
service (iOS 15+, installed from the app through Sileo / Zebra). Without a
jailbreak, Ad Blocking simply uses the GitHub list. Other things that
genuinely need a jailbreak (modifying SpringBoard or the render server) are
**not** shipped — this README points you to an existing, maintained tweak you
install through your package manager instead. See **Jailbreak alternatives**
below.

**Compatibility**: iOS 14.0 - 16.6.1, any device TrollStore runs on. LocSim's
Andromeda screen needs iOS 15+ (iOS 14 gets the same screen rebuilt in UIKit).
Ad Blocking's local list needs a jailbroken iOS 15+ (rootless or RootHide).
**iOS 12**: separate jailbreak build (AppSync), see
[iOS 12 (jailbreak + AppSync)](#ios-12-jailbreak--appsync).

**Latest release**: [github.com/1992Ade/TrollBox/releases/latest](https://github.com/1992Ade/TrollBox/releases/latest)

## What's inside (TrollStore — one optional jailbreak part)

| Section | What it does |
|---|---|
| LocSim | Spoof a fixed GPS location (Andromeda's LocSim, simplified) |
| Ad Blocking | PAC ad-block profile from StevenBlack hosts (MYbloXX) — GitHub list (TrollStore); local list **jailbreak only** (iOS 15+, TrollBox service) |
| Reclaim Memory | Free RAM + delete logs/caches/orphan containers; widget's **Kill All** / **Clean up** |
| AppRepack | Add an incompatible/removed app to your App Store purchases (MuffinStore) |
| Badge Color | Recolor SpringBoard notification badges (Cowabunga's `.cpbitmap` method) |
| ResSetter | Change display resolution — reverts at every reboot (haoict's method) |
| Supervise | Documented non-TrollStore supervision path (Apple Configurator 2) |
| Tweaks | Per-app dylib / bundle injection — a TrollFools port |
| Saved WiFi | List saved Wi-Fi networks, passwords, QR codes (WiFiList) |
| About Device / About | Diagnostics (writable paths, rootSpawn liveness, per-section info) + credits |
| Home Screen widget | **Kill All** (close apps) / **Clean up** |

## Jailbreak alternatives (not in the app)

These genuinely need a jailbreak, so TrollBox doesn't ship them — if you have a
jailbreak and want them, install an existing, maintained tweak through Sileo /
Zebra instead. (The only jailbreak component TrollBox itself provides is the
optional Ad Blocking service for the local list — see
[Ad Blocking](#ad-blocking--mybloxx-mechanism-your-own-list).)

> On a RootHide jailbreak (Dopamine), most tweaks are distributed as rootful
> packages and a **conversion/patcher step is mandatory** before they load —
> this is normal and handled by the jailbreak's package manager.

- **A "close all" button inside the native App Switcher.** TrollBox already
  frees RAM with the widget's **Kill All** (no jailbreak). If you specifically
  want a button *in* the App Switcher, **CloseAll** (by Ethan Whited,
  package `com.nahtedetihw.closeall`) does exactly that — and it clears the
  switcher **without a respring**, because it runs inside SpringBoard and
  removes each card through SpringBoard's own
  `_deleteAppLayoutsMatchingBundleIdentifier:` (the same call the OS uses when
  you flick a card away, so the apps are really closed, not just hidden).
  Our widget's Kill All has to SIGKILL SpringBoard to clear the cards because it
  runs *outside* it. CloseAll lets you lock individual cards (padlock), keeps an
  exclude list and skips whatever is playing audio. Search for it in your
  package manager.
- **Unprotecting screenshots / screen recording.** iOS exposes no public API to
  disable capture blocking, and it **cannot** be done under TrollStore: it is a
  live, in-memory patch of the render server (`backboardd`), which requires a
  jailbreak (you can't load code into a system daemon or patch the signed,
  read-only dyld shared cache without one — not even with a root helper). This
  was TrollBox's original *ClearShot* idea; we tried a TrollStore CARenderServer
  approach and could not make it work reliably on iOS 15. The jailbreak tweak
  that does it properly is **[Unseen](https://github.com/lessica/unseen)**
  (Lessica / 82Flex, MIT) — install it from its repo if you need this.
- **Skip the screenshot preview thumbnail.** **HideScreenshotPreview** (by
  Netskao) makes a screenshot save straight to Photos with no bottom-left
  thumbnail and no delay — it forces SpringBoard back to the pre-iOS-11 capture
  path (`+shouldUseScreenCapturerForScreenshots` returns NO). Published for iOS
  11–13; it loads on iOS 15 through the RootHide package patcher.
- **A gesture to take a screenshot.** Once Unseen is active, a normal screenshot
  already captures protected apps, so a gesture is pure convenience.
  **SwipeDownScreenshot** (by M) adds one: put **two fingers on the status bar**
  (the clock/battery area) and swipe down. It must start *on the status bar* —
  starting lower does nothing. Tested: it fires inside apps and with Unseen
  active. The *three-finger-swipe* this repo once credited is an **Android**
  LSPosed module ([hxreborn/three-finger-swipe](https://github.com/hxreborn/three-finger-swipe)),
  not an iOS tweak — it only inspired the old ClearShot gesture settings.
- **Dock tweaks (iPad-style floating dock, App Library in dock, recents).**
  **Dock Controller** (by Tomasz Poliszuk, open-source) hooks SpringBoard's dock
  classes to switch the iPhone dock to the iPad floating dock, toggle the
  divider, show the dock in apps and the App Switcher, and add the App Library /
  recent apps. All of it runs inside SpringBoard, so it's jailbreak-only.

## iOS 12 (jailbreak + AppSync)

> Test build, branch `ios12` — pre-release
> [ios12-test](https://github.com/1992Ade/TrollBox/releases/tag/ios12-test).

Devices that stop at iOS 12 (iPhone 5s, 6, 6 Plus…) can't run TrollStore, but
a jailbroken iOS 12 device with **AppSync Unified** accepts TrollBox's own
signature and entitlements — the same rights TrollStore gives on iOS 14+.
This build is **iOS 12 only** and **requires a jailbreak**.

### Jailbreak with Amethyst, then install TrollBox
[Amethyst](https://github.com/staturnzz/amethyst) (staturnzz, MIT) is a
semi-untethered jailbreak for iOS 12.0–13.7: re-run it after every reboot.
1. On your computer, install **[Plume Impactor](https://github.com/khcrysalis/PlumeImpactor/releases)**
   (macOS / Windows / Linux), plug the iPhone in and sideload `Amethyst.ipa`
   with your Apple ID. On the iPhone, trust your Apple ID in
   *Settings → General → Device Management*.
2. Open **Amethyst** → *Jailbreak*. Sileo (or Zebra) appears after the respring.
3. In Sileo, install **Filza** and **AppSync Unified** (add
   `https://cydia.akemi.ai/` for AppSync).
4. Send `TrollBox-<version>-iOS12-Jailbreak-AppSync.ipa` (and, for Ad
   Blocking's local list, the `.deb` below) to the iPhone with AirDrop and
   choose **Filza**. Filza keeps received files in
   `/var/mobile/Documents/Inbox/`.
5. In Filza, open that folder, tap the `.ipa` → **Install** (and the `.deb`
   → **Install**).

**App Store on iOS 12**: Apple retired the sign-in address old iOS uses, so
the App Store loses your account. Install the jailbreak tweak
**[StoreAuthFix](https://computershik73.github.io/repo/apps/ru.computershik.storeauthfix/)**
(computershik, repo `https://computershik73.github.io/repo/`, iOS 8–13) to
sign in again.

**On iOS 12 we switch to Substrate.** A jailbroken iOS 12 device already
loads tweaks through **Cydia Substrate** (or the injector your jailbreak
ships: Substitute, libhooker), so TrollBox's TrollStore injector (TrollFools
method, whose binaries need iOS 14+) is not shipped. The **Tweaks** section
becomes a guide:
- install tweaks from your package manager;
- to load a loose `.dylib`, copy it with its `.plist` filter into
  `/Library/MobileSubstrate/DynamicLibraries`, then respring;
- to choose which apps get which tweaks, use **Choicy** (opa334, free,
  BigBoss) — or **libhooker-configurator** if your jailbreak uses libhooker.

**Other differences from the iOS 14+ build**
- **Kill All**: no widget (WidgetKit is iOS 14+) and no *Close all apps*
  button — on a jailbroken iOS 12 this is the job of **XSwitcher**
  (CUNSTUCK, free, BigBoss, iOS 11–12): swipe down on a card in the app
  switcher → *Kill All*. Reclaim → *Kill All in the app switcher* explains it.
  (CloseAll, cited for iOS 15, doesn't work on iOS 12.)
- **LocSim**: same screen as on iOS 15 (Andromeda's buttons, favourites,
  remembered pin and spoof), rebuilt in UIKit because SwiftUI doesn't exist
  on iOS 12.
- **Ad Blocking — local list**: rootful service package
  [`trollbox-pacd_2.3.0_iphoneos-arm.deb`](https://github.com/1992Ade/TrollBox/releases/download/ios12-test/trollbox-pacd_2.3.0_iphoneos-arm.deb) (installed in `/`), also
  installable from the app.
- **Badge Color**: colour picked with RGB sliders (the system colour picker
  is iOS 14+).
- **Supervise**: restart the device after the toggle (a respring isn't
  enough) — same on iOS 14+.
- No dark mode on iOS 12's system controls; icons are
  [Material Design Icons](https://github.com/Templarian/MaterialDesign)
  (Apache-2.0) because SF Symbols don't exist on iOS 12.

## Sections

### LocSim — Andromeda's LocSim, simplified
Built on the LocSim screen of
[Andromeda](https://github.com/Son3ra1n/Andromeda) (son3ra1n, GPL-3.0), but
**deliberately simplified to one job: spoofing a single fixed location**.
Tap or long-press the map to choose a point (a pin drops); the big button's
blue arrow turns into a **red square** while the spoof runs, tap again to stop
(the pin clears). A **star** opens saved favourites and the **+** saves the
current point (favourites persist in TrollBox's own storage). A running
spoof is remembered: leave LocSim (or TrollBox) and come back, the pin, the
map position and the red square are restored (reset after a reboot, which
ends the simulation). Faking a
*moving route* (joystick, routes, GPX, altitude, auto-stop timer) is a very
specific need that **Andromeda already does well — use
[Andromeda](https://github.com/Son3ra1n/Andromeda) for that**; those screens,
and their AlertKit dependency, were removed here. Built into
`TrollBox.app/Frameworks/LocSimUI.dylib` (iOS 15+, like Andromeda); below
iOS 15 a UIKit replica of the same screen is used (`LSMainViewController`). See `LocSimUI/README.md` for what was kept.

### Ad Blocking — MYbloXX mechanism, your own list
Port of [MYbloXX for iOS](https://github.com/pegakmupyem/myxxdev): a Global
HTTP Proxy profile whose PAC file sinks ad/tracker domains (MYbloXX +
[StevenBlack](https://github.com/StevenBlack/hosts), ~83k domains — ads,
trackers, malware, miners). The decision is made **on the iPhone**; no
server ever sees which sites you visit. Apps that bypass the system proxy
aren't filtered. Requires (spoofed) supervision — toggle in the section.

**What the profile actually stores.** A Global HTTP Proxy profile doesn't
carry the blocklist — it carries the *address* of a **PAC** (Proxy
Auto-Config: a tiny JavaScript that, for each connection, returns "direct"
or "blocked"). iOS re-reads that PAC from its address periodically, so the
list can change under a profile that's already installed, as long as the
address stays the same. Changing the **source** or the **filter** points at
a different address, which does require reinstalling the profile.

**Blocklist source** toggle — **GitHub is the default** (since v2.3):

- **GitHub** *(default, no jailbreak needed)* — the profile points at the
  PAC attached to this repo's `latest` release. iOS reads the PAC **straight
  from GitHub**, whether TrollBox is open or not, so the installed profile
  *depends on this repository staying online*, and the list is only as fresh
  as the last release (rebuilt with a fresh StevenBlack list by every CI
  run). GitHub only sees your IP when iOS fetches the list — never the sites
  you visit, and MYbloXX's server is never contacted.
- **Local** — **needs a jailbreak (iOS 15+) and TrollBox's jailbreak
  service; it can't be turned on without them.** The PAC is served
  from the iPhone on `http://127.0.0.1:47321`, read fresh on every request;
  you keep it current with **Refresh** (below) and can add your own allowed /
  blocked domains, with **no profile reinstall**. iOS only accepts `http(s)`
  PAC URLs (`data:`/`file://` are refused), hence a server:
  - **With a jailbreak (iOS 15+)**: install the **TrollBox Ad Blocking
    service** — *Install the jailbreak service (Sileo / Zebra)* in the
    section hands the `.deb` to your package manager (rootless:
    `trollbox-pacd_<ver>_iphoneos-arm64.deb`; RootHide:
    `…_iphoneos-arm64e.deb`; both also on the release). It's a launchd
    daemon (`KeepAlive`): it runs when TrollBox is closed, is restarted if it
    stops, and starts again by itself when you re-jailbreak after a reboot.
    It serves the list TrollBox refreshed, else the one shipped in the
    package. The status line shows *jailbreak service running*.
  - **Without a jailbreak**: no local mode. Up to v2.2 TrollBox ran the
    server itself, but iOS kills it as soon as you switch apps (tested on
    iOS 15.8.8, even with TrollSpeed's jetsam tricks) and ads come back — so
    that in-app server was removed. Use GitHub.

Refresh (local list) is **manual** — there's no background scheduler (a TrollStore app
can't run reliable background timers on iOS). A refresh every week or two is
plenty; even a months-old list still blocks the overwhelming majority (the
original MYbloXX list worked for years). The section shows the date of the
list currently in use.

Every profile has `ProxyPACFallbackAllowed`: if the list can't be fetched,
the network keeps working (unfiltered) instead of being cut.

In local mode, installing **always tries to refresh** the list from
StevenBlack first; if that fails, TrollBox offers the **built-in list** (with
its build date). It also refuses to install a local profile while the
jailbreak service isn't running. In GitHub mode it checks that the list is
online first.

**Two strength modes** (segmented at the top of the section):

- **Standard** — ads, trackers, crypto-miners, anti-revoke endpoints
  (StevenBlack `master/hosts`).
- **No temptation** — the same, **plus** fake news, gambling, adult content
  and social networks (StevenBlack `alternates/fakenews-gambling-porn-social`).
  This is a **wellbeing aid, not a parental lock**: a config profile has no
  passcode and is removed in Settings in seconds. It works as self-imposed
  friction — making a visit deliberate rather than automatic — not as
  enforcement. For a real lock, use Apple's **Screen Time** content
  restrictions with a Screen Time passcode.

**Facebook/Instagram login always works**: `graph.facebook.com` and
`graph.instagram.com` are kept off the block list and on the PAC's allowlist
in both modes (there is no "block FB" variant, and no iOS-update/OTA payload).

**Allowlist / Blocklist (local mode only).** Add your own domains: the
allowlist is never blocked (un-break a site caught by a filter — a bank, a
payment page); the blocklist is always blocked on top of the chosen mode. A
pre-built GitHub PAC can't carry per-user domains, so these apply in local
mode; reinstall the profile after editing.

The 4 profiles (2 modes × GitHub/local) are generated and **CMS-signed by
CI** and embedded in the app, so they open as profiles from Files (root of
*On My iPhone*) as well as through Safari.

> **Restart required.** Installing or removing the profile only takes
> effect after you **restart the iPhone** — same as MYbloXX. In local mode,
> the jailbreak service comes back by itself once you re-jailbreak.

### Reclaim Memory — cleanup + Clear All
- **Add the widget** (top of the section): the steps to put the Home Screen
  widget (Kill All / Clean up) — iOS doesn't let an app add it itself.
- **Clear All** (also the widget's *Kill All*): kills every app except
  TrollBox (the Ad Blocking jailbreak service is a system daemon, not an
  app — it's never touched), deletes SpringBoard's saved
  app-switcher list (`/var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse`)
  and restarts SpringBoard — so the app switcher comes back **empty**.
  System daemons are never touched.
- **Cleanup**: analytics panics, crash reports, AppleSupport logs, rotated
  system logs, orphaned containers, per-app caches / tmp, safe system and
  daemon caches, and the Files app's **local Recently Deleted** (On My iPhone
  and apps' own folders — found per device, the iCloud Drive trash is left
  alone). Real sizes before and after.

### AppRepack — MuffinStore
Port of [MuffinStore](https://github.com/mineek/muffinstore) (same App Store
request, same `com.apple.itunesstored.private` entitlement). Pick an
installed app or paste an App Store URL, then:

- **Add to purchases** — requests version ID **1** (the oldest possible)
  only so the App Store records the app on your Apple ID. Then open its
  App Store page: the App Store offers the **last version compatible with
  your iOS**, even when the current version needs a newer iOS. This is
  what MuffinStore is mostly used for; no version list needed.
- **Choose a version** — full list from `apis.bilin.eu.org` (one colour;
  Apple decides compatibility at download time).
- **Enter version ID manually** — when the list is empty.
- **Patch an existing IPA** — MinimumOSVersion patcher for a **decrypted**
  `.ipa` you already have. It rewrites the `Info.plist` key and the Mach-O
  `LC_BUILD_VERSION` / `LC_VERSION_MIN_IPHONEOS` minos, then re-zips. Unzipping
  and re-zipping go through the system **libarchive** (no `/usr/bin/zip`, which
  doesn't exist on stock iOS — that's why this never worked before). If the
  app's binary is still FairPlay-encrypted, you get a one-time note: the patch
  is enough to install an **older** build (a downgrade — iOS decrypts it at
  launch with your Apple ID license), but it will **not** make a build meant for
  a newer iOS run here. For that you need a decrypted build from a compatible
  device, and the app may still crash on missing APIs.

### Badge Color — TrollStore only
Recolor SpringBoard notification badges with Cowabunga's method: a
`.cpbitmap` holding a filled circle of the chosen colour, written where
SpringBoard reads the badge background. Pick a colour, a shape/size on the
radius slider, Apply, then respring. *Reset* restores the native red circle.
**Don't lock after respring** sits here too (writes the
`SBDontLockAfterCrash` preference), so the device stays unlocked across the
respring. No jailbreak — the digit itself stays the system white.

### ResSetter — display resolution
The method of haoict's
[ResolutionSetterSwift](https://github.com/haoict/ResolutionSetterSwift)
1.1, reproduced from its binary: write `canvas_width` / `canvas_height`
to `/private/var/tmp/com.haoict.iokit.IOMobileGraphicsFamily/…plist`,
replace `/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist`
with a **symlink** to it, restart `cfprefsd` + `backboardd`. Because
`/var/tmp` is wiped at boot, **a reboot always brings the native resolution
back** — the system file is never written permanently.

TrollBox adds: a ×1.00–×1.50 slider (both axes, ratio kept), the native
resolution measured once and saved (portrait, width < height, per device),
and an **Apply resolution** toggle. While it's ON, opening TrollBox after a
reboot re-applies your resolution — after a **10-second countdown you can
cancel**. OFF restores the native resolution.

### Screenshots of protected apps — not in TrollBox (see Jailbreak alternatives)
This was TrollBox's original *ClearShot* idea: let a normal screenshot capture
apps that block it (banking, auth, messaging). It turns out there is **no way
to do this under TrollStore** — unprotecting capture is a live, in-memory patch
of the render server (`backboardd`), which needs a jailbreak. We tried a
TrollStore CARenderServer approach and couldn't make it work reliably on iOS 15,
so the feature was removed. The jailbreak tweak that does it properly is
**[lessica/unseen](https://github.com/lessica/unseen)** (MIT) — see
[Jailbreak alternatives](#jailbreak-alternatives-not-in-the-app). Neither
approach defeats DRM/FairPlay.

### Supervise
Toggles `IsSupervised` (+ optional `OrganizationName`) in
`CloudConfigurationDetails.plist`. Ad Blocking needs it. **Restart the
device** after turning it on or off: iOS only reads the flag at boot, a
respring isn't enough.

### Tweaks — dylib / bundle injection (TrollFools port)
Inject `.dylib` / `.deb` / `.bundle` into installed (non-Apple) apps with
the engine ported from [TrollFools](https://github.com/Lessica/TrollFools).
Works with TrollStore alone, the TrollFools way: TrollBox ships TrollFools'
tools (`Resources/TweakTools`: coreutils, `ldid`, `ct_bypass`,
`install_name_tool`…, MIT) and **CydiaSubstrate.framework**, writes the
target app's `Frameworks` folder as root and re-signs the executable
(entitlements preserved). Tweaks that link Substrate get it bundled.

### Saved WiFi — WiFiList
Port of WiFiList (EthanArbuckle; TrollStore build from
Mikasa-san/TrollStore-Apps): networks via the MobileWiFi `WiFiManager` API,
password via `WiFiNetworkCopyPassword` (keychain groups `apple` +
`com.apple.preferences`, like WiFiList). Tap a network for its info,
copy the password, QR code (`WIFI:S:…;T:…;P:…;;`) and share. Enterprise
networks can't be shared. **Delete this network** (red, with confirmation)
forgets it — iCloud Keychain may bring it back from your other devices.

### About Device
Battery (private IOPowerSources keys, NiceBattery-style auto-refresh),
device, CPU, RAM, storage, network, and **Diagnostics**: process identity,
writable paths, rootSpawn liveness, per-section info.

### About
App settings — Theme (Auto / Light / Dark), language (en, fr, pt, es, it, de,
zh-Hans, ru), and **Order of sections** (reorder the home-screen tiles) — all
at the same level. Changing the theme or language rebuilds the whole interface
so every screen follows. Plus credits and license.

### Home Screen widget
Medium widget with **Kill All** (close all apps) and **Clean up**. Add it with
a long-press on the Home Screen → **+** → TrollBox. (Small widgets can't
hold two buttons on iOS 14-16.)

## Install on device

### With TrollStore (primary path)

1. Download **TrollBox-<version>.tipa** from the
   [latest release](https://github.com/1992Ade/TrollBox/releases/latest)
   and open it with TrollStore — or, in TrollStore, use **Install from URL**
   with the link to that file (the exact URL is given in the release notes).
2. Open **TrollBox** from the Home Screen. The app self-elevates to root
   in `main()` so every section just works. About Device → Diagnostics
   reports the writable paths and section status if anything misbehaves.
3. For Ad Blocking: tap the tile → **Spoof supervision** → pick a mode
   (Standard / No temptation) and the blocklist source → **Install profile**
   (Safari or Files). The source is **GitHub** without a jailbreak; **Local**
   needs a jailbroken iOS 15+: first tap *Install the jailbreak service
   (Sileo / Zebra)*, then turn Local on.
4. Other sections work out of the box — no install step, no jailbreak. A "close all" button
   inside the App Switcher and screenshot-unprotection need a jailbreak tweak
   installed separately — see [Jailbreak alternatives](#jailbreak-alternatives-not-in-the-app).

### For non-TrollStore users

TrollBox itself needs TrollStore (it uses the `platform-application`
entitlement that only TrollStore grants). But **the Ad Blocking profile it
generates installs on any supervised iPhone**, no TrollStore required.

Each GitHub Release attaches the signed `.mobileconfig` files. Installing
one is the only step: the profile contains the *address* of its blocklist —
the matching `.pac` attached to the same release — and iOS fetches and
re-reads it from there by itself. **These profiles therefore depend on this
GitHub repository staying online**: iOS reads the PAC from the release URL
on a recurring basis, and the list is only as fresh as the latest release
(CI rebuilds it with a current StevenBlack list on every push). This is the
trade-off of the pre-generated profiles — you don't run TrollBox, but you
rely on the repo for the regular list reads, and you can't refresh on
demand the way local mode can. (The "local" profiles that point at
TrollBox's on-device server are only embedded in the app, not published,
since they need the app running to serve the PAC.)
```
TrollBoxAdBlock-Standard-github.mobileconfig       (ads, trackers, miners)
TrollBoxAdBlock-NoTemptation-github.mobileconfig   (+ fake news, gambling, adult, social)
```

Pick the one you want, open it on your iPhone in Safari, install via
Settings → Profile Downloaded. For the install to be accepted the iPhone
must already be supervised, which you do from a Mac:

1. Back up your iPhone — supervising wipes it.
2. Install [Apple Configurator 2](https://apps.apple.com/app/apple-configurator-2/id1037126344)
   (free, Mac App Store).
3. Plug the iPhone into the Mac via USB.
4. Prepare → Manual Configuration → check **Supervise devices**, uncheck
   "Enroll in MDM".
5. Follow the wizard; the iPhone will erase and come back supervised.
6. Download the chosen `.mobileconfig` from the latest release, install
   via Settings.

Free alternatives for supervision: **iMazing Profile Editor** (Mac/Windows),
**cfgutil** (CLI shipped with Apple Configurator 2).

## Prerequisites

- An iPhone running **iOS 14.0 - 16.6.1**
- [TrollStore](https://github.com/opa334/TrollStore) installed on the
  device via the installer that matches the iOS version:

  | iOS version | Installer |
  |---|---|
  | 14.0 - 15.4.1 | [TrollHelper](https://github.com/opa334/TrollStore) |
  | 15.5 - 15.7.x | [TrollMisaka](https://github.com/straight-tamago/TrollMisaka) |
  | 15.8.x - 16.6.1 | [TrollInstallerDark](https://github.com/rockylabs-dev/TrollInstallerDark) |

## Build

### Via GitHub Actions

Every push rebuilds the `.tipa` (app + widget + LocSimUI.dylib — the build
fails if any of them is missing), re-fetches both StevenBlack lists
(standard + no-temptation), re-merges the two PACs, generates and signs the
4 `.mobileconfig` files, and overwrites the rolling `latest` release
(`.tipa`, the 2 `-github` profiles and the 2 PACs). See
`.github/workflows/build.yml`. Local builds need Xcode (for the Swift
parts) plus Theos.

### Local build (optional)

macOS with [Theos](https://theos.dev) + iOS SDK 15.5+ in `$THEOS/sdks`:

```bash
make clean
make package FINALPACKAGE=1
```

## Repo layout

```
TrollBox/               app sources (Objective-C) — one *MainViewController per section
LocSimUI/               Andromeda LocSim (SwiftUI, simplified) + TrollBox glue → LocSimUI.dylib
TrollBoxWidget/         Home Screen widget (SwiftUI, WidgetKit)
MYbloXX/                PACs, profile templates, StevenBlack merge + profile generator
PACDaemon/              trollbox-pacd: local Ad Blocking list as a jailbreak LaunchDaemon (.debs, iOS 15+)
Resources/              icons, bundled killall, TweakTools (TrollFools binaries), translations
docs/                   notes
```

Translations: `Resources/TBLocalizationBundles/<lang>.lproj/TrollBox.strings`.
Most keys are the English UI text itself (missing keys fall back to English).

## Credits

Short list; the in-app **About** screen has the per-project detail.

| Project | Used for |
|---|---|
| [TrollStore](https://github.com/opa334/TrollStore) by opa334 | Platform-application ecosystem |
| [TrollInstallerDark](https://github.com/rockylabs-dev/TrollInstallerDark) by rockylabs-dev | TrollStore installer for iOS 15.8.x |
| [Andromeda / Geranium](https://github.com/Son3ra1n/Andromeda) by Son3ra1n | The LocSim screen (reused as-is, GPL-3.0), Supervise, respring, `setuid(0)` pattern |
| [TrollFools](https://github.com/Lessica/TrollFools) by Lessica | Tweaks injection engine (TFInjector / TFMachO / TFCodesign ports) + bundled tools and CydiaSubstrate (MIT) |
| [ResolutionSetterSwift](https://github.com/haoict/ResolutionSetterSwift) by haoict | ResSetter mechanism (`/var/tmp` + symlink) |
| [NiceBattery](https://github.com/khanhduytran0/NiceBattery) | About Device battery metrics + auto-refresh pattern |
| [MYbloXX for iOS](https://github.com/pegakmupyem/myxxdev) by pegakmupyem | Ad Blocking mechanism + base PACs |
| [StevenBlack/hosts](https://github.com/StevenBlack/hosts) | Fresh blocklists merged into the PACs at build time |
| [Muffinstore](https://github.com/mineek/muffinstore) by mineek | AppRepack mechanism |
| [Cowabunga](https://github.com/leminlimez/Cowabunga) by leminlimez (BadgeChanger by exerhythm) | Badge Color |
| Jaility (haxi0) | `SBDontLockAfterCrash` mechanism migrated into ResSetter |
| WiFiList by EthanArbuckle ([TrollStore build](https://github.com/Mikasa-san/TrollStore-Apps)) | Saved WiFi (WiFiManager API, password, QR code) |
| [YTLite](https://github.com/dayanch96/YTLite), [BHInstagram](https://github.com/BandarHL/BHInstagram), [BHTwitter](https://github.com/BandarHL/BHTwitter) | Example tweak sources referenced in the Tweaks section preamble |
| [Apple Configurator 2](https://apps.apple.com/app/apple-configurator-2/id1037126344) | Documented path for non-TrollStore supervision (free, Mac App Store) |

**Jailbreak alternatives mentioned (not bundled):**

| Project | For |
|---|---|
| [lessica/unseen](https://github.com/lessica/unseen) by Lessica / 82Flex (MIT) | Unprotecting screenshots / screen recording — the jailbreak tweak that does what *ClearShot* couldn't under TrollStore |
| **CloseAll** by Ethan Whited (`com.nahtedetihw.closeall`) | A "close all apps" button inside the native App Switcher — really closes the apps (SpringBoard's own swipe-away path) and clears the switcher without a respring; lockable cards, exclude list, skips Now Playing |
| **SwipeDownScreenshot** by M | Take a screenshot by swiping down with two fingers from the status bar. The *three-finger-swipe* once credited is an Android LSPosed module ([hxreborn/three-finger-swipe](https://github.com/hxreborn/three-finger-swipe)), not iOS |
| **HideScreenshotPreview** by Netskao | Save screenshots straight to Photos with no preview thumbnail and no delay (iOS 11–13; loads on iOS 15 via the RootHide patcher) |
| **Dock Controller** by Tomasz Poliszuk (open-source) | iPad-style floating dock, App Library / recents in the dock, dock in apps and the App Switcher |
| [c22dev/TrollBox](https://github.com/c22dev/TrollBox) | **App icon** (GPL v3, re-used with attribution) |
| [Claude](https://claude.com) by Anthropic | Development assistance — large refactors, port design, documentation. The author drives the architecture and the testing; Claude writes a lot of the ObjC glue. |

## License

**GNU General Public License v3.0** — see [`LICENSE`](./LICENSE).

## Disclaimer

Provided for personal use, research and accessibility. Some features
(screen capture of other apps' protected content, simulated locations,
supervision toggles, binary modification, downloading older or newer app
versions than your iOS normally allows, revealing stored WiFi passwords)
can violate third-party terms of service and, depending on content and
jurisdiction, local law. Use responsibly on devices you own.
