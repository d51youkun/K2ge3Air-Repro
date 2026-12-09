#!/usr/bin/env python3
"""Patch the host app's Info.plist for the injected build (v1.1.1+).

Sets:
  UIFileSharingEnabled = true
  LSSupportsOpeningDocumentsInPlace = true
so the app's Documents folder (incl. the LINEMod log folder the dylib
creates at launch) is visible from the Files app / Finder. Without this,
the folder exists in the sandbox but the user cannot retrieve the log.
Works on XML and binary plists (plistlib); output keeps the input format.
"""
import plistlib, sys

KEYS = {
    "UIFileSharingEnabled": True,
    "LSSupportsOpeningDocumentsInPlace": True,
}

def main(path):
    with open(path, "rb") as f:
        fmt = plistlib.FMT_BINARY if f.read(8).startswith(b"bplist") else plistlib.FMT_XML
        f.seek(0)
        info = plistlib.load(f)
    for k, v in KEYS.items():
        old = info.get(k)
        info[k] = v
        print(f"{k}: {old!r} -> {v!r}")
    with open(path, "wb") as f:
        plistlib.dump(info, f, fmt=fmt)
    print(f"patched {path}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: patch_plist.py <path to Info.plist>"); sys.exit(2)
    main(sys.argv[1])
