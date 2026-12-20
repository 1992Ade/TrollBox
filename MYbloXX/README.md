# MYbloXX — ad-blocking PACs and mobileconfig templates

This folder holds the ad-blocking assets TrollBox ships with. The **Ad
Blocking** section in the app reads them to build the user's chosen
`.mobileconfig` on-device.

## Credits & upstream

The PAC filter format and base blocklist come from **[MYbloXX for iOS](https://github.com/pegakmupyem/myxxdev)**
by pegakmupyem. `PAC/MYbloXXOriginal.pac` is that project's
`MYbloXX/MYbloXXnoFB.pac`, byte for byte (Facebook/Instagram login allowed).
The StevenBlack level is **[StevenBlack/hosts](https://github.com/StevenBlack/hosts)**
`master/hosts` alone, fetched at build time.

## Contents

```
PAC/
  MYbloXXOriginal.pac          The original MYbloXX noFB list (65 KB). Shipped
                               unchanged as the "MYbloXX" level. (StevenBlack
                               and No temptation are built by CI.)

Templates/                   ← mobileconfig payload skeletons
  proxy-payload.plist          Global HTTP Proxy payload (ProxyPACURL filled
                               by the generator; no direct fallback)
  stevenblack-pac.js           Template of the pure StevenBlack PAC (CI and
                               TrollBox's Refresh fill in the lists)
  tvos-beta-payload.plist      Legacy "block iOS updates" payload — no longer
                               used by the generator (kept for reference)

scripts/
  merge-stevenblack.py         Builds MYbloXXOriginal.pac (copy) and
                               MYbloXXStevenBlack.pac / MYbloXXNoTemptation.pac
                               (StevenBlack lists alone, from
                               Templates/stevenblack-pac.js).
                               Run by the GitHub Actions workflow.
  generate-mobileconfigs.py    Builds the 6 .mobileconfig files (3 levels x
                               GitHub/local source); CI signs them, embeds
                               them in the app and attaches the GitHub ones
                               to the release
```

## PAC file format

Each PAC is a JavaScript file exposing `FindProxyForURL(url, host)`. iOS
runs it for every HTTP(S) request and uses the return value to decide
whether to route the request through the proxy or let it go DIRECT.

The MYbloXX PACs sinkhole any URL whose host matches a key in
`bad_da_host_JSON = {"doubleclick.net": null, ...}` or matches a wildcard
in the substring regex, by returning `"PROXY 0.0.0.0:53"` (an address
that never answers → the request dies). Everything else returns
`"DIRECT"`. No HTTPS decryption, no MITM — the PAC only sees the URL.

## Building the PACs

Automated at build time via `.github/workflows/build.yml`:

```sh
curl -sfL https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts -o /tmp/sb.hosts
python3 -I MYbloXX/scripts/merge-stevenblack.py --pac-template MYbloXX/PAC/MYbloXXOriginal.pac \
  --sb-template MYbloXX/Templates/stevenblack-pac.js --hosts-notemptation /tmp/sb-nt.hosts --hosts-standard /tmp/sb.hosts --output-dir Resources/AdBlock/PAC
python3 -I MYbloXX/scripts/generate-mobileconfigs.py --pac-dir Resources/AdBlock/PAC \
  --templates MYbloXX/Templates --output-dir dist/mobileconfigs
```
