#!/usr/bin/env python3
"""Generuje Scripts/manifest.json: přesné URL + SHA256 lahví pro Fázi 1.

Zdroje: homebrew/core (přes formulae API) a shivammathur/php (PHP verze).
Každý záznam se ověří HEAD požadavkem na GHCR (včetně velikosti).
Ruční spuštění po změně cílových verzí; výsledný manifest je součástí repozitáře.
"""
import json, re, sys, urllib.parse, urllib.request
from collections import deque

OUT = "Scripts/manifest.json"
EXCLUDE = {
    "groonga",        # jen plugin ha_mroonga; pro PS/WP/Laravel nepotřebný (DECISIONS F0)
    "ca-certificates", # bez dylib (jen certifikáty); lahev je pouze typu "all"
    "autoconf", "automake", "m4", "pkgconf",  # čistě build nástroje, nejsou to runtime knihovny (POZOR: libtool sem nepatří — libltdl je runtime závislost libodbc)
}
OS_TAGS = ["arm64_golden_gate", "arm64_tahoe", "arm64_sequoia", "arm64_sonoma"]

_token_cache = {}

def ghcr_token(scope):
    if scope in _token_cache:
        return _token_cache[scope]
    url = "https://ghcr.io/token?service=ghcr.io&scope=" + urllib.parse.quote(scope)
    with urllib.request.urlopen(url, timeout=20) as r:
        tok = json.load(r)["token"]
    _token_cache[scope] = tok
    return tok

def head_size(url, scope):
    tok = ghcr_token(scope)
    req = urllib.request.Request(url, method="HEAD", headers={"Authorization": f"Bearer {tok}"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return int(r.headers.get("Content-Length") or 0)

def fetch_json(url):
    with urllib.request.urlopen(url, timeout=30) as r:
        return json.load(r)

def core_entry(name):
    d = fetch_json(f"https://formulae.brew.sh/api/formula/{urllib.parse.quote(name)}.json")
    files = d["bottle"]["stable"]["files"]
    bottles = {}
    for tag in OS_TAGS:
        if tag in files:
            url = files[tag]["url"]
            # cesta: /v2/<repo>/<tagsegment>/blobs/sha256:... -> scope z cesty bez /blobs/...
            m = re.search(r"/v2/(.+)/blobs/sha256:", url)
            scope = "repository:" + m.group(1) + ":pull"
            bottles[tag] = {"url": url, "sha256": files[tag]["sha256"], "tokenScope": scope}
    return d["versions"]["stable"], bottles, list(d.get("dependencies") or [])

def shivam_php_entry(major_minor):
    rb = urllib.request.urlopen(
        f"https://raw.githubusercontent.com/shivammathur/homebrew-php/main/Formula/php@{major_minor}.rb",
        timeout=30).read().decode()
    version = re.search(r'^\s+version "([^"]+)"', rb, re.M)
    if not version:
        version = re.search(r"php-([0-9.]+)\.tar\.xz", rb)
    version = version.group(1)
    bottles = {}
    for tag, sha in re.findall(r'sha256 (arm64_\w+): "([a-f0-9]{64})"', rb):
        if tag not in OS_TAGS:
            continue
        url = f"https://ghcr.io/v2/shivammathur/php/php/{major_minor}/blobs/sha256:{sha}"
        bottles[tag] = {"url": url, "sha256": sha, "tokenScope": "repository:shivammathur/php/php:pull"}
    deps = []
    for line in rb.splitlines():
        m = re.search(r'depends_on "([^"]+)"', line)
        if m and ":build" not in line and ":test" not in line:
            deps.append(m.group(1))
    return version, bottles, deps

def main():
    entries = {}
    queue = deque()
    # kořeny: (id, kind, loader)
    roots = [
        ("php@8.3", "php", lambda: shivam_php_entry("8.3")),
        ("mariadb@11.4", "mariadb", lambda: core_entry("mariadb@11.4")),
        ("nginx", "nginx", lambda: core_entry("nginx")),
    ]
    for name, kind, loader in roots:
        queue.append((name, kind, loader))
    kind_of = {n: k for n, k, _ in roots}
    while queue:
        name, kind, loader = queue.popleft()
        if name in entries or name in EXCLUDE:
            continue
        if loader is None:
            loader = lambda n=name: core_entry(n)
        version, bottles, deps = loader()
        if not bottles:
            print(f"CHYBA: {name} nemá arm64 lahev pro žádný sledovaný tag OS", file=sys.stderr)
            sys.exit(1)
        # ověření HEAD pro golden_gate (primární platforma tohoto stroje)
        primary = bottles.get("arm64_golden_gate") or next(iter(bottles.values()))
        size = head_size(primary["url"], primary["tokenScope"])
        entries[name] = {
            "id": name, "kind": kind_of.get(name, "dep"), "version": version,
            "bottles": bottles, "sizeBytes": size,
        }
        print(f"{name} {version} kind={entries[name]['kind']} {size/1e6:.1f} MB")
        for dep in deps:
            if dep not in entries and dep not in EXCLUDE and dep not in [q[0] for q in queue]:
                queue.append((dep, "dep", None))
    manifest = {"manifestVersion": 1, "bottles": sorted(entries.values(), key=lambda e: e["id"])}
    with open(OUT, "w") as f:
        json.dump(manifest, f, indent=1, ensure_ascii=False)
        f.write("\n")
    total = sum(e["sizeBytes"] for e in entries.values())
    print(f"hotovo: {len(entries)} lahví, celkem {total/1e6:.0f} MB -> {OUT}")

if __name__ == "__main__":
    main()
