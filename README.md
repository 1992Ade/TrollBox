# TrollBox

> *A single-icon re-bundle of iOS 14-16 TrollStore utilities I use daily.*

**TrollBox** is a re-bundle of various existing TrollStore utilities I find
useful and functional on iOS 14-16 (device of reference: iPhone SE 1st-gen
on iOS 15.8.8). Other similar tools exist, but these are the ones I actually
use; rather than switching between ten apps I put mine under one icon.
Install once, pick what you need from the home grid.

**TrollStore is all you need** for almost everything. A few options need a
**jailbreak** (they modify SpringBoard, which TrollStore alone can't do):
they are grouped under a **"Requires a jailbreak"** banner that shows
whether a jailbreak is active, and stay greyed out otherwise. You choose
your jailbreak; [Dopamine-roothide](https://github.com/roothide/Dopamine-roothide)
(docs: [roothide/Bootstrap](https://github.com/roothide/Bootstrap)) is the
one we cite for TrollStore devices.

**Compatibility**: iOS 14.0 - 16.6.1, any device TrollStore runs on. LocSim's
Andromeda screen needs iOS 15+ (iOS 14 gets the older built-in LocSim).

**Latest release**: [github.com/1992Ade/TrollBox/releases/latest](https://github.com/1992Ade/TrollBox/releases/latest)

## What needs what

| Section | TrollStore only | Jailbreak |
|---|---|---|
| LocSim | ✅ | — |
| Ad Blocking | ✅ | — |
| Reclaim Space (cleanup + Clear All) | ✅ | — |
| AppRepack | ✅ | — |
| SpringBoard Tweaks — Badge Color, Don't Lock, Respring | ✅ | — |
| SpringBoard Tweaks — **Clear All button in the app switcher** | — | ✅ |
| Badge Color — **number colour** (the badge background needs no jailbreak) | — | ✅ |
| ResSetter | ✅ | — |
| **ClearShot** (whole section) | — | ✅ |
| Supervise, Tweaks, Saved WiFi, About Device, About | ✅ | — |
| Home Screen widget (Kill All / Clean up) | ✅ | — |

How TrollBox detects a jailbreak (About Device → Diagnostics → Jailbreak):

- **Installed** — a jbroot exists: roothide's random
  `/var/containers/Bundle/Application/.jbroot-XXXXXXXXXXXXXXXX` (roothide
  never creates `/var/jb`), or `/var/jb` for rootless jailbreaks.
- **Active** — a jailbreak daemon (`jailbreakd`, `hookd`, `bootstrapd`) is
  running, or the jailbreak's systemhook is loaded in TrollBox. After a
  reboot a jailbreak is *installed but not active* until you re-jailbreak.

> Back Tap is not used: it doesn't exist on the iPhone SE 1st-gen and the
> other TrollStore-era devices we target, and on iOS 15 it can't open a URL
> anyway. That's why ClearShot now requires a jailbreak — there is no other
> way to trigger a capture while the protected app is on screen.

## Sections

### LocSim — Andromeda's LocSim
The LocSim screen of [Andromeda](https://github.com/Son3ra1n/Andromeda)
(son3ra1n, GPL-3.0), **reused as-is** — map, floating quick menu (joystick,
timer, altitude, routes, GPX, app profiles, bookmarks, favourites), pop-up
alerts by [AlertKit](https://github.com/sparrowcode/AlertKit). TrollBox only
adds a **recenter button** (zooms on the blue dot) and a **long-press pin**
(drops a pin and simulates there). Built into `TrollBox.app/Frameworks/LocSimUI.dylib`
(iOS 15+, like Andromeda); on iOS 14 the older built-in LocSim is used.
See `LocSimUI/README.md` for exactly what was copied.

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

**Blocklist source** toggle — **Local is the default and the recommended
mode**:

- **Local** *(recommended)* — TrollBox serves the PAC itself on
  `http://127.0.0.1:47321` from a small root process (survives closing
  TrollBox and Clear All), reading the file fresh on every request. You
  keep the list current with **Refresh** (below): it re-downloads StevenBlack,
  rewrites the local PAC, and iOS picks it up on its next read — **no profile
  reinstall**. This is why local stays up to date *regardless of how old the
  app build is*; the bundled list is only a fallback. If a refresh can't
  reach StevenBlack, the last list stays in use (TrollBox says so). The one
  catch: the server **stops at every reboot**, so open TrollBox once after
  restarting (until then the network runs unfiltered). iOS only accepts
  `http(s)` PAC URLs — `data:`/`file://` are refused, hence the server.
- **GitHub** — the profile points at the PAC attached to this repo's
  `latest` release. iOS reads the PAC **straight from GitHub**, so the
  installed profile *depends on this repository staying online*, and the
  list is only as fresh as the last release (rebuilt with a fresh
  StevenBlack list by every CI run). No on-device server, always reachable;
  GitHub only sees your IP when iOS fetches the list, never MYbloXX's server.
  To refresh in this mode you cut a new release (or switch to local).

Refresh is **manual** — there's no background scheduler (a TrollStore app
can't run reliable background timers on iOS). A refresh every week or two is
plenty; even a months-old list still blocks the overwhelming majority (the
original MYbloXX list worked for years). The section shows the date of the
list currently in use.

Every profile has `ProxyPACFallbackAllowed`: if the list can't be fetched,
the network keeps working (unfiltered) instead of being cut — the 2.0.9
"no internet" bug was a PAC URL that pointed at a file never uploaded.

Installing **always tries to refresh** the list from StevenBlack first; if
that fails, TrollBox offers the **built-in list** (with its build date).

The 16 profiles (4 filters × "Block iOS updates" × GitHub/local) are
generated and **CMS-signed by CI** and embedded in the app, so they open as
profiles from Files (root of *On My iPhone*) as well as through Safari.
Filters: **Allow Facebook/Instagram login**, **Block adult content**,
**Block iOS updates** (MYbloXX's tvOS Beta Software Profile payload).

> **Restart required.** Installing or removing the profile only takes
> effect after you **restart the iPhone** — same as MYbloXX. In local mode,
> open TrollBox once after that restart so the list server runs again.

### Reclaim Space — cleanup + Clear All
- **Add the widget** (top of the section): the steps to put the Home Screen
  widget (Kill All / Clean up) — iOS doesn't let an app add it itself.
- **Clear All** (also the widget's *Kill All*): kills every app except
  TrollBox and its local Ad Blocking server, deletes SpringBoard's saved
  app-switcher list (`/var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse`)
  and restarts SpringBoard — so the app switcher comes back **empty**.
  System daemons are never touched.
- **Cleanup**: analytics panics, crash reports, AppleSupport logs, rotated
  system logs, orphaned containers, per-app caches / tmp, safe system and
  daemon caches. Real sizes before and after.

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
- **Patch an existing IPA** (bottom of the section, with the realistic
  success rates) — MinimumOSVersion patcher for an `.ipa` you already have.

### SpringBoard Tweaks
- **Respring** with **Don't lock after respring** right under it —
  TrollStore only.
- **Badge Color** (Cowabunga's BadgeChanger; *Reset* puts the radius slider
  back on the centre, the perfect circle, and the number back to white). The
  badge **background** needs only TrollStore. The **number colour** is drawn
  live by SpringBoard, so it needs a jailbreak: Apply installs a tiny tweak
  (`libBadgeColorHook.dylib`, filter SpringBoard) when you pick a colour
  other than white.
- **Clear All in app switcher** — *requires a jailbreak*. Installed as a
  regular tweak (`<jbroot>/Library/MobileSubstrate/DynamicLibraries/libClearAllHook.dylib`,
  filter SpringBoard). Same sequence as Reclaim's Clear All.
- **Remove all TrollBox tweaks** — do this before updating iOS.

### ResSetter — display resolution
The method of haoict's
[ResolutionSetterSwift](https://github.com/haoict/ResolutionSetterSwift)
1.1, reproduced from its binary: write `canvas_width` / `canvas_height`
to `/private/var/tmp/com.haoict.iokit.IOMobileGraphicsFamily/…plist`,
replace `/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist`
with a **symlink** to it, restart `cfprefsd` + `backboardd`. Because
`/var/tmp` is wiped at boot, **a reboot always brings the native resolution
back** — the system file is never written permanently (that was the
≤ 2.0.9 bug that could force a restore).

TrollBox adds: a ×1.00–×1.50 slider (both axes, ratio kept), the native
resolution measured once and saved (portrait, width < height, per device),
and an **Apply resolution** toggle. While it's ON, opening TrollBox after a
reboot re-applies your resolution — after a **10-second countdown you can
cancel**. OFF restores the native resolution.

### ClearShot — *requires a jailbreak*
Screenshots / recordings of apps that use the "forbidden screenshot"
protection (banking, auth, messaging). One tweak, `libClearShotHook.dylib`
(filter UIKit), installed when you turn on either feature below and removed
when both are off. Section order:

1. **Test capture** — asks SpringBoard to capture (with a flash) and shows
   whether the tweak is loaded in SpringBoard and when the last swipe
   capture happened. Greyed out until the tweak is installed.
2. **Bypass screenshot protection** (experimental, ON once activated) —
   inside apps, clears the content-protection flag so the normal
   Power + Home screenshot and screen recording capture the content again.
   Apps that protect content another way aren't affected.
3. **N-finger swipe capture** + its settings, modelled on
   [three-finger-swipe](https://github.com/hxreborn/three-finger-swipe)
   (fingers, direction, distance, edge exclusion, finger landing window,
   cooldown).
4. **Control Center modules** (Capture + Record), *Respring*, *Don't lock
   after respring*. The tweak also loads the modules itself, so a separate
   loader such as CCSupport is only needed if they still don't appear.
5. **Video recording** settings (FPS, resolution, audio, H.264/HEVC).

### Supervise
Toggles `IsSupervised` (+ optional `OrganizationName`) in
`CloudConfigurationDetails.plist`. Ad Blocking needs it.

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
writable paths, rootSpawn liveness, jailbreak detection, per-section info.

### About
Theme (Auto / Light / Dark) and language (en, fr, pt, es, it, de, zh-Hans,
ru) — changing either rebuilds the whole interface so every screen follows.
Credits and license.

### Home Screen widget
Medium widget with **Kill All** (= Clear All) and **Clean up**. Add it with
a long-press on the Home Screen → **+** → TrollBox. (Small widgets can't
hold two buttons on iOS 14-16.)

## Install on device

### With TrollStore (primary path)

1. Download **TrollBox.tipa** from the
   [latest release](https://github.com/1992Ade/TrollBox/releases/latest/download/TrollBox.tipa).
   In TrollStore, open **Install from URL** and paste:
   ```
   https://github.com/1992Ade/TrollBox/releases/latest/download/TrollBox.tipa
   ```
2. Open **TrollBox** from the Home Screen. The app self-elevates to root
   in `main()` so every section just works — if you see `euid=501` in
   About Device → Diagnostics, something went wrong at `setuid(0)` and the
   diagnostics report will say which path is unwritable.
3. For Ad Blocking: tap the tile → **Spoof supervision** → pick filters
   and the blocklist source → **Install profile** (Safari or Files).
4. For ClearShot / Clear All in the app switcher: jailbreak first (see
   above), then use the toggles in those sections and respring.
5. Other sections work out of the box — no install step.

### For non-TrollStore users

TrollBox itself needs TrollStore (it uses the `platform-application`
entitlement that only TrollStore grants). But **the Ad Blocking profile it
generates installs on any supervised iPhone**, no TrollStore required.
Two paths:

**Option (a) — Download pre-generated mobileconfigs (easier)**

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
TrollBoxAdBlock-Standard-github.mobileconfig
TrollBoxAdBlock-noFB-github.mobileconfig
TrollBoxAdBlock-noXXX-github.mobileconfig
TrollBoxAdBlock-noFBnoXXX-github.mobileconfig
TrollBoxAdBlock-<same>-noOTA-github.mobileconfig   (also blocks iOS updates)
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

**Option (b) — Side-load TrollBox via SideStore, use the app to generate**

If you want to customise filters beyond the 8 pre-generated combos
without re-downloading each time:

1. Install [SideStore](https://sidestore.io) on the iPhone (no Mac
   required; re-sign runs every 7 days via a free Apple developer account).
2. Install the TrollBox `.ipa` from the latest release via SideStore.
3. Caveat: SideStore strips several entitlements
   (`platform-application`, `managedconfiguration.profiled-access`,
   `persona-mgmt`). `setuid(0)` fails there, so `euid` stays 501 and most
   root-owned paths are unwritable. Per section:
   - ✅ About Device, LocSim, Badge Color, Saved WiFi work
   - ❌ ClearShot, ResSetter persistence, AppRepack, Tweaks native-hook
     install won't work
   - ⚠️ Ad Blocking can **generate** the mobileconfig but not install it
     silently — the app shares it via the share sheet, you install via
     Settings → Profile Downloaded
4. You still need to supervise via Apple Configurator 2 (same procedure
   as option (a)).

Options (a) and (b) are not exclusive. **Option (a) is enough for 95% of
users.**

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
fails if any of them is missing), re-fetches StevenBlack, re-merges the
PACs, generates and signs the 16 `.mobileconfig` files, and overwrites the
rolling `latest` release (`.tipa`, the 8 `-github` profiles and the 4
PACs). See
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
LocSimUI/               Andromeda LocSim (SwiftUI) + AlertKit + TrollBox glue → LocSimUI.dylib
TrollBoxWidget/         Home Screen widget (SwiftUI, WidgetKit)
HookDylib/              jailbreak tweaks: libClearShotHook, libClearAllHook, libBadgeColorHook
ClearShotModule/        Control Center "Capture" module (jailbreak)
ClearShotRecordModule/  Control Center "Record" module (jailbreak)
MYbloXX/                PACs, profile templates, StevenBlack merge + profile generator
Resources/              icons, bundled killall, TweakTools (TrollFools binaries), translations
docs/                   notes
```

Translations: `Resources/TBLocalizationBundles/<lang>.lproj/TrollBox.strings`.
Since 2.1.0 most keys are the English UI text itself (missing keys fall
back to English).

## Credits

Short list; the in-app **About** screen has the per-project detail.

| Project | Used for |
|---|---|
| [TrollStore](https://github.com/opa334/TrollStore) by opa334 | Platform-application ecosystem |
| [TrollInstallerDark](https://github.com/rockylabs-dev/TrollInstallerDark) by rockylabs-dev | TrollStore installer for iOS 15.8.x |
| [Andromeda / Geranium](https://github.com/Son3ra1n/Andromeda) by Son3ra1n | The LocSim screen (reused as-is, GPL-3.0), Supervise, respring, `setuid(0)` pattern |
| [AlertKit](https://github.com/sparrowcode/AlertKit) by Ivan Vorobei / sparrowcode | LocSim pop-up alerts (MIT) |
| [TrollFools](https://github.com/Lessica/TrollFools) by Lessica | Tweaks injection engine (TFInjector / TFMachO / TFCodesign ports) + bundled tools and CydiaSubstrate (MIT) |
| [ResolutionSetterSwift](https://github.com/haoict/ResolutionSetterSwift) by haoict | ResSetter mechanism (`/var/tmp` + symlink) |
| [NiceBattery](https://github.com/khanhduytran0/NiceBattery) | About Device battery metrics + auto-refresh pattern |
| [MYbloXX for iOS](https://github.com/pegakmupyem/myxxdev) by pegakmupyem | Ad Blocking mechanism + base PACs |
| [StevenBlack/hosts](https://github.com/StevenBlack/hosts) | Fresh blocklists merged into the PACs at build time |
| [Muffinstore](https://github.com/mineek/muffinstore) by mineek | AppRepack mechanism |
| [Cowabunga](https://github.com/leminlimez/Cowabunga) by leminlimez (BadgeChanger by exerhythm) | Badge Color |
| Jaility (haxi0) | `SBDontLockAfterCrash` mechanism migrated into ResSetter |
| WiFiList by EthanArbuckle ([TrollStore build](https://github.com/Mikasa-san/TrollStore-Apps)) | Saved WiFi (WiFiManager API, password, QR code) |
| [Dopamine-roothide](https://github.com/roothide/Dopamine-roothide) / [roothide Bootstrap](https://github.com/roothide/Bootstrap) | The jailbreak cited for jailbreak-only options |
| [three-finger-swipe](https://github.com/hxreborn/three-finger-swipe) by hxreborn | Model for ClearShot's swipe settings |
| [YTLite](https://github.com/dayanch96/YTLite), [BHInstagram](https://github.com/BandarHL/BHInstagram), [BHTwitter](https://github.com/BandarHL/BHTwitter) | Example tweak sources referenced in the Tweaks section preamble |
| [Apple Configurator 2](https://apps.apple.com/app/apple-configurator-2/id1037126344) | Documented path for non-TrollStore supervision (free, Mac App Store) |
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
