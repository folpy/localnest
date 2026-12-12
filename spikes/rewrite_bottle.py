#!/usr/bin/env python3
"""SPIKE (Fáze 0): přepíše v Homebrew lahvích absolutní cesty /opt/homebrew/... na @rpath
a nakopíruje závislosti vedle binárek, aby šly spustit mimo globální Homebrew.
Použití: rewrite_bottle.py <strom_s_binarkou> <složka_lib> <dep_bottle.tar.gz> [další...]
"""
import os, shutil, subprocess, sys, tarfile

def sh(*args):
    r = subprocess.run(args, capture_output=True, text=True)
    return r

def macho_files(root):
    out = []
    for dirpath, _, files in os.walk(root):
        for f in files:
            p = os.path.join(dirpath, f)
            r = sh("file", p)
            if "Mach-O" in r.stdout:
                out.append(p)
    return out

def main():
    tree, libdir = sys.argv[1], sys.argv[2]
    bottles = sys.argv[3:]
    os.makedirs(libdir, exist_ok=True)
    vendored = {}
    for tar_path in bottles:
        print("rozbaluji", os.path.basename(tar_path))
        tmp = tar_path + ".extracted"
        subprocess.run(["rm", "-rf", tmp])
        os.makedirs(tmp, exist_ok=True)
        with tarfile.open(tar_path) as tf:
            tf.extractall(tmp)
        # <formula>/<verze>/lib/*.dylib
        for dirpath, _, files in os.walk(tmp):
            if os.path.basename(dirpath) == "lib":
                for f in files:
                    if ".dylib" in f:
                        src = os.path.join(dirpath, f)
                        dst = os.path.join(libdir, f)
                        if os.path.exists(dst):
                            os.remove(dst)
                        shutil.copy2(src, dst)
                        # symlinks v lahvi řeší copy2 špatně; zkopíruj obsah
                        vendored[f] = dst
    # vlastni knihovny stromu taky patri do @rpath shopu
    own_libs = set()
    for p in macho_files(tree):
        if ".dylib" in p:
            own_libs.add(os.path.basename(p))
    available = set(vendored) | own_libs
    print("dostupne knihovny:", sorted(available)[:20], "... celkem", len(available))

    changed = 0
    for p in macho_files(tree) + macho_files(libdir):
        r = sh("otool", "-L", p)
        if r.returncode != 0:
            continue
        lines = r.stdout.splitlines()[1:]
        mods = []
        for line in lines:
            dep = line.strip().split(" (")[0]
            base = os.path.basename(dep)
            bylo_brew = (dep.startswith("/opt/homebrew/") or dep.startswith("@@HOMEBREW_")
                         or "/opt/" in dep) and not dep.startswith("/usr/")
            if bylo_brew and base in available:
                mods.append((dep, "@rpath/" + base))
            elif bylo_brew:
                print("CHYBI lib v baliku:", dep, "referencuje", p)
        if ".dylib" in p and not p.endswith(".so"):
            base = os.path.basename(p)
            r2 = sh("otool", "-D", p)
            first = r2.stdout.splitlines()[1] if len(r2.stdout.splitlines()) > 1 else ""
            if first.startswith("/opt/homebrew/") or first.startswith("@@HOMEBREW_") or "/opt/" in first:
                sh("install_name_tool", "-id", "@rpath/" + base, p)
                changed += 1
        for old, new in mods:
            sh("install_name_tool", "-change", old, new, p)
            changed += 1
        for rp in ("@loader_path", "@loader_path/../lib", "@loader_path/../../lib",
                   "@loader_path/../../../lib", "@loader_path/../../../../lib"):
            sh("install_name_tool", "-add_rpath", rp, p)
        if mods or ".dylib" in p:
            sh("codesign", "--force", "--sign", "-", p)
    print("provedeno zmen install_name:", changed)

if __name__ == "__main__":
    main()
