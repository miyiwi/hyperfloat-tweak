#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Build the HyperFloat tweak dylib (macOS + Theos, or Xcode + GNU make).

Writes:
  output/HyperFloat.dylib   -- inject this into TrollDualView via TrollFools

Quick start on macOS:
    brew install ldid
    git clone --recursive https://github.com/theos/theos.git ~/theos
    export THEOS=~/theos
    ./build.sh

The dylib uses only public iOS SDK headers. It needs no project sources from
the closed-source host app: it hooks Objective-C classes by name at runtime.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TWEAK = ROOT / "tweak"
OUT = ROOT / "output"

SOURCES = [
    "HFLog.m",
    "HFTopBar.m",
    "HFResizeHandle.m",
    "HFBootstrap.m",
    "HFCrash.m",
]

# ---------------------------------------------------------------------------
# Build with Theos if present (preferred).
# ---------------------------------------------------------------------------
theos = os.environ.get("THEOS")
if not theos:
    for cand in (Path.home() / "theos", ROOT / "theos"):
        if (cand / "makefiles").exists():
            theos = str(cand)
            break

if theos and shutil.which("make"):
    os.environ["THEOS"] = theos
    rc = subprocess.call(["make", "clean"], cwd=TWEAK)
    rc = subprocess.call(["make", "-j4"], cwd=TWEAK)
    if rc != 0:
        sys.exit(rc)
    # theos puts the dylib under .theos/obj/.../HyperFloat.dylib
    found = list((TWEAK / ".theos").rglob("HyperFloat.dylib"))
    if not found:
        print("Theos built but HyperFloat.dylib was not found under .theos/")
        sys.exit(1)
    OUT.mkdir(exist_ok=True)
    shutil.copy2(found[0], OUT / "HyperFloat.dylib")
    print("OK ->", OUT / "HyperFloat.dylib")
    sys.exit(0)

# ---------------------------------------------------------------------------
# Fallback: plain clang cross-compile (needs an iphoneos SDK).
# ---------------------------------------------------------------------------
clang = shutil.which("xcrun") or shutil.which("clang")
if not clang:
    print("Neither Theos nor clang was found; nothing to build on this host.")
    sys.exit(0)

OUT.mkdir(exist_ok=True)
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"]).decode().strip()
obj_dir = ROOT / "build" / "obj"
obj_dir.mkdir(parents=True, exist_ok=True)
objs = []
for name in SOURCES:
    src = TWEAK / name
    obj = obj_dir / (name + ".o")
    cmd = [
        "xcrun", "clang", "-target", "arm64e-apple-ios15.0", "-isysroot", sdk,
        "-fobjc-arc", "-fmodules", "-O2", "-fvisibility=hidden", "-c", str(src), "-o", str(obj),
        "-I", str(TWEAK),
    ]
    print(" ".join(cmd))
    rc = subprocess.call(cmd)
    if rc != 0:
        sys.exit(rc)
    objs.append(str(obj))
dylib = OUT / "HyperFloat.dylib"
cmd = ["xcrun", "clang", "-target", "arm64e-apple-ios15.0", "-isysroot", sdk,
       "-dynamiclib", "-framework", "UIKit", "-framework", "Foundation", "-framework", "CoreGraphics",
       "-F", sdk + "/System/Library/Frameworks", "-mios-version-min=15.0", "-o", str(dylib)] + objs
print(" ".join(cmd))
rc = subprocess.call(cmd)
if rc != 0:
    sys.exit(rc)
print("OK ->", dylib)
