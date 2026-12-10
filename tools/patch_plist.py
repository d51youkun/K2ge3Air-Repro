#!/usr/bin/env python3
"""Patch the host app's Info.plist(s) for the injected build.

1. File sharing (v1.1.1+), main app only:
     UIFileSharingEnabled = true
     LSSupportsOpeningDocumentsInPlace = true
   so the app's Documents folder (incl. the LINEMod log folder the dylib
   creates at launch) is visible from the Files app / Finder. Without
   this, the folder exists in the sandbox but the user cannot retrieve
   the log.

2. Duplicate-install bundle ID (v1.1.2+), main app + app extensions:
   append "2" to the main bundle ID (jp.naver.line -> jp.naver.line2)
   so the modded build can be installed alongside the stock app.
   Every *.appex under PlugIns/ (and Extensions/, if present) whose
   CFBundleIdentifier starts with the old main ID gets the same prefix
   swap, and keys that reference a bundle ID by name
   (CFBundleIdentifier, WKCompanionAppBundleIdentifier,
   WKWatchKitAppBundleIdentifier, ...) follow the same rule, including
   inside nested dicts such as NSExtension.
   Deliberately NOT touched: app-group IDs (group.*) and keychain
   related values -- they do not live under *BundleIdentifier keys and
   rewriting them inconsistently between host and extensions would
   break host/extension sharing; the signing tool owns that layer.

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

    old_id = info.get("CFBundleIdentifier")
    if not old_id:
        print("error: main Info.plist has no CFBundleIdentifier"); sys.exit(1)
    if old_id.endswith(ID_SUFFIX):
        new_id = old_id
        print(f"CFBundleIdentifier already suffixed: {old_id} (left as is)")
    else:
        new_id = old_id + ID_SUFFIX
    print(f"main bundle ID: {old_id} -> {new_id}")
    rewrite_refs(info, old_id, new_id, os.path.basename(path))
    save_plist(path, info, fmt)
    print(f"patched {path}")

    appex_plists = sorted(
        glob.glob(os.path.join(app_dir, "PlugIns", "*.appex", "Info.plist"))
        + glob.glob(os.path.join(app_dir, "Extensions", "*.appex", "Info.plist"))
    )
    print(f"app extensions found: {len(appex_plists)}")
    for appex_path in appex_plists:
        ainfo, afmt = load_plist(appex_path)
        label = os.path.relpath(appex_path, app_dir)
        rewrite_refs(ainfo, old_id, new_id, label)
        save_plist(appex_path, ainfo, afmt)
        print(f"patched {label} (CFBundleIdentifier: {ainfo.get('CFBundleIdentifier')})")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: patch_plist.py <path to Info.plist>"); sys.exit(2)
    main(sys.argv[1])
