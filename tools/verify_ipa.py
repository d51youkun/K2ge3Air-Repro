#!/usr/bin/env python3
import glob, plistlib, struct, sys, zipfile

EXPECTED_ID = "jp.naver.line"   # v1.4.0+: stock ID, no "2" suffix (user direction)
SUFFIXED_ID = "jp.naver.line2"

ipa = sys.argv[1]
z = zipfile.ZipFile(ipa)
names = z.namelist()
apps = [n for n in names if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist")]
assert apps, "no Payload/*.app/Info.plist"
info = plistlib.loads(z.read(apps[0]))
print("BundleID:", info.get("CFBundleIdentifier"), "Version:", info.get("CFBundleShortVersionString"))
print("MinimumOSVersion:", info.get("MinimumOSVersion"), "UIDeviceFamily:", info.get("UIDeviceFamily"))

# v1.4.0: bundle ID must be the stock ID, on the app and every extension; line2 must not appear
main_id = info.get("CFBundleIdentifier")
assert main_id == EXPECTED_ID, f"main CFBundleIdentifier is {main_id!r}, expected {EXPECTED_ID!r} (run tools/patch_plist.py during inject)"
assert info.get("MinimumOSVersion") == "18.0", f"MinimumOSVersion is {info.get('MinimumOSVersion')!r}, expected '18.0'"
appex_plists = sorted(
    n for n in names
    if n.endswith(".appex/Info.plist") and ("/PlugIns/" in n or "/Extensions/" in n)
)
print(f"app extensions in IPA: {len(appex_plists)}")
assert appex_plists, "no .appex/Info.plist found (extension ID check would be vacuous)"
for n in appex_plists:
    ainfo = plistlib.loads(z.read(n))
    bid = ainfo.get("CFBundleIdentifier")
    print("  appex:", n.split("/")[-2], "->", bid)
    assert bid is not None, f"{n} has no CFBundleIdentifier"
    assert not (bid == SUFFIXED_ID or bid.startswith(SUFFIXED_ID + ".")), f"{n} uses suffixed ID: {bid}"
    assert bid == EXPECTED_ID or bid.startswith(EXPECTED_ID + "."), f"{n} ID {bid!r} does not use the stock {EXPECTED_ID} prefix"

# v1.1.1: file sharing must be ON so Documents/LINEMod is visible in Files
for key in ("UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace"):
    val = info.get(key)
    print(f"{key}:", val)
    assert val is True, f"{key} is not true in Info.plist (run tools/patch_plist.py during inject)"
exe = apps[0].rsplit("/", 1)[0] + "/" + info["CFBundleExecutable"]
assert "Payload/LINE.app/Frameworks/K2ge3Air.dylib" in names, "dylib missing from IPA"
data = z.read(exe)
ncmds, sizeofcmds = struct.unpack_from("<II", data, 16)
off, found = 32, False
for _ in range(ncmds):
    cmd, cmdsize = struct.unpack_from("<II", data, off)
    if cmd == 0xC:
        no = struct.unpack_from("<I", data, off+8)[0]
        name = bytes(data[off+no:off+cmdsize]).split(b"\x00")[0].decode()
        print("LC_LOAD_DYLIB:", name)
        if "K2ge3Air" in name: found = True
    off += cmdsize
assert found, "K2ge3Air load command not found in executable"
d = z.read("Payload/LINE.app/Frameworks/K2ge3Air.dylib")
assert struct.unpack_from("<I", d, 0)[0] == 0xFEEDFACF, "dylib is not Mach-O 64"
print("dylib size:", len(d))
print("VERIFY OK")
