#!/usr/bin/env python3
"""Patch the host app's Info.plist(s) for the injected build.

1. File sharing (v1.1.1+), main app only:
     UIFileSharingEnabled = true
     LSSupportsOpeningDocumentsInPlace = true
   so the app's Documents folder (incl. the LINEMod log folder the dylib
   creates at launch) is visible from the Files app / Finder. Without
   this, the folder exists in the sandbox but the user cannot retrieve
   the log.

2. Bundle ID is left untouched (v1.4.0+, user direction 2026-12-12:
   keep the stock jp.naver.line, no "2" suffix). Extension IDs also
   stay stock. Earlier builds (v1.1.2-v1.3.0) appended "2"; that step
   was removed, so this script now only sets the file-sharing keys.

Works on XML and binary plists (plistlib); output keeps the input format.
Usage: patch_plist.py <path to the .app's Info.plist>
"""
import glob, os, plistlib, sys

FILE_SHARING_KEYS = {
    "UIFileSharingEnabled": True,
    "LSSupportsOpeningDocumentsInPlace": True,
}
ID_SUFFIX = "2"


def load_plist(path):
    with open(path, "rb") as f:
        fmt = plistlib.FMT_BINARY if f.read(8).startswith(b"bplist") else plistlib.FMT_XML
        f.seek(0)
        return plistlib.load(f), fmt


def save_plist(path, info, fmt):
    with open(path, "wb") as f:
        plistlib.dump(info, f, fmt=fmt)


def rewrite_id(value, old_id, new_id):
    """Swap the old main-ID prefix of a bundle ID string, if it has one."""
    if value == old_id:
        return new_id
    if value.startswith(old_id + "."):
        return new_id + value[len(old_id):]
    return value


def rewrite_refs(node, old_id, new_id, path, trail=""):
    """Recursively rewrite values of *BundleIdentifier keys."""
    if isinstance(node, dict):
        for key, val in node.items():
            here = f"{trail}/{key}"
            if isinstance(val, str) and "bundleidentifier" in key.lower():
                new_val = rewrite_id(val, old_id, new_id)
                if new_val != val:
                    print(f"  {path}: {here}: {val!r} -> {new_val!r}")
                    node[key] = new_val
            else:
                rewrite_refs(val, old_id, new_id, path, here)
    elif isinstance(node, list):
        for i, val in enumerate(node):
            rewrite_refs(val, old_id, new_id, path, f"{trail}[{i}]")


def main(path):
    app_dir = os.path.dirname(os.path.abspath(path))
    info, fmt = load_plist(path)

    for k, v in FILE_SHARING_KEYS.items():
        old = info.get(k)
        info[k] = v
        print(f"{k}: {old!r} -> {v!r}")

    print(f"CFBundleIdentifier left as stock: {info.get('CFBundleIdentifier')}")
    save_plist(path, info, fmt)
    print(f"patched {path}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: patch_plist.py <path to Info.plist>"); sys.exit(2)
    main(sys.argv[1])
