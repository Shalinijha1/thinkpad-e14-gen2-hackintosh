"""One compact block per OpenCore log: menu entries, default, chosen entry, kernel version, how far it got."""
import re, sys
from pathlib import Path

PRIVATE = re.compile(r"Serial|MLB|SystemUUID|\bROM\b", re.I)
for path in sorted(Path(sys.argv[1]).glob("opencore-*.txt")):
    text = path.read_bytes().replace(b"\0", b"").decode("ascii", "replace")
    lines = [l for l in text.splitlines() if not PRIVATE.search(l)]
    entries = [m.group(1) for l in lines if (m := re.search(r"OCB: Registering entry (.+?) \[", l))]
    chosen = [m.group(1) for l in lines if (m := re.search(r"OCB: Should boot from (.+)$", l))]
    default = [l.split("OCB: ", 1)[1] for l in lines if re.search(r"OCB: .*([Dd]efault|BootNext|efi-boot-device)", l)]
    kernel = sorted({m.group(0) for l in lines if (m := re.search(r"(?:Read kernel version|kernel version) [0-9][^ ]*( \([0-9]+\))?", l))})
    exitbs = any("EXITBS:START" in l for l in lines)
    last = next((l for l in reversed(lines) if l.strip()), "")
    print(f"== {path.name}")
    print("   entries :", " | ".join(entries) or "-")
    for d in default[:4]:
        print("   default?:", d[:150])
    print("   booted  :", " || ".join(c[:90] for c in chosen) or "-")
    print("   kernel  :", ", ".join(kernel) or "-", "| EXITBS reached:", exitbs)
    print("   last    :", re.sub(r"^\d{2}:\d{3} \d{2}:\d{3} ", "", last)[:150])
