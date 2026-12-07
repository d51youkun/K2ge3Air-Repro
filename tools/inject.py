#!/usr/bin/env python3
"""Add LC_LOAD_DYLIB (@executable_path/Frameworks/<dylib>) to a thin arm64 Mach-O.
Pure-python, no external tools. Fails loudly if there is no header padding."""
import struct, sys, shutil

MH_MAGIC_64 = 0xFEEDFACF
LC_LOAD_DYLIB = 0xC
LC_RPATH = 0x8000001C

def pad4(s):
    b = s.encode() + b"\x00"
    while len(b) % 8: b += b"\x00"
    return b

def inject(src, dst, dylib_path):
    data = bytearray(open(src, "rb").read())
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != MH_MAGIC_64:
        raise SystemExit(f"not a thin 64-bit Mach-O (magic={magic:#x}); fat binaries unsupported")
    cputype, cpusub, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<IIIIIIII", data, 0)[1:8+0] if False else (0,)*7
    vals = struct.unpack_from("<IIIIIIII", data, 0)
    _, cputype, cpusub, filetype, ncmds, sizeofcmds, flags, _ = vals
    print(f"cputype={cputype:#x} ncmds={ncmds} sizeofcmds={sizeofcmds}")
    off = 32
    end_of_cmds = 32 + sizeofcmds
    # check existing
    for i in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_LOAD_DYLIB:
            name_off = struct.unpack_from("<I", data, off+8)[0]
            raw = bytes(data[off+name_off:off+cmdsize])
            name = raw.split(b"\x00")[0].decode(errors="replace")
            if name == dylib_path:
                print("already injected"); shutil.copy(src, dst); return
        off += cmdsize
    name = pad4(dylib_path)
    cmdsize = 24 + len(name)
    new_cmd = struct.pack("<IIIIII", LC_LOAD_DYLIB, cmdsize, 24, 2, 0, 0) + name
    # header padding: bytes between end_of_cmds and first non-loadcommand content
    # Find the minimum file offset referenced by segments
    min_off = len(data)
    off = 32
    for i in range(ncmds):
        cmd, cmdsize2 = struct.unpack_from("<II", data, off)
        if cmd == 0x19:  # LC_SEGMENT_64
            nsec = struct.unpack_from("<I", data, off+64)[0]
            for si in range(nsec):
                foff = struct.unpack_from("<I", data, off+72+si*80+48)[0]
                if foff > 0:
                    min_off = min(min_off, foff)
        off += cmdsize2
    padding = min_off - end_of_cmds
    print(f"header padding available: {padding} bytes, need {cmdsize}")
    if padding < cmdsize:
        raise SystemExit("not enough header padding to add load command")
    data[end_of_cmds:end_of_cmds+cmdsize] = new_cmd
    struct.pack_into("<I", data, 16, ncmds+1)
    struct.pack_into("<I", data, 20, sizeofcmds+cmdsize)
    open(dst, "wb").write(bytes(data))
    print(f"injected {dylib_path} -> {dst}")

if __name__ == "__main__":
    if len(sys.argv) != 4:
        print("usage: inject.py <input_macho> <output_macho> <dylib_install_name>"); sys.exit(2)
    inject(sys.argv[1], sys.argv[2], sys.argv[3])
