#!/usr/bin/env python3
"""
Generate the TrollBox Ad Blocking mobileconfigs.

Mirrors the MYbloXX layout verified to install on iOS 15.8.8:
  - ONE Global HTTP Proxy payload.
  - ProxyPACURL must be http(s) — iOS rejects data: and file:// URLs
    at install time ("invalid value"). We point at TrollBox's own list:
    the GitHub release asset or the on-device local server. Never at
    MYbloXX's github.io.
  - v2.4: no ProxyPACFallbackAllowed (like the original MYbloXX profile):
    with it, iOS connected directly and nothing was blocked.
  - PayloadScope = System (missing from earlier builds, crucial for
    system-wide proxy).

Three levels, no OTA/tvos payload (FB/IG login is always allowed inside the
PAC itself). 3 PACs × 2 sources = 6 mobileconfigs.
"""
import argparse
import plistlib
import uuid
from pathlib import Path


# Where iOS fetches the blocklist (PAC) from. Two sources, chosen in the
# app with the "Blocklist source" toggle:
#   github — the 3 PACs uploaded as assets of the rolling release by
#            build.yml. v2.4: /releases/download/<tag "latest">/<file> is the
#            asset itself; the old /releases/latest/download/<file> first
#            looked up "the release flagged Latest" and redirected there.
#   local  — the jailbreak service trollbox-pacd on the device (127.0.0.1). Must match
#            kABLocalPACPort in TrollBox/TBPACServer.h.
PAC_SOURCES = {
    "github": "https://github.com/1992Ade/TrollBox/releases/download/latest",
    "local":  "http://127.0.0.1:47321",
}

# The two levels (v2.4). "MYbloXX" = the original MYbloXX list (FB/IG login
# allowed); "StevenBlack" = StevenBlack master/hosts alone (pure PAC).
# Names must match pickedPACBaseName / pickedFlavor in ABMainViewController.m.
PAC_MAP = {
    "MYbloXX":      "MYbloXXOriginal.pac",
    "StevenBlack":  "MYbloXXStevenBlack.pac",
    "NoTemptation": "MYbloXXNoTemptation.pac",
}


def load_template(path):
    with open(path, "rb") as fh:
        return plistlib.load(fh)


def build_mobileconfig(proxy_tpl, pac_url, label, source):
    proxy = dict(proxy_tpl)
    proxy["ProxyPACURL"] = pac_url
    proxy.pop("ProxyPACFallbackAllowed", None)
    proxy["PayloadUUID"] = str(uuid.uuid4())

    content = [proxy]

    return {
        "PayloadContent":           content,
        "PayloadDescription":       "Blocks ads and trackers system-wide.",
        "PayloadDisplayName":       f"TrollBox Ad Blocking ({label})",
        "PayloadIdentifier":        "com.rockylabs.trollbox.adblock",
        "PayloadOrganization":      "TrollBox",
        "PayloadRemovalDisallowed": False,
        "PayloadScope":             "System",
        "PayloadType":              "Configuration",
        "PayloadUUID":              str(uuid.uuid4()),
        "PayloadVersion":           1,
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pac-dir",    required=True, help="Directory with merged PACs")
    ap.add_argument("--templates",  required=True, help="MYbloXX/Templates/ path")
    ap.add_argument("--output-dir", required=True)
    args = ap.parse_args()

    tpl_dir = Path(args.templates)
    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    proxy_tpl = load_template(tpl_dir / "proxy-payload.plist")

    for source, base in PAC_SOURCES.items():
      for label, pac_name in PAC_MAP.items():
        pac_url = f"{base}/{pac_name}"
        cfg = build_mobileconfig(proxy_tpl, pac_url, f"{label}, {source}", source)
        name = f"TrollBoxAdBlock-{label}-{source}.mobileconfig"
        dst  = out_dir / name
        raw = plistlib.dumps(cfg, fmt=plistlib.FMT_XML)
        # Apple's canonical preamble uses double quotes. plistlib
        # emits single quotes, which iOS QuickLook occasionally
        # classifies as text/xml instead of a config profile.
        raw = raw.replace(
            b"<?xml version='1.0' encoding='UTF-8'?>",
            b'<?xml version="1.0" encoding="UTF-8"?>',
            1,
        )
        dst.write_bytes(raw)
        print(f"[+] {name}: {dst.stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
