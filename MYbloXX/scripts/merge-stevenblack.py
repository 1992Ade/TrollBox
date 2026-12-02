#!/usr/bin/env python3
"""
merge-stevenblack.py — builds the two TrollBox AdBlock PACs from a single
MYbloXX base template and fresh StevenBlack host lists.

Two profiles (see README / the in-app explanation):
  - MYbloXX.pac     "Standard"       = base template + StevenBlack master/hosts
                                       (ads, trackers, malware, miners)
  - MYbloXXMax.pac  "No temptation"  = base template + StevenBlack
                                       alternates/fakenews-gambling-porn-social
                                       (adds fake news, gambling, adult, social)

Facebook/Instagram login is ALWAYS kept working: graph.facebook.com and
graph.instagram.com are stripped from the block list and added to the PAC's
own good_da_host_JSON allowlist in BOTH profiles. There is no "noFB" variant
any more, and no OTA/tvos payload.

Usage (from the GitHub Actions workflow, after curl-fetching both lists):

    python3 MYbloXX/scripts/merge-stevenblack.py \\
      --pac-template   MYbloXX/PAC/MYbloXX.pac \\
      --hosts-standard /tmp/sb.hosts \\
      --hosts-max      /tmp/sb-max.hosts \\
      --output-dir     Resources/AdBlock/PAC/

Runs with -I so a planted json.py in cwd can't shadow stdlib.
"""
import argparse
import json
import re
import sys
from pathlib import Path


# Facebook/Instagram login SDK endpoints — always allowed so third-party
# app logins keep working, even in the No-temptation profile (which blocks
# facebook.com / instagram.com browsing via the social list, but not login).
FB_ALLOW = ["graph.facebook.com", "graph.instagram.com"]


def parse_stevenblack(path):
    """Return a set of blocked domains from a StevenBlack/hosts file."""
    domains = set()
    with open(path, "r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) < 2 or parts[0] != "0.0.0.0":
                continue
            dom = parts[1].lower().strip()
            if dom and "." in dom and not dom.startswith("#"):
                domains.add(dom)
    return domains


def extract_json_block(text, var_name):
    """Find `var_name={...}` in PAC source, return (start, end, parsed_dict)."""
    m = re.search(re.escape(var_name) + r"=\{", text)
    if not m:
        return None
    start = m.end() - 1
    depth = 0
    for i in range(start, len(text)):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                try:
                    return (start, i + 1, json.loads(text[start:i + 1]))
                except json.JSONDecodeError:
                    return (start, i + 1, None)
    return None


def replace_json_block(text, var_name, new_dict):
    """Serialise new_dict back into var_name={...}; no-op if block absent."""
    r = extract_json_block(text, var_name)
    if not r:
        return text
    start, end, _ = r
    pairs = [f'"{k}":null' for k in sorted(new_dict.keys())]
    return text[:start] + "{" + ",".join(pairs) + "}" + text[end:]


def build_pac(template_text, fresh_domains):
    """Merge fresh_domains into bad_da_host_JSON, keep FB login allowed."""
    # Block list: existing base block list ∪ fresh StevenBlack domains,
    # minus the FB/IG login endpoints.
    r = extract_json_block(template_text, "bad_da_host_JSON")
    blocked = dict(r[2]) if (r and r[2]) else {}
    for d in fresh_domains:
        blocked[d] = None
    for d in FB_ALLOW:
        blocked.pop(d, None)
    text = replace_json_block(template_text, "bad_da_host_JSON", blocked)

    # Allow list: make sure the FB/IG login endpoints are explicitly allowed
    # (good_da_host_JSON returns DIRECT), so a wildcard rule can't catch them.
    ra = extract_json_block(text, "good_da_host_JSON")
    if ra:
        allowed = dict(ra[2]) if ra[2] else {}
        for d in FB_ALLOW:
            allowed[d] = None
        text = replace_json_block(text, "good_da_host_JSON", allowed)
    return text


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pac-template",   required=True, help="Base MYbloXX.pac template")
    ap.add_argument("--hosts-standard", required=True, help="StevenBlack master/hosts")
    ap.add_argument("--hosts-max",      required=False, help="StevenBlack alternates combo hosts")
    ap.add_argument("--output-dir",     required=True, help="Where to write the PACs")
    args = ap.parse_args()

    tpl = Path(args.pac_template)
    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if not tpl.exists():
        print(f"[!] template {tpl} missing", file=sys.stderr)
        sys.exit(1)
    template_text = tpl.read_text(encoding="utf-8")

    # Standard profile.
    std = parse_stevenblack(args.hosts_standard)
    print(f"[+] Standard: {len(std):,} StevenBlack domains")
    (out_dir / "MYbloXX.pac").write_text(build_pac(template_text, std),
                                         encoding="utf-8")
    print(f"[+] MYbloXX.pac: {(out_dir / 'MYbloXX.pac').stat().st_size:,} bytes")

    # No-temptation profile (base + fakenews+gambling+porn+social).
    if args.hosts_max and Path(args.hosts_max).exists():
        mx = parse_stevenblack(args.hosts_max)
        print(f"[+] No-temptation: {len(mx):,} StevenBlack domains")
        (out_dir / "MYbloXXMax.pac").write_text(build_pac(template_text, mx),
                                                encoding="utf-8")
        print(f"[+] MYbloXXMax.pac: {(out_dir / 'MYbloXXMax.pac').stat().st_size:,} bytes")
    else:
        # No max list fetched: fall back to the standard build so the asset
        # still exists (the profile then blocks the same as Standard until
        # the next successful refresh).
        (out_dir / "MYbloXXMax.pac").write_text(build_pac(template_text, std),
                                                encoding="utf-8")
        print("[!] hosts-max missing — MYbloXXMax.pac falls back to Standard")


if __name__ == "__main__":
    main()
