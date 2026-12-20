# Changelog

## v2.4

### Ad Blocking — a PAC iOS can load, StevenBlack done right
- **Why nothing was blocked in v2.3**: the PACs were 3.1 MB (Standard) and
  5.4 MB (No temptation) — StevenBlack merged into the MYbloXX PAC, 50 to 80
  times the original MYbloXX list (65 KB), which works fine. iOS most likely
  couldn't load them, and with `ProxyPACFallbackAllowed` it then connected
  direct without a word — same result with the GitHub and the local source.
- **Two levels**, with an explanation in the app to help choosing:
  - **MYbloXX** — the original MYbloXX "noFB" list, byte for byte
    (Facebook/Instagram login allowed): ~2,300 domains + ~300 keyword rules
    (`*ads*`, `*banner*`…). Catches unlisted ad servers too, but can block a
    legitimate site whose address contains a keyword (false positives).
  - **StevenBlack** *(recommended)* — StevenBlack's `master/hosts` **alone**,
    in a small PAC of TrollBox's own (`MYbloXX/Templates/stevenblack-pac.js`):
    a host is blocked when it or a parent domain is listed — no keyword
    rules, no MYbloXX exceptions (so `ad.doubleclick.net` and
    `googleadservices.com` are blocked, as StevenBlack wants), no DNS lookup
    per connection. Subdomains covered by a listed parent are left out:
    ~0.9 MB for ~49,000 entries, checked to block exactly StevenBlack's
    ~92,000 hosts (0 differences on 275,929 URLs). Almost no false positives.
  - "No temptation" is gone (its 5.4 MB list was the biggest).
  - New file names, `MYbloXXOriginal.pac` / `MYbloXXStevenBlack.pac`; the
    v2.3 refreshed lists are deleted at launch. Reinstall the profile.
- **Refresh builds the pure StevenBlack PAC in the app** — same template and
  rule as CI, plus your own lists. If the download fails, the built-in list
  is used, still with your own lists.
- **Built-in list dates** shown under each level (MYbloXX: the original's
  date; StevenBlack: the date of the list fetched by the build).
- **Local, StevenBlack: "Download the latest list" switch** — on: the latest
  StevenBlack list, downloaded at install and with Refresh; off: the list
  built into this version (no download). Switching rebuilds the local list
  right away, no reinstall. The Maintenance section (this switch, Refresh)
  only shows in local mode with the StevenBlack level.
- **Jailbreak service version**: the service now reports its revision and
  version (`/ping` → `trollbox-pacd rev=2 v=2.4.0`). TrollBox shows it, and
  flags an outdated service (v2.3 or older doesn't know the v2.4 list names,
  so a local profile would block nothing): status line, service row, a
  warning before installing a local profile, and in Test the list.
  Writing the local list now reports a failure instead of ignoring it.
- **"Test the list"** (Profile section): fetches the PAC from the profile's
  address (local service or GitHub), runs it with JavaScriptCore and shows
  its size, load time and the verdict for a few hosts (doubleclick.net
  blocked, google.com / Facebook login not blocked).
- **GitHub URL**: profiles point at the asset by its tag,
  `…/releases/download/latest/<file>`, instead of
  `…/releases/latest/download/<file>` (which first looked up the release
  flagged "Latest", then redirected).
- **GitHub profiles have no direct fallback any more**, like the original
  MYbloXX profile: if iOS can't load the list, it shows (no network) instead
  of silently blocking nothing. The local profiles keep it.
- **No restart to install** (tested on device): installing the profile takes
  effect right away, and installing another one (other level or source)
  replaces it. Only removing the profile needs a restart. Texts updated.
- **Safari install loads the first time**: the small server handing the
  profile to Safari handled one connection at a time with a blocking read;
  Safari's speculative first connection (which sends nothing) stalled it, so
  the page only loaded on the second try. Each connection is now handled on
  its own with a 5 s timeout, and TrollBox holds a background task while the
  server is up (60 s).
- **Allowlist fixed**: MYbloXX ships its allowlist switched off
  (`good_da_host_exact_flag=!1`) and checks it after its keyword rules, so
  allowed domains were never actually allowed. It is now checked first, in
  both levels.
- **Local list still needs the jailbreak service** (iOS 15+): a server run by
  TrollBox itself was re-tested with the small lists — iOS stops it as soon
  as TrollBox leaves the foreground, so nothing is blocked while browsing.
- **Screen reorganised**: Status → Filtering level → Blocklist source →
  Allowlist / Blocklist (only shown when Local is on) → Profile →
  Maintenance → Supervision (last). Turning supervision on or off now says
  that the iPhone must be restarted to apply it (as in the Supervise
  section), and the supervision status line updates right away (the wrong
  section was being refreshed).
- **CI**: only `main` updates the rolling `latest` release, and it is updated
  **in place** (tag moved, assets replaced one by one) instead of deleted and
  recreated — the PAC addresses never disappear for minutes.

## v2.3

### iOS 14 — same LocSim screen as iOS 15, no more crash at launch
- LocSim's Andromeda screen (`LocSimUI.dylib`) is now built for iOS 14 too:
  its only iOS 15 APIs (`Color.indigo`, `LinearGradient(colors:)`) are
  replaced by their iOS 14 equivalents. iOS 14 gets the same buttons,
  favourites and remembered pin / spoof as iOS 15 (it used to get the old
  built-in screen).
- The Home grid (LocSim / Saved WiFi tiles) and App Repack used
  `systemMintColor` / `systemCyanColor`, which only exist on iOS 15: on
  iOS 14 the app could crash. Same colours, iOS 14-safe.

### Supervise — restart the device
- The section and its alert now say it: iOS only reads the supervision flag
  at boot, so the device has to be **restarted** (a respring isn't enough —
  tested on iOS 12 and 15). The *Respring now* button is gone.

### iOS 12+ (jailbreak + AppSync)
- The iOS 12+ version moved to its own repository:
  [Versions for iOS 12+ (Jailbreak + AppSync)](https://github.com/1992Ade/Versions_for_iOS12_Jailbreak_and_AppSync).

### Badge Color — Cowabunga's shape method, over the whole slider
- Back to Cowabunga's `circle(radius:)`: the slider value is the size of the
  drawn ellipse, which SpringBoard stretches — the only method that gives a
  real square→circle gradient on the Home Screen (the fixed-size rounded
  rect used since 2.1.x only gave square OR circle).
- Tested on device: only Cowabunga's 12…24 range changes the badge (below
  12 every value gives the same shape; 24 = round, Cowabunga's default).
  Cowabunga's preview spread square→circle over 0…24, so its left half
  showed shapes the badge never takes. Our slider, 1 (square) → 12 (circle)
  end to end, maps onto draw sizes 13 → 24 and the preview follows that
  range. Saved values above 12 are read as 12.

### LocSim — last pin remembered, bigger buttons
- The last pin is kept (even with no spoof running, and across reboots) and
  restored with the map centred on it. Stopping the spoof no longer removes
  the pin; a new **pin-slash** button above the recenter-on-pin button
  removes it (shown only when a pin is set and no spoof runs).
- The running-spoof state is still remembered as before.
- The blue real-location button is now the size of the green play button
  (60 pt); the other buttons go from 44 to 52 pt (they were easy to miss).

### Ad Blocking — GitHub by default, local list through a jailbreak service
- Tested on iOS 15.8.8: in pure TrollStore the local list server is a child
  of TrollBox and iOS kills it as soon as you switch to another app (even
  with TrollSpeed's full jetsam sequence) — ads come back. No TrollStore way
  around it: only launchd can keep a process alive on its own.
- **GitHub is now the default source** (only for users who never picked one).
- **Local now requires the jailbreak service** (iOS 15+): the in-app
  server is removed (no `--pac-server` mode, no restart at launch /
  foreground). Turning Local on checks that the service answers, otherwise
  explains why and offers to install it; on iOS 14 the toggle is disabled.
  If GitHub is unreachable at install time, the local fallback is only
  offered when the service runs.
  New row **Install the jailbreak service (Sileo / Zebra)**: hands the
  embedded `.deb` to the package manager (rootless or RootHide, picked in a
  menu), like ViPER Player does for its tweak. Greyed out on iOS 14.
- New package **trollbox-pacd** (`PACDaemon/`): a small C LaunchDaemon
  (`KeepAlive`, root, 127.0.0.1:47321 only) serving the list TrollBox
  refreshed (`/var/mobile/Documents/AdBlockPACs`), else the list shipped in
  the package. Built by CI as `trollbox-pacd_<ver>_iphoneos-arm64.deb`
  (rootless, `/var/jb`) and `…_iphoneos-arm64e.deb` (RootHide, jbroot
  paths); embedded in the app and attached to the release. gzip-compressed:
  Sileo/Zebra reject lzma/xz data (same lesson as ViPER iOS).
- Status line: *jailbreak service running* / *local list inactive (service
  not running)*; the service row shows *installed and running*. Source and
  profile footers rewritten, all 8 languages.
- Service detection fixed: TrollBox read the `/ping` answer with a single
  `recv()`, which could return only the HTTP headers (the service sent the
  body in a second write) → "service not running" by mistake, blocking the
  local toggle and the profile install. TrollBox now reads until the
  connection closes and retries 3 times; the service sends `/ping` in one
  write with a `Server: trollbox-pacd` header; and the "service required"
  alert offers **Service is installed — continue**, so a wrong detection
  never blocks the profile.
- About and README: "no jailbreak required" corrected — everything is
  TrollStore except the optional local list of Ad Blocking (jailbreak,
  iOS 15+).


### Patch IPA (AppRepack) — now actually works under TrollStore
- (Un)zip now goes through the system **libarchive** instead of `/usr/bin/zip`
  and `/usr/bin/unzip`, which don't exist on stock iOS — the reason Patch IPA
  never worked as shipped.
- When the IPA's binary is still FairPlay-encrypted, a clear non-fatal note
  explains that the patch installs an **older** build (a downgrade — iOS
  decrypts it at launch with your Apple ID license) but won't make an app built
  for a newer iOS run on an older one.
- Hardened the Mach-O slice / load-command bounds against malformed IPAs.

### Tweaks engine audit (TrollFools port)
- **TFMachO:** new load commands are now bounded by the first *section* file
  offset, not the first segment (which skipped `__TEXT` and over-estimated the
  header padding, risking `__text` corruption on binaries with a full header).
- **TFInjector:** `reinjectAllIfNeeded` no longer deletes its own persisted
  source, so an injection survives *repeated* app updates (it previously
  self-destructed after the first repair). Eject is guarded against a missing
  `CFBundleExecutable`. `uicache` is only run where it actually exists
  (`/var/jb/usr/bin/uicache` first — the old `/usr/bin/uicache` was a no-op even
  on RootHide).
- **TBProcessUtils.rootSpawn:** drains stdout/stderr with `poll()` before
  `waitpid()` to avoid a deadlock when a child outwrites the pipe buffer;
  tolerates `EINTR`/`EAGAIN` on read.

### Ad Blocking — local list server no longer dies
- The on-device PAC server was spawned outside launchd, so iOS put it in the
  lowest memory band and killed it first under pressure (opening LocSim's map
  on a 2 GB device was enough). It now raises itself to the critical jetsam
  band, drops its memory limits, opts out of RunningBoard management and
  freezing, and is spawned in its own process group — the exact sequence
  TrollSpeed uses for its HUD (it runs as root).
- Each connection is served concurrently with a 2 s timeout: an idle
  connection (Safari preconnect) can no longer stall `/ping`, which made the
  screen report "server stopped" while it was running.
- TrollBox also restarts the server every time it returns to the foreground,
  not only on a cold launch.

### LocSim — state kept when leaving the screen
- The spoof kept running but the screen forgot it. The running point is now
  saved: reopening LocSim restores the pin, recenters the map on it and shows
  the red stop button. A state saved before the last reboot is discarded.

### Reclaim Memory — Files app trash
- New target **Files – Recently Deleted**: the local `.Trash` of *On My
  iPhone* (app group `group.com.apple.FileProvider.LocalStorage`, located at
  run time) and each installed app's `Documents/.Trash`. The iCloud Drive
  trash is not touched (server-managed).

### Other fixes
- Reclaim Memory and the Ad Blocking cache clear now use the bundled `rm` first
  (stock iOS has no `/bin/rm`), with `/bin/rm` only as a jailbreak fallback.
- **About:** removed the hard-coded 80 pt gap above the first row.
- **Translation completed across the app** (all 7 languages):
  - *Reclaim Memory*: each target's description, the green "Reclaim <size>"
    button and the confirm / done pop-ups.
  - *About*: intro, sections list, credits, license and disclaimer.
  - *LocSim* (Andromeda screen): favourites sheet, alerts, map pin — the
    LocSimUI dylib now resolves its strings through TrollBox's TBL10n.
  - *Ad Blocking*: the Files install guide, profile-removal fallbacks, and the
    level / allowlist / blocklist texts that only existed in French.
  - *About Device* (battery state, adapter, uptime, network), *AppRepack*
    (iTunes lookup, Patch IPA dialog and FairPlay note), *Badge Color*,
    *ResSetter* errors, *Supervise* status, *Tweaks* (Eject, headers, injected
    count with proper plural), *Saved WiFi* status, Home settings, Siri
    shortcut names.
  - User-facing error messages from the IPA patcher and the Tweaks engine
    (two of them were hard-coded in French).
  - The diagnostic report stays in English on purpose (it is meant to be
    pasted into bug reports).

### README — jailbreak alternatives
- **CloseAll** (Ethan Whited, `com.nahtedetihw.closeall`) is the reference for
  the in-switcher "close all" button — verified to really close the apps
  (SpringBoard's own swipe-away call) and to clear the switcher without a
  respring.
- Added **SwipeDownScreenshot** (swipe down with two fingers *from the status
  bar*), **HideScreenshotPreview** (Netskao), and **Dock Controller** (Tomasz
  Poliszuk).
- Noted the mandatory RootHide package-patcher step for rootful tweaks.
