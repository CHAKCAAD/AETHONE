#!/usr/bin/env python3
"""Regenerate assets/routing/direct-ir.txt (the Iran routing profile).

Round 33. Source: the `release` branch of FDeghy/Iran-v2ray-rules, rebuilt
there every day:

  * text/ir.txt  - geoip:ir as plain CIDR lines, IPv4 + IPv6 (MaxMind
    GeoLite2 + IP2Location LITE country data, the ITO messenger IPs, and the
    ArvanCloud / Derak / IranServer / ParsPack CDN ranges);
  * ir.txt       - geosite:ir as `domain:<name>` lines (bootmortis Iran
    Hosted Domains: Iranian services on non-.ir TLDs; every .ir name is
    covered by the TLD suffix rule).

The output keeps the profile's format (bare suffix rules, bare CIDRs, one
[direct] section), keeps the hand-curated head (private, the TLDs, the
curated services), drops names already covered by a listed parent, and
collapses the CIDRs. It refuses to write when the data looks wrong
(too few entries, a range wider than /8, or a well-known foreign domain),
so a broken upstream release never ships.

Usage:  python3 scripts/update_routing_ir.py [--out PATH] [--ref release]
Stdlib only.
"""
from __future__ import annotations

import argparse
import datetime as dt
import ipaddress
import json
import sys
import urllib.request
from pathlib import Path

REPO = "FDeghy/Iran-v2ray-rules"
RAW = "https://raw.githubusercontent.com/{repo}/{ref}/{path}"
API_COMMIT = "https://api.github.com/repos/{repo}/commits/{ref}"

# Always first, whatever the upstream says.
HEAD_RULES = ["private", "ir", "xn--mgba3a4fra", "xn--mgba3a4f16a"]
CURATED = [
    "aparat.com", "blogfa.com", "blogsky.com", "digikala.com", "divar.com",
    "filimo.com", "namava.com", "torob.com", "bale.ai", "eitaa.com",
    "mehrnews.com", "namasha.com", "ninisite.com", "sheypoor.com",
    "tasnimnews.com", "tebyan.net", "telewebion.com", "varzesh3.com",
    "virgool.io",
]
# Never direct: a hit means the upstream list is broken.
FOREIGN = {
    "com", "net", "org", "io", "co", "app", "google.com", "googleapis.com",
    "gstatic.com", "youtube.com", "googlevideo.com", "cloudflare.com",
    "github.com", "githubusercontent.com", "telegram.org", "t.me",
    "instagram.com", "cdninstagram.com", "whatsapp.com", "whatsapp.net",
    "facebook.com", "fbcdn.net", "twitter.com", "x.com", "twimg.com",
    "apple.com", "icloud.com", "microsoft.com", "windows.com", "live.com",
    "amazonaws.com", "akamaiedge.net", "akamaized.net", "cloudfront.net",
    "jsdelivr.net", "openai.com", "chatgpt.com",
}
MIN_V4, MIN_DOMAINS = 1500, 20000


def fetch(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "aethone-routing-update"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read().decode("utf-8")


def covered(name: str, suffixes: set[str]) -> bool:
    """True when a strict parent of `name` is already a suffix rule."""
    rest = name
    while "." in rest:
        rest = rest.split(".", 1)[1]
        if rest in suffixes:
            return True
    return False


def build(ref: str) -> tuple[str, dict]:
    cidr_text = fetch(RAW.format(repo=REPO, ref=ref, path="text/ir.txt"))
    dom_text = fetch(RAW.format(repo=REPO, ref=ref, path="ir.txt"))
    try:
        meta = json.loads(fetch(API_COMMIT.format(repo=REPO, ref=ref)))
        sha = meta["sha"][:12]
        when = meta["commit"]["committer"]["date"][:10]
    except Exception:  # the API is optional; the data is what matters
        sha, when = "unknown", "unknown"

    nets4, nets6 = [], []
    for line in cidr_text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        net = ipaddress.ip_network(line, strict=False)
        if net.prefixlen < 8:
            raise SystemExit(f"refusing: range wider than /8: {net}")
        (nets4 if net.version == 4 else nets6).append(net)
    v4 = list(ipaddress.collapse_addresses(nets4))
    v6 = list(ipaddress.collapse_addresses(nets6))

    suffixes = set(HEAD_RULES) | set(CURATED)
    names = []
    for line in dom_text.splitlines():
        line = line.strip().lower()
        if not line or line.startswith("#"):
            continue
        kind, _, value = line.partition(":")
        if not value:
            kind, value = "domain", kind
        if kind not in ("domain", "suffix"):
            continue
        value = value.strip().strip(".")
        if not value or any(c not in "abcdefghijklmnopqrstuvwxyz0123456789.-" for c in value):
            continue
        if value in FOREIGN:
            raise SystemExit(f"refusing: foreign domain in the Iran list: {value}")
        names.append(value)
    for value in sorted(set(names)):
        suffixes.add(value)
    extra = sorted(
        n for n in set(names)
        if n not in HEAD_RULES and n not in CURATED and not covered(n, suffixes)
    )

    if len(v4) < MIN_V4:
        raise SystemExit(f"refusing: only {len(v4)} IPv4 ranges (< {MIN_V4})")
    if len(extra) < MIN_DOMAINS:
        raise SystemExit(f"refusing: only {len(extra)} domains (< {MIN_DOMAINS})")

    today = dt.date.today().isoformat()
    out = [
        "# AETHONE country routing profile — Iran (ir)",
        "# The selected routing area's own traffic goes DIRECT (bypasses the",
        "# tunnel); everything else tunnels. Consumed through AETHER_ROUTES_FILE",
        "# ([block]/[direct] sections; bare names are suffix rules covering every",
        "# subdomain, bare CIDRs are IP-range rules, `private` keeps LAN local).",
        "#",
        f"# Generated by scripts/update_routing_ir.py on {today} from",
        f"# https://github.com/{REPO} ({ref} @ {sha}, {when}):",
        "#   IP ranges = geoip:ir (MaxMind GeoLite2 + IP2Location LITE, CC BY-SA",
        "#   4.0; ITO messenger IPs; ArvanCloud/Derak/IranServer/ParsPack CDNs),",
        "#   domains = geosite:ir (bootmortis/iran-hosted-domains, MIT).",
        "# The project itself is GPL-3.0. Do not edit by hand: rerun the script.",
        f"# {len(extra) + len(CURATED)} names, {len(v4)} IPv4 + {len(v6)} IPv6 ranges.",
        "",
        "[direct]",
        "# LAN / loopback / CGNAT always stay local",
        "private",
        "# the country TLDs (suffix rules — every subdomain)",
        "ir",
        "xn--mgba3a4fra",
        "xn--mgba3a4f16a",
        "# hand-curated domestic services on other TLDs",
        *CURATED,
        "# Iran Hosted Domains (geosite:ir)",
        *extra,
        "# IPv4 (geoip:ir)",
        *[str(n) for n in v4],
        "# IPv6 (geoip:ir)",
        *[str(n) for n in v6],
        "",
    ]
    stats = {"names": len(extra) + len(CURATED), "v4": len(v4), "v6": len(v6), "sha": sha}
    return "\n".join(out), stats


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", default=str(Path(__file__).resolve().parent.parent / "assets/routing/direct-ir.txt"))
    ap.add_argument("--ref", default="release")
    args = ap.parse_args()
    text, stats = build(args.ref)
    out = Path(args.out)
    old = out.read_text(encoding="utf-8") if out.exists() else ""

    def body(t: str) -> str:  # ignore the dated header when comparing
        return "\n".join(l for l in t.splitlines() if not l.startswith("#"))

    if body(old) == body(text):
        print(f"unchanged ({stats})")
        return 0
    out.write_text(text, encoding="utf-8", newline="\n")
    print(f"written {out} ({stats})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
