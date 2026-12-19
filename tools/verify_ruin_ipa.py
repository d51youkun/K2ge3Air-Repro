#!/usr/bin/env python3
"""Verify a RUIN+stub LINE IPA (0.5.4.x line).

Checks: stock bundle ID jp.naver.line (main + 8 extensions, no
"line2" anywhere in IDs), mod version in main/extension plists,
file-sharing keys, exactly the two injected dylibs present
(RUIN.dylib + SiriVocabularyStub.dylib) with matching load
commands in the main executable, and main _CodeSignature removed.
Usage: verify_ruin_ipa.py <ipa> <expected_version> [ruin_dylib_path]
"""
import hashlib
import plistlib
import struct
import sys
import zipfile

APP = "Payload/LINE.app/"


def load_dylibs(data):
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off = 32
    out = []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == 0xC:  # LC_LOAD_DYLIB
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            out.append(
                data[off + name_off:off + cmdsize]
                .split(b"\x00")[0].decode(errors="replace"))
        off += cmdsize
    return out


def main():
    ipa, version = sys.argv[1], sys.argv[2]
    ruin_ref = sys.argv[3] if len(sys.argv) > 3 else None
    z = zipfile.ZipFile(ipa)
    names = z.namelist()
    errors = []

    def check(cond, msg):
        print(("OK  " if cond else "FAIL") + " " + msg)
        if not cond:
            errors.append(msg)

    info = plistlib.loads(z.read(APP + "Info.plist"))
    check(info.get("CFBundleIdentifier") == "jp.naver.line",
          f"main bundle ID = {info.get('CFBundleIdentifier')}")
    check(info.get("CFBundleShortVersionString") == version,
          f"main short version = {info.get('CFBundleShortVersionString')}")
    check(info.get("CFBundleVersion") == version,
          f"main bundle version = {info.get('CFBundleVersion')}")
    check(info.get("UIFileSharingEnabled") is True,
          "UIFileSharingEnabled = true")
    check(info.get("LSSupportsOpeningDocumentsInPlace") is True,
          "LSSupportsOpeningDocumentsInPlace = true")

    appex = [n for n in names
             if (".appex/Info.plist" in n and n.startswith(APP))]
    check(len(appex) == 8, f"extensions = {len(appex)} (expect 8)")
    for n in sorted(appex):
        d = plistlib.loads(z.read(n))
        bid = d.get("CFBundleIdentifier", "")
        check(bid.startswith("jp.naver.line.")
              and d.get("CFBundleShortVersionString") == version,
              f"{bid} version {d.get('CFBundleShortVersionString')}")
    check(not any("line2" in n for n in names),
          "no 'line2' in any entry name")

    dylibs = sorted(n for n in names
                    if n.startswith(APP + "Frameworks/")
                    and n.endswith(".dylib"))
    check(dylibs == [APP + "Frameworks/RUIN.dylib",
                     APP + "Frameworks/SiriVocabularyStub.dylib"],
          f"injected dylibs = {[d.split('/')[-1] for d in dylibs]}")
    if ruin_ref:
        ref = hashlib.sha256(open(ruin_ref, "rb").read()).hexdigest()
        got = hashlib.sha256(
            z.read(APP + "Frameworks/RUIN.dylib")).hexdigest()
        check(got == ref, "RUIN.dylib unmodified (sha256 match)")

    loads = load_dylibs(z.read(APP + "LINE"))
    check("@rpath/RUIN.dylib" in loads, "load command: @rpath/RUIN.dylib")
    check("@executable_path/Frameworks/SiriVocabularyStub.dylib" in loads,
          "load command: SiriVocabularyStub.dylib")
    check(APP + "_CodeSignature/CodeResources" not in names,
          "main _CodeSignature removed")

    if errors:
        print(f"\n{len(errors)} check(s) FAILED")
        sys.exit(1)
    print("\nAll checks passed.")


if __name__ == "__main__":
    main()
