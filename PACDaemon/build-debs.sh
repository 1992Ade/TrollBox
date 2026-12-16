#!/bin/bash
# Builds the two jailbreak packages of the local Ad Blocking service:
#   trollbox-pacd_<ver>_iphoneos-arm64.deb   rootless (Dopamine, palera1n…)  → /var/jb/…
#   trollbox-pacd_<ver>_iphoneos-arm64e.deb  RootHide (Dopamine-RootHide…)    → jbroot-relative
#   ios12 flavour (4th arg "ios12"), branch ios12:
#   trollbox-pacd_<ver>_iphoneos-arm.deb     rootful iOS 12 (Amethyst, unc0ver, Chimera…) → /
# Usage: PACDaemon/build-debs.sh <version> <pac-dir> <out-dir> [ios12]
# Needs: xcrun (iphoneos SDK), ldid, dpkg-deb.
set -euo pipefail
VER="$1"; PACS="$2"; OUT="$3"; FLAVOUR="${4:-modern}"
MINOS=15.0
[ "$FLAVOUR" = "ios12" ] && MINOS=12.0
HERE="$(cd "$(dirname "$0")" && pwd)"
LABEL="com.rockylabs.trollbox.pacd"
WORK="$(mktemp -d)"
mkdir -p "$OUT"

xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=$MINOS -O2 \
  -o "$WORK/trollbox-pacd" "$HERE/trollbox-pacd.c"
ldid -S "$WORK/trollbox-pacd"

build() {   # $1 = install prefix inside the package ("" or "/var/jb"), $2 = dpkg arch, $3 = flavour
  local P="$1" ARCH="$2" FLAV="$3" R="$WORK/$3"
  mkdir -p "$R/DEBIAN" "$R$P/usr/libexec" "$R$P/usr/share/trollbox-pacd" "$R$P/Library/LaunchDaemons"
  install -m 755 "$WORK/trollbox-pacd" "$R$P/usr/libexec/trollbox-pacd"
  cp "$PACS"/MYbloXX*.pac "$R$P/usr/share/trollbox-pacd/"
  chmod 644 "$R$P/usr/share/trollbox-pacd/"*.pac
  # RootHide: paths inside jailbreak plists/scripts are jbroot-based, so the
  # same "/usr/libexec/…" string works there; rootless needs the /var/jb prefix.
  local PL="$P/Library/LaunchDaemons/$LABEL.plist"
  cat > "$R$PL" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$P/usr/libexec/trollbox-pacd</string>
    </array>
    <key>UserName</key>
    <string>root</string>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF
  chmod 644 "$R$PL"
  cat > "$R/DEBIAN/control" <<EOF
Package: $LABEL
Name: TrollBox Ad Blocking service
Version: $VER
Architecture: $ARCH
Description: Keeps TrollBox's local Ad Blocking list (127.0.0.1:47321) running permanently as a launchd service, even when TrollBox is closed. iOS $MINOS+, $FLAV.
Maintainer: 1992Ade
Author: 1992Ade
Homepage: https://github.com/1992Ade/TrollBox
Section: Networking
Depends: firmware (>= $MINOS)
EOF
  cat > "$R/DEBIAN/postinst" <<EOF
#!/bin/sh
launchctl unload "$PL" >/dev/null 2>&1 || true
launchctl load -w "$PL" >/dev/null 2>&1 || true
exit 0
EOF
  cat > "$R/DEBIAN/prerm" <<EOF
#!/bin/sh
launchctl unload "$PL" >/dev/null 2>&1 || true
exit 0
EOF
  chmod 755 "$R/DEBIAN/postinst" "$R/DEBIAN/prerm"
  # gzip: Sileo/Zebra refuse lzma/xz data.tar ("bad deb") — same fix as ViPER iOS v1.2.
  dpkg-deb -Zgzip --root-owner-group -b "$R" "$OUT/trollbox-pacd_${VER}_${ARCH}.deb"
}

if [ "$FLAVOUR" = "ios12" ]; then
  build ""        iphoneos-arm    rootful
else
  build "/var/jb" iphoneos-arm64  rootless
  build ""        iphoneos-arm64e RootHide
fi
ls -la "$OUT"
