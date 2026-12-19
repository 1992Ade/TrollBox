#!/usr/bin/env python3
"""
merge-stevenblack.py — builds the two TrollBox Ad Blocking PACs.

  - MYbloXXOriginal.pac     "MYbloXX"     = the original MYbloXX noFB list,
                                            unchanged (65 KB: ~2,300 domains +
                                            ~345 keyword rules).
  - MYbloXXStevenBlack.pac  "StevenBlack" = the StevenBlack master/hosts list
                                            alone, in a small PAC made from
                                            MYbloXX/Templates/stevenblack-pac.js.

Up to v2.3 the StevenBlack lists were merged into the MYbloXX PAC (3–5 MB):
MYbloXX's keyword rules (false positives) and exception list (which lets
ad.doubleclick.net / googleadservices.com through although StevenBlack
blocks them) applied on top. Since v2.4 the StevenBlack level is StevenBlack
only, ~0.9 MB, and no DNS lookup per connection.

Lookup: a host is blocked when it or one of its parent domains is listed, so
an entry whose parent is listed too is dropped (same result, smaller file).
TrollBox's in-app Refresh applies exactly the same rule (ABMainViewController).

Facebook/Instagram login stays allowed: graph.facebook.com and
graph.instagram.com are in the allowlist, which is checked first.

Usage (from the GitHub Actions workflow):

    python3 -I MYbloXX/scripts/merge-stevenblack.py \\
      --pac-template   MYbloXX/PAC/MYbloXXOriginal.pac \\
      --sb-template    MYbloXX/Templates/stevenblack-pac.js \\
      --hosts-standard /tmp/sb.hosts \\
      --output-dir     Resources/AdBlock/PAC/
"""
import argparse
import re
import shutil
import sys
from pathlib import Path


FB_ALLOW = ["graph.facebook.com", "graph.instagram.com"]
ORIGINAL = "MYbloXXOriginal.pac"
STEVENBLACK = "MYbloXXStevenBlack.pac"
HOST_OK = re.compile(r"^[a-z0-9._-]+$")


def parse_stevenblack(path):
    """Return (set of blocked hosts, list date) from a StevenBlack/hosts file."""
    domains, date = set(), "?"
    with open(path, "r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            line = line.strip()
            if line.startswith("# Date:"):
                date = line[len("# Date:"):].strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) < 2 or parts[0] != "0.0.0.0":
                continue
            dom = parts[1].lower().strip().rstrip(".")
            if dom and dom != "0.0.0.0" and "." in dom and HOST_OK.match(dom):
                domains.add(dom)
    return domains, date


def without_covered(hosts):
    """Drop hosts that have a listed parent domain (the PAC walks parents)."""
    hosts = set(hosts)
    keep = []
    for h in hosts:
        labels = h.split(".")
        if any(".".join(labels[i:]) in hosts for i in range(1, len(labels))):
            continue
        keep.append(h)
    return sorted(keep)


def build_stevenblack(template, blocked, allowed, date):
    keep = without_covered(blocked)
    print(f"[+] StevenBlack: {len(blocked):,} hosts → {len(keep):,} after removing covered subdomains")
    out = template
    out = out.replace("__TB_BLOCK__", "|".join(keep))
    out = out.replace("__TB_ALLOW__", "|".join(sorted(set(allowed))))
    out = out.replace("__TB_DATE__", date)
    out = out.replace("__TB_COUNT__", f"{len(keep)}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pac-template",   required=True, help="MYbloXX/PAC/MYbloXXOriginal.pac")
    ap.add_argument("--sb-template",    required=True, help="MYbloXX/Templates/stevenblack-pac.js")
    ap.add_argument("--hosts-standard", required=False, help="StevenBlack master/hosts (missing/empty → StevenBlack = original MYbloXX)")
    ap.add_argument("--output-dir",     required=True, help="Where to write the PACs")
    args = ap.parse_args()

    tpl = Path(args.pac_template)
    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if not tpl.exists():
        sys.exit(f"[!] template {tpl} missing")

    shutil.copyfile(tpl, out_dir / ORIGINAL)
    print(f"[+] {ORIGINAL}: {(out_dir / ORIGINAL).stat().st_size:,} bytes (original, unchanged)")

    sb_path = Path(args.hosts_standard) if args.hosts_standard else None
    if sb_path and sb_path.exists() and sb_path.stat().st_size > 0:
        blocked, date = parse_stevenblack(sb_path)
        print(f"[+] StevenBlack master/hosts ({date}): {len(blocked):,} hosts")
        template = Path(args.sb_template).read_text(encoding="utf-8")
        (out_dir / STEVENBLACK).write_text(build_stevenblack(template, blocked, FB_ALLOW, date),
                                           encoding="utf-8")
    else:
        # Fetch failed: the asset must still exist, so it equals the original.
        shutil.copyfile(tpl, out_dir / STEVENBLACK)
        print(f"[!] no StevenBlack list — {STEVENBLACK} falls back to the original MYbloXX list")
    print(f"[+] {STEVENBLACK}: {(out_dir / STEVENBLACK).stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
