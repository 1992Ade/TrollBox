# Changelog

## v2.2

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
  on roothide).
- **TBProcessUtils.rootSpawn:** drains stdout/stderr with `poll()` before
  `waitpid()` to avoid a deadlock when a child outwrites the pipe buffer;
  tolerates `EINTR`/`EAGAIN` on read.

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
- Noted the mandatory roothide package-patcher step for rootful tweaks.
