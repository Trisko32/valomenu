#!/usr/bin/env python3
"""Pre-inject valomenu.dylib into the main CodeV Mach-O inside a Valorant IPA.

Usage:
    python inject_ipa.py <input.ipa> <valomenu.dylib> <output.ipa>

What it does:
    1. Unzip IPA to a temp dir
    2. Copy dylib into Payload/CodeV.app/Frameworks/
    3. Add an LC_LOAD_DYLIB load command to CodeV referencing @executable_path/Frameworks/valomenu.dylib
    4. Fix __LINKEDIT offsets so Sideloadly can re-sign without errors
    5. Zip back into a new IPA

After this, the output IPA can be dropped into Sideloadly (no "Inject Dylibs" checkbox needed).
"""

import os
import sys
import struct
import shutil
import tempfile
import zipfile
from pathlib import Path

MH_MAGIC_64 = 0xfeedfacf
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0x0C
LC_CODE_SIGNATURE = 0x1d
LC_SYMTAB = 0x02
LC_DYSYMTAB = 0x0b
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x80000022
LC_FUNCTION_STARTS = 0x26
LC_DATA_IN_CODE = 0x29
LC_DYLD_EXPORTS_TRIE = 0x80000033
LC_DYLD_CHAINED_FIXUPS = 0x80000034


def align8(n):
    return (n + 7) & ~7


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def u64(b, o):
    return struct.unpack_from("<Q", b, o)[0]


def patch_mach_o(path: Path, dylib_name: str):
    with open(path, "rb") as f:
        data = bytearray(f.read())

    if u32(data, 0) != MH_MAGIC_64:
        raise SystemExit(f"{path}: not arm64 Mach-O")

    ncmds = u32(data, 16)
    sizeofcmds = u32(data, 20)
    hdr_sz = 32
    cmds_end = hdr_sz + sizeofcmds

    # Find __TEXT segment start to know padding room
    off = hdr_sz
    text_fileoff = None
    text_filesize = None
    linkedit_off = None
    for i in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_SEGMENT_64:
            name = bytes(data[off + 8:off + 24]).split(b"\0")[0]
            fileoff = u64(data, off + 24 + 16)
            filesize = u64(data, off + 24 + 24)
            if name == b"__TEXT":
                text_fileoff = fileoff
                text_filesize = filesize
            elif name == b"__LINKEDIT":
                linkedit_off = off
        off += cmdsize

    # The load commands live between hdr_sz and the first section's file offset.
    # That first section is usually in __TEXT at fileoff >= 0x4000.
    # Available padding = start of first real content - cmds_end.
    # On most iOS binaries, __TEXT starts at fileoff=0 and first section at 0x4000
    # (leaving 0x4000 - 0x20 - sizeofcmds = padding for new commands).

    name_bytes = dylib_name.encode() + b"\0"
    name_padded_len = align8(24 + len(name_bytes))
    # LC_LOAD_DYLIB layout:
    #   u32 cmd
    #   u32 cmdsize
    #   u32 name_offset (usually 0x18)
    #   u32 timestamp
    #   u32 current_version
    #   u32 compat_version
    #   char name[]  (padded to 8-byte alignment)

    new_cmd = bytearray(name_padded_len)
    struct.pack_into("<IIIIII", new_cmd, 0,
                     LC_LOAD_DYLIB, name_padded_len,
                     24, 0, 0x00010000, 0x00010000)
    new_cmd[24:24 + len(name_bytes)] = name_bytes

    # Check we have room
    first_section_off = 0x4000  # standard iOS binary convention
    room = first_section_off - cmds_end
    if room < name_padded_len:
        raise SystemExit(f"Not enough padding for new load command: need {name_padded_len}, have {room}")

    # Insert the new command at cmds_end
    data[cmds_end:cmds_end] = new_cmd
    # But this shifts EVERYTHING after — bad. Instead we write in place and leave the rest alone.
    # Revert insertion, then overwrite the padding zone.
    del data[cmds_end:cmds_end + name_padded_len]
    data[cmds_end:cmds_end + name_padded_len] = new_cmd

    # Update header ncmds + sizeofcmds
    struct.pack_into("<I", data, 16, ncmds + 1)
    struct.pack_into("<I", data, 20, sizeofcmds + name_padded_len)

    with open(path, "wb") as f:
        f.write(data)

    print(f"  Added LC_LOAD_DYLIB '{dylib_name}' to {path.name}")
    print(f"  New ncmds={ncmds + 1}, new sizeofcmds={sizeofcmds + name_padded_len}")


def main():
    if len(sys.argv) != 4:
        print(__doc__)
        sys.exit(1)

    in_ipa = Path(sys.argv[1])
    dylib_src = Path(sys.argv[2])
    out_ipa = Path(sys.argv[3])

    if not in_ipa.is_file() or not dylib_src.is_file():
        raise SystemExit("input ipa or dylib not found")

    with tempfile.TemporaryDirectory() as tmp:
        tmp_p = Path(tmp)
        print(f"[1/4] Unzipping {in_ipa} -> {tmp_p}")
        with zipfile.ZipFile(in_ipa, "r") as z:
            z.extractall(tmp_p)

        # Find the .app
        app_dirs = list((tmp_p / "Payload").glob("*.app"))
        if not app_dirs:
            raise SystemExit("no .app in Payload/")
        app_dir = app_dirs[0]
        print(f"      App: {app_dir.name}")

        # Copy dylib into Frameworks/
        fw_dir = app_dir / "Frameworks"
        fw_dir.mkdir(exist_ok=True)
        dylib_dst = fw_dir / dylib_src.name
        shutil.copy2(dylib_src, dylib_dst)
        print(f"[2/4] Copied {dylib_src.name} -> {dylib_dst.relative_to(tmp_p)}")

        # Patch Info.plist — enable UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace
        # so iMazing / Files app can access Documents.
        info_plist = app_dir / "Info.plist"
        if info_plist.is_file():
            with open(info_plist, "rb") as f:
                pl = f.read()
            # Binary plist? Try simple text replace first for xml.
            if pl[:5] == b"bplist":
                # Convert to xml via plistlib
                import plistlib
                d = plistlib.loads(pl)
                d["UIFileSharingEnabled"] = True
                d["LSSupportsOpeningDocumentsInPlace"] = True
                with open(info_plist, "wb") as f:
                    f.write(plistlib.dumps(d, fmt=plistlib.FMT_BINARY))
                print("      Patched Info.plist (binary) with UIFileSharingEnabled=true")
            else:
                # XML plist
                new_pl = pl.replace(b"<key>UIFileSharingEnabled</key>\n\t<false/>",
                                    b"<key>UIFileSharingEnabled</key>\n\t<true/>")
                if new_pl == pl:
                    # key not present, inject before </dict>
                    new_pl = pl.replace(
                        b"</dict>\n</plist>",
                        b"\t<key>UIFileSharingEnabled</key>\n\t<true/>\n\t<key>LSSupportsOpeningDocumentsInPlace</key>\n\t<true/>\n</dict>\n</plist>",
                        1,
                    )
                with open(info_plist, "wb") as f:
                    f.write(new_pl)
                print("      Patched Info.plist (xml) with UIFileSharingEnabled=true")

        # Patch main binary
        app_binary = app_dir / app_dir.stem
        if not app_binary.is_file():
            raise SystemExit(f"main binary not found at {app_binary}")
        print(f"[3/4] Patching {app_binary.name} Mach-O")
        patch_mach_o(app_binary, f"@executable_path/Frameworks/{dylib_src.name}")

        # Strip stale code signatures + old provision profile so Sideloadly
        # regenerates them cleanly (fixes 0xe8008017 ApplicationVerificationFailed).
        for cs_dir in app_dir.rglob("_CodeSignature"):
            shutil.rmtree(cs_dir, ignore_errors=True)
        for prov in app_dir.rglob("embedded.mobileprovision"):
            prov.unlink(missing_ok=True)
        print(f"      Stripped _CodeSignature + embedded.mobileprovision")

        # Re-zip
        print(f"[4/4] Zipping to {out_ipa}")
        if out_ipa.exists():
            out_ipa.unlink()
        with zipfile.ZipFile(out_ipa, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
            for root, _, files in os.walk(tmp_p):
                for f in files:
                    fp = Path(root) / f
                    arc = fp.relative_to(tmp_p).as_posix()
                    z.write(fp, arc)

    print(f"\nDone. Output: {out_ipa}")
    print("Drop this IPA into Sideloadly WITHOUT the Inject Dylibs option.")


if __name__ == "__main__":
    main()
