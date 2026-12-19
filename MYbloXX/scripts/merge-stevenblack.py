#!/usr/bin/env python3
"""
merge-stevenblack.py — builds the two TrollBox Ad Blocking PACs (v2.4).

  - MYbloXXOriginal.pac     "MYbloXX"     = the original MYbloXX noFB list,
                                            unchanged (65 KB — the version
                                            known to work on iOS).
  - MYbloXXStevenBlack.pac  "StevenBlack" = the same + StevenBlack
                                            master/hosts, deduplicated.

Why v2.4 changed this: v2.3 shipped 3.1 MB (Standard) and 5.4 MB (No
temptation) PACs — 50 to 80 times the original — and iOS most likely failed
to load them; with ProxyPACFallbackAllowed it then connected DIRECT without
a word, so nothing was blocked.

Deduplication is lossless. MYbloXX's PAC looks a host up twice in
bad_da_host_JSON: as is, and as its base domain (domainpart_RegExp, roughly
the last two labels). An entry whose base domain is listed too can never
change the result, so it is dropped. Only ASCII hosts are deduplicated, so
Python's regex behaves exactly like the PAC's JavaScript one.

Facebook/Instagram login stays allowed in both: graph.facebook.com and
graph.instagram.com are never in the block list (the original noFB list
already leaves them out).

Usage (from the GitHub Actions workflow):

    python3 -I MYbloXX/scripts/merge-stevenblack.py \\
      --pac-template   MYbloXX/PAC/MYbloXXOriginal.pac \\
      --hosts-standard /tmp/sb.hosts \\
      --output-dir     Resources/AdBlock/PAC/
"""
import argparse
import json
import re
import shutil
import sys
from pathlib import Path


FB_ALLOW = ["graph.facebook.com", "graph.instagram.com"]

# Same pattern as the PAC's domainpart_RegExp, with ASCII classes
# (JavaScript's \w is ASCII-only).
DOMAINPART = re.compile(r"^(?:[\w-]+\.)*((?:[\w-]+\.)[a-zA-Z0-9-]{2,24})\.?",
                        re.IGNORECASE | re.ASCII)
ASCII_HOST = re.compile(r"^[a-z0-9._-]+$")

ORIGINAL = "MYbloXXOriginal.pac"
STEVENBLACK = "MYbloXXStevenBlack.pac"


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


def replace_json_block(text, var_name, keys):
    r = extract_json_block(text, var_name)
    if not r:
        return text
    start, end, _ = r
    body = ",".join(json.dumps(k) + ":null" for k in sorted(keys))
    return text[:start] + "{" + body + "}" + text[end:]


def base_domain(host):
    """JS: host.replace(domainpart_RegExp, "$1")."""
    m = DOMAINPART.match(host)
    if not m:
        return host
    return m.group(1) + host[m.end():]


def deduplicate(hosts):
    hosts = set(hosts)
    keep = []
    for h in hosts:
        if ASCII_HOST.match(h):
            b = base_domain(h)
            if b != h and b in hosts:
                continue
        keep.append(h)
    return keep


def build_stevenblack(template_text, fresh_domains):
    r = extract_json_block(template_text, "bad_da_host_JSON")
    if not r or r[2] is None:
        sys.exit("[!] bad_da_host_JSON not found in the template")
    blocked = set(r[2]) | set(fresh_domains)
    blocked -= set(FB_ALLOW)
    kept = deduplicate(blocked)
    print(f"[+] StevenBlack: {len(blocked):,} domains → {len(kept):,} after deduplication")
    text = replace_json_block(template_text, "bad_da_host_JSON", kept)
    return text.replace("// MYbloXX Custom Profile (NoFB)",
                        "// MYbloXX + StevenBlack (TrollBox), Facebook/Instagram login allowed", 1)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pac-template",   required=True, help="MYbloXX/PAC/MYbloXXOriginal.pac")
    ap.add_argument("--hosts-standard", required=False, help="StevenBlack master/hosts (missing/empty → StevenBlack = original)")
    ap.add_argument("--output-dir",     required=True, help="Where to write the PACs")
    args = ap.parse_args()

    tpl = Path(args.pac_template)
    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if not tpl.exists():
        sys.exit(f"[!] template {tpl} missing")
    template_text = tpl.read_text(encoding="utf-8")

    shutil.copyfile(tpl, out_dir / ORIGINAL)
    print(f"[+] {ORIGINAL}: {(out_dir / ORIGINAL).stat().st_size:,} bytes (original, unchanged)")

    sb_path = Path(args.hosts_standard) if args.hosts_standard else None
    if sb_path and sb_path.exists() and sb_path.stat().st_size > 0:
        sb = parse_stevenblack(sb_path)
        print(f"[+] StevenBlack master/hosts: {len(sb):,} domains")
        (out_dir / STEVENBLACK).write_text(build_stevenblack(template_text, sb), encoding="utf-8")
    else:
        # Fetch failed: the asset must still exist, so it equals the original.
        shutil.copyfile(tpl, out_dir / STEVENBLACK)
        print(f"[!] no StevenBlack list — {STEVENBLACK} falls back to the original")
    print(f"[+] {STEVENBLACK}: {(out_dir / STEVENBLACK).stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
