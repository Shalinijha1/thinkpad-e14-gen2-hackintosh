"""Write copies of the boot setups' config.plist without this Mac's identity, for git.

    python -I tools/redact_config.py <repo>

Reads <repo>/stick-update/Boot-setups/<setup>/config.plist (written by build_speedup.py) and
writes <repo>/config/<setup>.plist: the same settings, with every value that identifies this
Mac replaced, wherever it sits (serial numbers, MLB, ROM and UUIDs in PlatformInfo or NVRAM, a
network card's MAC address in DeviceProperties, and Misc > Security > ApECID).
OpenCore needs the real values to start macOS, so these copies are for reading and comparing,
not for booting. Never prints the values it replaces.
"""
import plistlib
import re
import sys
from pathlib import Path

# the last key of a value's path; "serialnumber$" and not "serial", which would take in switches
# such as Kernel > Quirks > CustomPciSerialDevice
IDENTITY_KEY = re.compile(
    r"serialnumber$|^(system|sm)?uuid$|^mlb$|^rom$|^apecid$|^system-id$|^(local-)?mac-address$", re.IGNORECASE)
UUID_SHAPE = re.compile(r"[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}")
ZERO_UUID = "00000000-0000-0000-0000-000000000000"
SOURCE = Path("stick-update") / "Boot-setups"
TARGET = Path("config")


def is_identity(path: tuple) -> bool:
    """True for a value that identifies this Mac, given its key path in config.plist."""
    keys = [key for key in path if isinstance(key, str)]
    return bool(keys) and bool(IDENTITY_KEY.search(keys[-1]))


def leaves(node, path: tuple = ()):
    """Yield (key path, value) for every value that is neither a dict nor a list."""
    if isinstance(node, dict):
        for key, value in node.items():
            yield from leaves(value, path + (key,))
    elif isinstance(node, list):
        for index, value in enumerate(node):
            yield from leaves(value, path + (index,))
    else:
        yield path, node


def placeholder(value):
    """A value of the same type and shape that identifies nothing."""
    if isinstance(value, bool):  # a switch, not an identity (bool is a kind of int in Python)
        return value
    if isinstance(value, bytes):
        return bytes(len(value))
    if isinstance(value, int):
        return 0
    if isinstance(value, str):
        return ZERO_UUID if UUID_SHAPE.fullmatch(value) else "REDACTED"
    return value


def redact(node, path: tuple = ()):
    """A copy of node with every identity value replaced; node itself is not changed."""
    if isinstance(node, dict):
        return {key: redact(value, path + (key,)) for key, value in node.items()}
    if isinstance(node, list):
        return [redact(value, path + (index,)) for index, value in enumerate(node)]
    return placeholder(node) if is_identity(path) else node


def identity_values(cfg: dict) -> list:
    """(key, value) for each identity value worth searching for: real, not a placeholder or a switch."""
    found = []
    for path, value in leaves(cfg):
        if not is_identity(path) or isinstance(value, bool) or value == placeholder(value):
            continue
        key = [part for part in path if isinstance(part, str)][-1]
        if isinstance(value, (str, bytes)) and len(value) >= 4:
            found.append((key, value))
        elif isinstance(value, int) and value >= 1000:
            found.append((key, value))
    return found


def write_all(repo: Path) -> list:
    """Write config/<setup>.plist for every boot setup; return the paths written."""
    sources = sorted((repo / SOURCE).glob("*/config.plist"))
    if not sources:
        raise SystemExit(f"no boot setups in {repo / SOURCE}: run tools/build_speedup.py first")
    target = repo / TARGET
    target.mkdir(exist_ok=True)
    written = []
    for source in sources:
        cfg = plistlib.loads(source.read_bytes())
        out = target / f"{source.parent.name}.plist"
        clean = redact(cfg)
        if identity_values(clean):  # cannot happen while redact() and identity_values() agree
            raise SystemExit(f"{source}: identity values survived redaction; nothing written")
        out.write_bytes(plistlib.dumps(clean, sort_keys=False))
        print(f"{out.relative_to(repo).as_posix()}: {len(identity_values(cfg))} identity values replaced")
        written.append(out)
    return written


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    write_all(Path(sys.argv[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
