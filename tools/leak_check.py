"""Fail when a file meant for git holds something private.

    git ls-files -z --cached --others --exclude-standard | python -I tools/leak_check.py <repo> [<files>]

Reads NUL-separated file names (relative to <repo>) on standard input and reports each file
  * that holds a value identifying this Mac (serial numbers, MLB, ROM, UUIDs, MAC addresses,
    ApECID), found by comparing with the real config*.plist files in the build folders that git
    ignores, or a value identifying this PC (serial numbers, UUID, network card addresses,
    computer name; asked from Windows), in the usual spellings: any letter case, hex with or
    without separators, raw bytes, base64, and UTF-16 as Windows PowerShell writes text;
  * that holds an e-mail address, a private key or an access token;
  * whose name must stay out of git (any config.plist or Info.plist, anything in itlwm.kext).
The files are read from <files> when given (.githooks/pre-commit passes a copy of what is staged),
else from <repo>. Prints file names and the kind of problem, never the private value.
Exit status 1 if anything is found, 2 if no file names arrived (git failed upstream).

The saved Wi-Fi name and password are not compared: they live only in the Wi-Fi file on the
stick, which this project never reads, and that file cannot enter git (its name is refused).
"""
import base64
import os
import plistlib
import re
import subprocess
import sys
import uuid
from pathlib import Path
from xml.parsers.expat import ExpatError

sys.path.insert(0, str(Path(__file__).resolve().parent))
import redact_config  # noqa: E402  (same folder: the one definition of what identifies this Mac)

REAL_CONFIG_DIRS = ("stick", "stick-update", "EFI-build", "backup")
EMAIL = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
SECRET = re.compile(
    rb"-----BEGIN [A-Z ]*PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{36,}|\bgithub_pat_\w{20,}"
    rb"|\bsk-[A-Za-z0-9_-]{20,}|\bAKIA[0-9A-Z]{16}\b|\bxox[abprs]-[A-Za-z0-9-]{10,}"
)
SEPARATORS = re.compile(r"[-_.: ]")
MIN_LENGTH = 6  # shorter values and base64 runs turn up by chance
LARGE_INT = 1 << 24  # from here on an integer is also searched for in hex
PC_KINDS = ("BIOS serial number", "mainboard serial number", "product serial number", "system UUID",
            "disk serial number", "network adapter address", "computer name", "account full name")
GENERIC = {"default string", "to be filled by o.e.m.", "system serial number", "base board serial number",
           "chassis serial number", "not applicable", "not specified", "none", "invalid"}
PC_QUERY = r"""
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
function Out-Value([string]$Kind, $Values) {
    foreach ($value in @($Values)) { if ("$value".Trim()) { "$Kind`t$("$value".Trim())" } }
}
$product = Get-CimInstance Win32_ComputerSystemProduct
Out-Value 'BIOS serial number' (Get-CimInstance Win32_BIOS).SerialNumber
Out-Value 'mainboard serial number' (Get-CimInstance Win32_BaseBoard).SerialNumber
Out-Value 'product serial number' $product.IdentifyingNumber
Out-Value 'system UUID' $product.UUID
Out-Value 'disk serial number' (Get-CimInstance Win32_DiskDrive).SerialNumber
Out-Value 'disk serial number' (Get-PhysicalDisk).SerialNumber
Out-Value 'disk serial number' (Get-PhysicalDisk).AdapterSerialNumber
Out-Value 'network adapter address' (Get-CimInstance Win32_NetworkAdapter -Filter 'PhysicalAdapter = TRUE').MACAddress
Out-Value 'computer name' $env:COMPUTERNAME
$me = Get-CimInstance Win32_UserAccount -Filter "LocalAccount = TRUE AND Name = '$env:USERNAME'"
if ($me.FullName -ne $env:USERNAME) { Out-Value 'account full name' $me.FullName }
"""


def is_forbidden(name: str) -> bool:
    parts = name.replace("\\", "/").lower().split("/")
    return parts[-1] in ("config.plist", "info.plist") or "itlwm.kext" in parts


def base64_forms(value: bytes) -> set:
    """Base64 text holding `value`: on its own, and inside longer data at each of the 3 alignments."""
    forms = {base64.b64encode(value).rstrip(b"=")}
    for offset, skip in ((0, 0), (1, 2), (2, 3)):  # leading characters that mix in the bytes before
        encoded = base64.b64encode(bytes(offset) + value)
        core = encoded[skip:8 * (offset + len(value)) // 6]  # and none that mix in the bytes after
        if len(core) >= MIN_LENGTH:
            forms.add(core)
    return forms


def text_forms(value) -> set:
    """Lower-case text spellings of a value."""
    if isinstance(value, bytes):
        return {value.hex()} | {value.hex(separator) for separator in ":- ."}
    if isinstance(value, int):
        return {str(value), format(value, "x")} if value >= LARGE_INT else {str(value)}
    text = str(value).lower()
    forms = {text}
    bare = SEPARATORS.sub("", text)
    if len(bare) >= MIN_LENGTH:
        forms.add(bare)
    if redact_config.UUID_SHAPE.fullmatch(text):
        forms.add(uuid.UUID(text).bytes_le.hex())  # how EFI and SMBIOS tables store a UUID
    return forms


def spellings(value) -> tuple:
    """(lower-case needles, exact needles): the ways a value could be written in a file."""
    texts = text_forms(value)
    lower = {text.encode() for text in texts} | {text.encode("utf-16-le") for text in texts}
    exact = set()
    if isinstance(value, bytes):
        exact = {value} | base64_forms(value)
    elif isinstance(value, str) and redact_config.UUID_SHAPE.fullmatch(value):
        for raw in (uuid.UUID(value).bytes, uuid.UUID(value).bytes_le):
            exact |= {raw} | base64_forms(raw)
    return tuple(sorted(lower)), tuple(sorted(exact))


def real_values(root: Path) -> dict:
    """{spellings: what it is} for this Mac's identity values, read from the ignored build folders."""
    values = {}
    for top in REAL_CONFIG_DIRS:
        if not (root / top).is_dir():
            continue
        for path in sorted((root / top).rglob("config*.plist")):
            try:
                cfg = plistlib.loads(path.read_bytes())
            except (ValueError, ExpatError) as err:  # InvalidFileException is a ValueError
                print(f"note: could not read {path.relative_to(root).as_posix()} ({type(err).__name__})")
                continue
            for key, value in redact_config.identity_values(cfg):
                values.setdefault(spellings(value), f"this Mac's {key}")
    return values


def parse_pc_values(text: str) -> list:
    """(kind, value) pairs from PC_QUERY's output, without the placeholders board makers leave in."""
    found = []
    for line in text.lstrip("﻿").splitlines():
        kind, _, value = line.partition("\t")
        value = value.strip().rstrip(".")  # Windows ends NVMe disk serial numbers with a dot
        bare = SEPARATORS.sub("", value)
        if kind not in PC_KINDS or len(bare) < MIN_LENGTH or len(set(bare.lower())) == 1 or value.lower() in GENERIC:
            continue
        if kind != "network adapter address":
            found.append((kind, value))
        elif re.fullmatch(r"[0-9A-Fa-f]{12}", bare):  # searched as bytes, so every MAC spelling counts
            found.append((kind, bytes.fromhex(bare)))
    return list(dict.fromkeys(found))


def this_pc_values() -> list:
    """This PC's serial numbers, UUID, network card addresses and names, asked from Windows.
    Prints nothing but a note when Windows PowerShell cannot answer."""
    if os.name != "nt":
        return []
    script = base64.b64encode(PC_QUERY.encode("utf-16-le")).decode("ascii")
    command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand", script]
    try:
        done = subprocess.run(command, capture_output=True, timeout=120, check=False)
    except (OSError, subprocess.TimeoutExpired) as err:
        print(f"note: could not ask Windows for this PC's serial numbers ({type(err).__name__})")
        return []
    if done.returncode != 0:
        print(f"note: could not ask Windows for this PC's serial numbers (exit status {done.returncode})")
        return []
    return parse_pc_values(done.stdout.decode("utf-8", errors="replace"))


def problems_in(root: Path, name: str, values: dict) -> list:
    if is_forbidden(name):
        return [f"FORBIDDEN {name}: this kind of file stays out of git"]
    path = root / name
    if not path.is_file():
        return []
    data = path.read_bytes()
    lower = data.lower()
    found = [f"PRIVATE {name}: holds {what}" for (lower_needles, exact_needles), what in values.items()
             if any(n in lower for n in lower_needles) or any(n in data for n in exact_needles)]
    if EMAIL.search(data):
        found.append(f"PRIVATE {name}: holds an e-mail address")
    if SECRET.search(data):
        found.append(f"SECRET {name}: holds what looks like a private key or access token")
    return list(dict.fromkeys(found))


def check(root: Path, names: list, files_root: Path | None = None, pc_values: list | tuple = ()) -> int:
    """Report private content in the named files; 0 clean, 1 found, 2 nothing to check."""
    if not names:
        print("leak check: no file names on standard input (did git fail?)")
        return 2
    values = real_values(root)
    if not values:
        print("note: no real config.plist in the build folders; skipped the comparison with this Mac's identity")
    for kind, value in pc_values:
        values.setdefault(spellings(value), f"this PC's {kind}")
    source = root if files_root is None else files_root
    problems = [line for name in names for line in problems_in(source, name, values)]
    for line in problems:
        print(line)
    print(f"leak check: {len(names)} files, {len(values)} private values compared, {len(problems)} problems")
    return 1 if problems else 0


def main() -> int:
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    names = [raw.decode("utf-8") for raw in sys.stdin.buffer.read().split(b"\0") if raw]
    files_root = Path(sys.argv[2]) if len(sys.argv) == 3 else None
    return check(Path(sys.argv[1]), names, files_root, this_pc_values() if names else [])


if __name__ == "__main__":
    sys.exit(main())
