#!/usr/bin/env python3
"""
Generate the TrollBox Ad Blocking mobileconfigs.

Mirrors the MYbloXX layout verified to install on iOS 15.8.8:
  - ONE Global HTTP Proxy payload (no mixed tvOS-OTA by default).
  - ProxyPACURL points to an https:// URL — iOS 14+ rejects data: URLs
    for ProxyPACURL. Hosting the PAC on our own GitHub release asset
    means we don't depend on MYbloXX's github.io either.
  - PayloadScope = System (missing from earlier builds, crucial for
    system-wide proxy).

The script also emits the -noOTA variants that bundle a tvOS-beta
profile payload (identical to MYbloXX's own) alongside the proxy.
"""
import argparse
import plistlib
import uuid
from pathlib import Path


# GitHub release asset naming. The build.yml workflow uploads the 4
# merged PACs as release assets of each release named "latest".
PAC_URL_BASE = "https://github.com/1992Ade/TrollBox/releases/latest/download"

PAC_MAP = {
    "Standard":  "MYbloXX.pac",
    "noFB":      "MYbloXXnoFB.pac",
    "noXXX":     "MYbloXXnoXXX.pac",
    "noFBnoXXX": "MYbloXXnoFBnoXXX.pac",
}


def load_template(path):
    with open(path, "rb") as fh:
        return plistlib.load(fh)


def build_mobileconfig(proxy_tpl, tvos_tpl, pac_url, label):
    proxy = dict(proxy_tpl)
    proxy["ProxyPACURL"] = pac_url
    proxy["PayloadUUID"] = str(uuid.uuid4())

    content = [proxy]
    if tvos_tpl:
        tvos = dict(tvos_tpl)
        tvos["PayloadUUID"] = str(uuid.uuid4())
        content.append(tvos)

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
    tvos_tpl  = load_template(tpl_dir / "tvos-beta-payload.plist")

    for label, pac_name in PAC_MAP.items():
        pac_url = f"{PAC_URL_BASE}/{pac_name}"
        for ota_suffix, tvos in [("", None), ("-noOTA", tvos_tpl)]:
            cfg = build_mobileconfig(proxy_tpl, tvos, pac_url,
                                     label + (ota_suffix.replace("-", " ") if ota_suffix else ""))
            name = f"TrollBoxAdBlock-{label}{ota_suffix}.mobileconfig"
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
