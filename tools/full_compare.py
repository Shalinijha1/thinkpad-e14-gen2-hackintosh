"""Compare EVERY scalar setting in boot-relevant OpenCore sections against reference configs.

Unlike the earlier compare script (hand-picked key list, which missed AppleXcpmExtraMsrs),
this walks all keys of each section, so nothing can be skipped by omission.

Usage: python -I full_compare.py <ours.plist> <ref.plist> [<ref.plist> ...]
Reference files are untrusted data: parsed with plistlib only, never executed.
Never prints PlatformInfo (serials, MLB, UUID, ROM).
"""
import plistlib
import sys
from collections import Counter
from pathlib import Path

SECTIONS = [
    ("Booter", "Quirks"),
    ("Kernel", "Quirks"),
    ("Kernel", "Scheme"),
    ("Kernel", "Emulate"),
    ("UEFI", "Quirks"),
    ("UEFI", "Output"),
    ("UEFI", "APFS"),
    ("UEFI", "Input"),
    ("UEFI", "ProtocolOverrides"),
    ("UEFI", "AppleInput"),
    ("Misc", "Boot"),
    ("Misc", "Security"),
    ("Misc", "Debug"),
]
APPLE_NVRAM = "7C436110-AB2A-4BBB-A880-FE41995C9F82"


def norm(value):
    if isinstance(value, bytes):
        return value.hex().upper()
    return value


def load(path: Path):
    try:
        return plistlib.loads(path.read_bytes())
    except Exception as exc:  # untrusted input
        print(f"skip {path.name}: unreadable ({type(exc).__name__})")
        return None


def scalars(cfg: dict) -> dict:
    out = {}
    for top, sub in SECTIONS:
        section = cfg.get(top, {}).get(sub, {})
        if not isinstance(section, dict):
            continue
        for key, value in section.items():
            if isinstance(value, (bool, int, str, bytes)) and not key.startswith("#"):
                out[f"{top}.{sub}.{key}"] = norm(value)
    nv = cfg.get("NVRAM", {}).get("Add", {}).get(APPLE_NVRAM, {})
    for key in ("csr-active-config", "prev-lang:kbd"):
        if key in nv:
            out[f"NVRAM.{key}"] = norm(nv[key])
    for key in ("WriteFlash", "LegacyOverwrite", "LegacySchema"):
        if key in cfg.get("NVRAM", {}) and isinstance(cfg["NVRAM"][key], bool):
            out[f"NVRAM.{key}"] = cfg["NVRAM"][key]
    gen = cfg.get("PlatformInfo", {})
    for key in ("UpdateDataHub", "UpdateNVRAM", "UpdateSMBIOS", "UpdateSMBIOSMode", "Automatic", "CustomMemory"):
        if key in gen:
            out[f"PlatformInfo.{key}"] = norm(gen[key])
    return out


def main() -> None:
    ours_path, ref_paths = Path(sys.argv[1]), [Path(p) for p in sys.argv[2:]]
    ours = scalars(load(ours_path))
    refs = {}
    for path in ref_paths:
        cfg = load(path)
        if cfg is not None:
            refs[path.stem] = scalars(cfg)
    print(f"references read: {len(refs)}")
    keys = sorted(set(ours) | {k for r in refs.values() for k in r})
    for key in keys:
        dist = Counter(str(r[key]) for r in refs.values() if key in r)
        if not dist:
            continue
        mine = str(ours.get(key, "<absent>"))
        top_val, _ = dist.most_common(1)[0]
        total = sum(dist.values())
        flag = "OK " if mine == top_val or dist.get(mine, 0) >= total / 2 else "DIFF"
        if flag == "DIFF" or len(dist) > 1:
            detail = ", ".join(f"{v}:{n}" for v, n in dist.most_common())
            print(f"{flag} {key}: ours={mine} | refs({total}) {detail}")
    print("--- keys where ours differs from the majority, with the refs that agree with us:")
    for key in keys:
        dist = Counter(str(r[key]) for r in refs.values() if key in r)
        if not dist:
            continue
        mine = str(ours.get(key, "<absent>"))
        if dist.get(mine, 0) < sum(dist.values()) / 2:
            agreeing = [name[:28] for name, r in refs.items() if str(r.get(key)) == mine]
            print(f"  {key}: ours={mine}; agreeing={agreeing}")


if __name__ == "__main__":
    main()
