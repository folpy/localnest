#!/usr/bin/env python3
"""Generuje Scripts/manifest.json: přesné URL + SHA256 lahví pro LocalNest.

Zdroje: homebrew/core (přes formulae API), shivammathur/php (PHP 5.6–8.5)
a Composer 2.2.25 LTS (phar běží i na PHP 5.6). Každý záznam se ověří HEAD
požadavkem; u každé hlavní lahve se ukládá uzavření jejích závislostí,
aby instalátor stahoval jen to, co daná verze skutečně potřebuje.
Ruční spuštění po změně cílových verzí; manifest je součástí repozitáře.
"""
import json, re, sys, urllib.parse, urllib.request
from collections import deque

OUT = "Scripts/manifest.json"
EXCLUDE = {
    "groonga",         # jen plugin ha_mroonga; pro PS/WP/Laravel nepotřebný (DECISIONS F0)
    "ca-certificates",  # bez dylib (jen certifikáty); lahev je pouze typu "all"
    "autoconf", "automake", "m4", "pkgconf",  # čistě build nástroje (POZOR: libtool sem nepatří — libltdl je runtime)
}
OS_TAGS = ["arm64_golden_gate", "arm64_tahoe", "arm64_sequoia", "arm64_sonoma"]
PHP_SHIVAM_VERSIONS = ["5.6", "7.0", "7.1", "7.2", "7.3", "7.4", "8.0", "8.1", "8.2", "8.3", "8.4", "8.5"]
COMPOSER_VERSION = "2.2.25"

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

def fetch_text(url):
    with urllib.request.urlopen(url, timeout=30) as r:
        return r.read().decode()

_cache = {}

def core_entry(name):
    if name in _cache:
        return _cache[name]
    d = fetch_json(f"https://formulae.brew.sh/api/formula/{urllib.parse.quote(name)}.json")
    files = d["bottle"]["stable"]["files"]
    bottles = {}
    for tag in OS_TAGS:
        if tag in files:
            url = files[tag]["url"]
            m = re.search(r"/v2/(.+)/blobs/sha256:", url)
            scope = "repository:" + m.group(1) + ":pull"
            bottles[tag] = {"url": url, "sha256": files[tag]["sha256"], "tokenScope": scope}
    result = (d["versions"]["stable"], bottles, list(d.get("dependencies") or []))
    _cache[name] = result
    return result

def shivam_php_entry(major_minor):
    rb = fetch_text(f"https://raw.githubusercontent.com/shivammathur/homebrew-php/main/Formula/php@{major_minor}.rb")
    version = re.search(r'^\s+version "([^"]+)"', rb, re.M) or re.search(r"php-([0-9.]+)\.tar\.xz", rb)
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

def closure(root_name, loader):
    """Tranzitivní uzavření závislostí jednoho kořene (bez EXCLUDE). Vrací (verze, bottles, deps_direct, all_deps_set)."""
    version, bottles, direct = loader()
    seen, queue = set(), deque(direct)
    all_deps = set()
    while queue:
        name = queue.popleft()
        if name in seen or name in EXCLUDE:
            continue
        seen.add(name); all_deps.add(name)
        _, _, sub = core_entry(name)
        for dep in sub:
            if dep not in seen and dep not in EXCLUDE:
                queue.append(dep)
    return version, bottles, direct, all_deps

def main():
    entries = {}
    roots = []
    for v in PHP_SHIVAM_VERSIONS:
        roots.append((f"php@{v}", "php", (lambda v=v: shivam_php_entry(v))))
    roots.append(("php", "php", lambda: core_entry("php")))  # homebrew/core = aktuální stabilní (8.6)
    roots.append(("mariadb@11.4", "mariadb", lambda: core_entry("mariadb@11.4")))
    roots.append(("nginx", "nginx", lambda: core_entry("nginx")))

    dep_names = set()
    for name, kind, loader in roots:
        version, bottles, _direct, all_deps = closure(name, loader)
        if not bottles:
            print(f"CHYBA: {name} nemá arm64 lahev pro žádný sledovaný tag OS", file=sys.stderr)
            sys.exit(1)
        entries[name] = {"id": name, "kind": kind, "version": version, "bottles": bottles,
                         "deps": sorted(all_deps)}
        dep_names |= all_deps
        print(f"{name} {version} kind={kind} deps={len(all_deps)}")

    for name in sorted(dep_names):
        if name in entries:
            continue
        version, bottles, _deps = core_entry(name)
        if not bottles:
            print(f"POZN: závislost {name} nemá arm64 lahev (přeskakuji)", file=sys.stderr)
            continue
        entries[name] = {"id": name, "kind": "dep", "version": version, "bottles": bottles}

    # HEAD ověření každé unikátní lahve (primární tag golden_gate)
    for entry in entries.values():
        primary = entry["bottles"].get("arm64_golden_gate") or next(iter(entry["bottles"].values()))
        entry["sizeBytes"] = head_size(primary["url"], primary["tokenScope"])
        print(f"  {entry['id']} {entry['version']} {entry['sizeBytes']/1e6:.1f} MB")

    composer_sha = fetch_text(
        f"https://getcomposer.org/download/{COMPOSER_VERSION}/composer.phar.sha256sum").split()[0].strip()
    tools = [{"id": "composer", "version": COMPOSER_VERSION,
              "url": f"https://getcomposer.org/download/{COMPOSER_VERSION}/composer.phar",
              "sha256": composer_sha}]

    manifest = {"manifestVersion": 2, "bottles": sorted(entries.values(), key=lambda e: e["id"]), "tools": tools}
    with open(OUT, "w") as f:
        json.dump(manifest, f, indent=1, ensure_ascii=False)
        f.write("\n")
    total = sum(e["sizeBytes"] for e in entries.values())
    print(f"hotovo: {len(entries)} lahví, celkem {total/1e6:.0f} MB -> {OUT}")

if __name__ == "__main__":
    main()
