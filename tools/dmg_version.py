"""Read-only probe: which macOS version is inside an Apple UDIF recovery image (BaseSystem.dmg)?

Parses the UDIF 'koly' trailer and the blkx table, reports the chunk compression types, and,
for zlib chunks (type 0x80000005), streams the decompressed data looking for the
SystemVersion.plist ProductVersion / ProductBuildVersion strings.
Usage: python -I dmg_version.py <BaseSystem.dmg>
"""
import plistlib
import re
import struct
import sys
import zlib
from collections import Counter
from pathlib import Path

ZLIB, LZFSE, ZERO, RAW, IGNORE, COMMENT, END = 0x80000005, 0x80000007, 0, 1, 2, 0x7FFFFFFE, 0xFFFFFFFF
VERSION_RE = re.compile(rb"<key>Product(Build)?Version</key>\s*<string>([0-9A-Za-z.]+)</string>")


def read_koly(f) -> dict:
    f.seek(-512, 2)
    trailer = f.read(512)
    if trailer[:4] != b"koly":
        raise ValueError("not a UDIF image (no koly trailer)")
    data_off, data_len = struct.unpack(">QQ", trailer[0x18:0x28])
    xml_off, xml_len = struct.unpack(">QQ", trailer[0xD8:0xE8])
    f.seek(xml_off)
    return {"data_off": data_off, "plist": plistlib.loads(f.read(xml_len))}


def chunks(mish: bytes):
    count = struct.unpack(">I", mish[0xC8:0xCC])[0]
    for i in range(count):
        e = mish[0xCC + 40 * i: 0xCC + 40 * (i + 1)]
        ctype, _comment, _sec, _nsec, comp_off, comp_len = struct.unpack(">IIQQQQ", e)
        yield ctype, comp_off, comp_len


def main() -> None:
    path = Path(sys.argv[1])
    found = {}
    with path.open("rb") as f:
        info = read_koly(f)
        parts = info["plist"]["resource-fork"]["blkx"]
        types = Counter()
        for part in parts:
            for ctype, _o, _l in chunks(part["Data"]):
                types[hex(ctype)] += 1
        print("partitions:", [p.get("Name", "")[:40] for p in parts])
        print("chunk types:", dict(types))
        for part in parts:
            for ctype, off, length in chunks(part["Data"]):
                if ctype != ZLIB:
                    continue
                f.seek(info["data_off"] + off)
                try:
                    raw = zlib.decompress(f.read(length))
                except zlib.error:
                    continue
                for m in VERSION_RE.finditer(raw):
                    key = "ProductBuildVersion" if m.group(1) else "ProductVersion"
                    found.setdefault(key, set()).add(m.group(2).decode())
                if "ProductVersion" in found and "ProductBuildVersion" in found:
                    break
    print("found:", {k: sorted(v) for k, v in found.items()} or "nothing (compression not zlib or plist not reached)")


if __name__ == "__main__":
    main()
