"""Stage the attempt-5 USB stick in <repo>/stick, or verify a copy of it.

Usage:
  python -I tools/stage_stick.py build  <repo>
  python -I tools/stage_stick.py verify <stick-root>    (for example D:\\)

build makes <repo>/stick from scratch (nothing outside the workspace is touched):
  EFI/                      copy of EFI-build/EFI; config.plist is the checked installer profile
  com.apple.recovery.boot/  macOS 15.6.1 recovery (recovery-new) + .contentDetails picker label
  Post-install/             post-install profile + HDEF class-code, WhateverXe Graphics pkg, HeliPort
  files from stick-src/     SET-WIFI.cmd, tools/set-wifi.ps1, mac-check.sh, README-FIRST.txt, GUIDE.html
  MANIFEST.sha256           SHA-256 of every file above
and checks that the firmware boot files exist, that every enabled ACPI / driver / kext / tool path
of both profiles exists and that text files carry the line endings their programs need.
verify re-hashes every file listed in <stick-root>/MANIFEST.sha256 and lists extra files. On Windows
it reads straight from the device (FILE_FLAG_NO_BUFFERING), so a faulty stick cannot hide behind
Windows' file cache. BOOT-SETUP.cmd and speedup.sh switch boot setups by copying one setup's four
files over the live ones, so the live files may match any setup in Boot-setups/; verify names it.
Never prints PlatformInfo (serial numbers).
"""
import ctypes
import functools
import hashlib
import os
import plistlib
import re
import shutil
import sys
from pathlib import Path

PICKER_LABEL = b"Install macOS from USB"
HDEF_PATH = "PciRoot(0x0)/Pci(0x1f,0x3)"
HDA_CLASS_CODE = bytes.fromhex("00030400")  # PCI class 0x040300 (HD Audio), little-endian
APPLE_NVRAM = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
CRLF_SUFFIXES = {".cmd", ".ps1", ".txt"}
LF_SUFFIXES = {".sh"}
ASCII_SUFFIXES = {".cmd", ".ps1", ".sh", ".txt"}
MANIFEST = "MANIFEST.sha256"
WIFI_PLIST = "EFI/OC/Kexts/itlwm.kext/Contents/Info.plist"
SKIP_DIRS = {"System Volume Information"}
WEX_PKG = "WhateverXe-Graphics-0.4.6.pkg"
LIVE_PATHS = {  # file in a Boot-setups/<setup> folder -> the live copy that the firmware starts
    "BOOTx64.efi": "EFI/BOOT/BOOTx64.efi",
    "OpenCore.efi": "EFI/OC/OpenCore.efi",
    "OpenRuntime.efi": "EFI/OC/Drivers/OpenRuntime.efi",
    "config.plist": "EFI/OC/config.plist",
}
BOOT_FILES = (
    "EFI/BOOT/BOOTx64.efi",                     # what the F12 Boot Menu starts
    "EFI/BOOT/.contentVisibility",              # hides that file's own picker entry
    "EFI/OC/OpenCore.efi",
    "com.apple.recovery.boot/BaseSystem.dmg",
    "com.apple.recovery.boot/BaseSystem.chunklist",
    "com.apple.recovery.boot/.contentDetails",  # the picker label
)
CHUNK = 1 << 20  # a whole number of sectors and pages, as uncached reads require

# Windows API values for reading past the file cache
GENERIC_READ = 0x80000000
SHARE_READ_WRITE = 0x00000003
OPEN_EXISTING = 3
UNCACHED_SEQUENTIAL = 0x20000000 | 0x08000000  # FILE_FLAG_NO_BUFFERING | FILE_FLAG_SEQUENTIAL_SCAN
MEM_COMMIT_RESERVE = 0x00003000
MEM_RELEASE = 0x00008000
PAGE_READWRITE = 0x04
INVALID_HANDLE = ctypes.c_void_p(-1).value


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(CHUNK), b""):
            digest.update(block)
    return digest.hexdigest()


@functools.lru_cache(maxsize=1)
def kernel32():
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateFileW.restype = wintypes.HANDLE
    k32.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                                wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
    k32.ReadFile.restype = wintypes.BOOL
    k32.ReadFile.argtypes = (wintypes.HANDLE, wintypes.LPVOID, wintypes.DWORD,
                             ctypes.POINTER(wintypes.DWORD), wintypes.LPVOID)
    k32.VirtualAlloc.restype = wintypes.LPVOID
    k32.VirtualAlloc.argtypes = (wintypes.LPVOID, ctypes.c_size_t, wintypes.DWORD, wintypes.DWORD)
    k32.VirtualFree.restype = wintypes.BOOL
    k32.VirtualFree.argtypes = (wintypes.LPVOID, ctypes.c_size_t, wintypes.DWORD)
    k32.CloseHandle.restype = wintypes.BOOL
    k32.CloseHandle.argtypes = (wintypes.HANDLE,)
    return k32


def device_chunks(path: Path):
    """Yield the file's bytes as stored on the device, bypassing Windows' file cache."""
    if os.name != "nt":
        with path.open("rb") as handle:
            yield from iter(lambda: handle.read(CHUNK), b"")
        return
    from ctypes import wintypes
    k32 = kernel32()
    handle = k32.CreateFileW(str(path), GENERIC_READ, SHARE_READ_WRITE, None, OPEN_EXISTING,
                             UNCACHED_SEQUENTIAL, None)
    if handle in (None, INVALID_HANDLE):
        raise OSError(ctypes.get_last_error(), f"cannot open {path}")
    buffer = k32.VirtualAlloc(None, CHUNK, MEM_COMMIT_RESERVE, PAGE_READWRITE)  # page-aligned
    got = wintypes.DWORD()
    try:
        if not buffer:
            raise MemoryError(f"no read buffer for {path}")
        while True:
            if not k32.ReadFile(handle, buffer, CHUNK, ctypes.byref(got), None):
                raise OSError(ctypes.get_last_error(), f"read error in {path}")
            if got.value == 0:
                return
            yield ctypes.string_at(buffer, got.value)
    finally:
        if buffer:
            k32.VirtualFree(buffer, 0, MEM_RELEASE)
        k32.CloseHandle(handle)


def sha256_device(path: Path) -> str:
    digest = hashlib.sha256()
    for block in device_chunks(path):
        digest.update(block)
    return digest.hexdigest()


def all_files(root: Path) -> list:
    found = []
    for folder, dirs, files in os.walk(root):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        found.extend(Path(folder) / name for name in sorted(files))
    return found


def check_wex_hash(pkg: Path) -> None:
    sums = pkg.parent / "SHA256SUMS"
    listed = {}
    for line in sums.read_text(encoding="utf-8").splitlines():
        parts = line.split()
        if len(parts) == 2:
            listed[parts[1].lstrip("*")] = parts[0].lower()
    if listed.get(pkg.name) != sha256(pkg):
        raise SystemExit(f"{pkg.name}: SHA-256 does not match SHA256SUMS")
    print(f"{pkg.name}: SHA-256 matches the published sum")


def patch_post_install(src: Path, dst: Path) -> None:
    cfg = plistlib.loads(src.read_bytes())
    props = cfg["DeviceProperties"]["Add"]
    hdef = {**props.get(HDEF_PATH, {}), "class-code": HDA_CLASS_CODE}
    cfg["DeviceProperties"]["Add"] = {**props, HDEF_PATH: hdef}
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(plistlib.dumps(cfg, sort_keys=False))


def copy_text_sources(src_dir: Path, stick: Path) -> None:
    for path in all_files(src_dir):
        rel = path.relative_to(src_dir)
        data = path.read_bytes()
        suffix = path.suffix.lower()
        if suffix in ASCII_SUFFIXES and not data.isascii():
            raise SystemExit(f"non-ASCII character in {rel}")
        if suffix in CRLF_SUFFIXES or suffix in LF_SUFFIXES:
            data = data.replace(b"\r\n", b"\n")
        if suffix in CRLF_SUFFIXES:
            data = data.replace(b"\n", b"\r\n")
        target = stick / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)


def missing_paths(cfg: dict, oc: Path, name: str) -> list:
    problems = []
    simple = (("ACPI", cfg["ACPI"]["Add"]), ("Drivers", cfg["UEFI"]["Drivers"]), ("Tools", cfg["Misc"].get("Tools", [])))
    for folder, entries in simple:
        for entry in entries:
            if entry.get("Enabled") and not (oc / folder / entry["Path"]).is_file():
                problems.append(f"{name}: missing {folder}/{entry['Path']}")
    for entry in cfg["Kernel"]["Add"]:
        if not entry.get("Enabled"):
            continue
        bundle = oc / "Kexts" / entry["BundlePath"]
        for rel in (entry.get("PlistPath", ""), entry.get("ExecutablePath", "")):
            if rel and not (bundle / rel).is_file():
                problems.append(f"{name}: missing Kexts/{entry['BundlePath']}/{rel}")
    return problems


def show(value) -> str:
    return value.hex() if isinstance(value, bytes) else str(value)


def describe(cfg: dict, name: str) -> None:
    boot, debug = cfg["Misc"]["Boot"], cfg["Misc"]["Debug"]
    quirks, emulate = cfg["Kernel"]["Quirks"], cfg["Kernel"]["Emulate"]
    nvram = cfg["NVRAM"]["Add"].get(APPLE_NVRAM, {})
    hdef = cfg["DeviceProperties"]["Add"].get(HDEF_PATH, {})
    kexts = [e["BundlePath"].replace(".kext", "") for e in cfg["Kernel"]["Add"] if e.get("Enabled")]
    print(f"[{name}] Timeout={boot.get('Timeout')} PickerMode={boot.get('PickerMode')} "
          f"ShowPicker={boot.get('ShowPicker')} HideAuxiliary={boot.get('HideAuxiliary')}")
    print(f"[{name}] Debug Target={debug.get('Target')} DisplayLevel={hex(debug.get('DisplayLevel', 0))} "
          f"ApplePanic={debug.get('ApplePanic')} DisableWatchDog={debug.get('DisableWatchDog')}")
    print(f"[{name}] boot-args={nvram.get('boot-args')!r} csr={show(nvram.get('csr-active-config', b''))}")
    print(f"[{name}] AppleXcpmExtraMsrs={quirks.get('AppleXcpmExtraMsrs')} AppleXcpmCfgLock={quirks.get('AppleXcpmCfgLock')} "
          f"DisableIoMapper={quirks.get('DisableIoMapper')} ProvideCurrentCpuInfo={quirks.get('ProvideCurrentCpuInfo')}")
    print(f"[{name}] Cpuid1Data={show(emulate.get('Cpuid1Data', b''))} Cpuid1Mask={show(emulate.get('Cpuid1Mask', b''))}")
    print(f"[{name}] {HDEF_PATH}: " + ", ".join(f"{k}={show(v)}" for k, v in hdef.items()))
    print(f"[{name}] {len(kexts)} enabled kexts: {', '.join(kexts)}")


def write_manifest(stick: Path) -> int:
    lines = [
        "# SHA-256 of every file on this stick when Claude made it.",
        f"# SET-WIFI changes {WIFI_PLIST} on purpose, so that one line will differ afterwards.",
    ]
    files = [p for p in all_files(stick) if p.name != MANIFEST]
    lines += [f"{sha256(p)}  {p.relative_to(stick).as_posix()}" for p in files]
    (stick / MANIFEST).write_bytes(("\r\n".join(lines) + "\r\n").encode("ascii"))
    return len(files)


def build(workspace: Path) -> int:
    efi_src = workspace / "EFI-build" / "EFI"
    rec_src = workspace / "recovery-new" / "com.apple.recovery.boot"
    post_src = workspace / "EFI-build" / "Post-install" / "config-after-install.plist"
    wex = workspace / "downloads" / "graphics" / WEX_PKG
    heliport = workspace / "downloads" / "heliport" / "HeliPort.dmg"
    src_dir = workspace / "stick-src"
    for needed in (efi_src, rec_src, post_src, wex, heliport, src_dir):
        if not needed.exists():
            raise SystemExit(f"missing input: {needed}")
    check_wex_hash(wex)

    stick = workspace / "stick"
    if stick.exists():
        shutil.rmtree(stick)
    stick.mkdir()
    shutil.copytree(efi_src, stick / "EFI")
    shutil.copytree(rec_src, stick / "com.apple.recovery.boot")
    (stick / "com.apple.recovery.boot" / ".contentDetails").write_bytes(PICKER_LABEL)
    patch_post_install(post_src, stick / "Post-install" / "config-after-install.plist")
    shutil.copy2(wex, stick / "Post-install" / wex.name)
    shutil.copy2(heliport, stick / "Post-install" / heliport.name)
    copy_text_sources(src_dir, stick)

    installer_bytes = (stick / "EFI" / "OC" / "config.plist").read_bytes()
    print(f"installer config.plist identical to EFI-build: {installer_bytes == (efi_src / 'OC' / 'config.plist').read_bytes()}")
    installer = plistlib.loads(installer_bytes)
    post = plistlib.loads((stick / "Post-install" / "config-after-install.plist").read_bytes())
    describe(installer, "installer")
    describe(post, "post-install")
    oc = stick / "EFI" / "OC"
    problems = missing_paths(installer, oc, "installer") + missing_paths(post, oc, "post-install")
    problems += [f"missing boot file {rel}" for rel in BOOT_FILES if not (stick / rel).is_file()]
    if b"\r" in (stick / "mac-check.sh").read_bytes():
        problems.append("mac-check.sh has CR characters")
    if problems:
        print("\n".join(problems))
        return 1
    count = write_manifest(stick)
    total = sum(p.stat().st_size for p in all_files(stick))
    print(f"stick staged: {count} files + manifest, {total / 1e6:.1f} MB, boot files present, no missing paths")
    return 0


def check_file(root: Path, rel: str, digest: str):
    """None if the file as stored on the device matches the manifest, else a one-line problem."""
    path = root / rel
    if not path.is_file():
        return f"MISSING {rel}"
    try:
        same = sha256_device(path) == digest
    except OSError as err:
        return f"UNREADABLE {rel} ({err})"
    return None if same else f"CHANGED {rel}"


def read_manifest(text: str) -> tuple:
    """({file: sha256}, [problems]) from a manifest's text; a damaged line is a problem, not a crash."""
    expected, problems = {}, []
    for number, line in enumerate(text.splitlines(), 1):
        if not line or line.startswith("#"):
            continue
        digest, separator, rel = line.partition("  ")
        if not separator or not rel or not re.fullmatch(r"[0-9a-f]{64}", digest):
            problems.append(f"MALFORMED {MANIFEST} line {number}")
            continue
        expected[rel] = digest
    return expected, problems


def boot_setups(expected: dict) -> list:
    """Names of the Boot-setups/<setup> folders that a manifest lists."""
    return sorted({rel.split("/")[1] for rel in expected if rel.startswith("Boot-setups/") and rel.count("/") == 2})


def live_setup(root: Path, expected: dict, setups: list) -> tuple:
    """(setup whose four files are the live boot files, None), or (None, a one-line problem)."""
    digests = {}
    for live in LIVE_PATHS.values():
        if not (root / live).is_file():
            return None, f"MISSING {live}"
        try:
            digests[live] = sha256_device(root / live)
        except OSError as err:
            return None, f"UNREADABLE {live} ({err})"
    for setup in setups:
        if all(expected.get(f"Boot-setups/{setup}/{name}") == digests[live] for name, live in LIVE_PATHS.items()):
            return setup, None
    return None, "CHANGED EFI/BOOT and EFI/OC: the live boot files match no boot setup"


def verify(root: Path) -> int:
    if os.name == "nt":
        print("Reading every file straight from the device (Windows' file cache bypassed).")
    manifest = b"".join(device_chunks(root / MANIFEST))
    print(f"{MANIFEST} as stored: sha256 {hashlib.sha256(manifest).hexdigest()}")
    expected, damaged = read_manifest(manifest.decode("ascii", errors="replace"))
    setups = boot_setups(expected)
    live = {rel for rel in LIVE_PATHS.values() if rel in expected} if setups else set()
    hard, soft, unchanged = list(damaged), [], 0
    for rel, digest in expected.items():
        if rel in live:
            continue  # compared with every boot setup below
        problem = check_file(root, rel, digest)
        if problem is None:
            unchanged += 1
        else:
            (soft if problem == f"CHANGED {WIFI_PLIST}" else hard).append(problem)
    if setups:
        setup, problem = live_setup(root, expected, setups)
        if problem:
            hard.append(problem)
        else:
            unchanged += len(live)
            print(f"live boot setup: {setup}")
    present = {p.relative_to(root).as_posix() for p in all_files(root)}
    extra = sorted(present - set(expected) - {MANIFEST})
    print(f"verified {unchanged}/{len(expected)} files unchanged")
    for line in hard + [s + " (expected once SET-WIFI has saved your Wi-Fi)" for s in soft]:
        print(line)
    for rel in extra:
        print(f"EXTRA {rel}")
    return 1 if hard else 0


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in ("build", "verify"):
        raise SystemExit(__doc__)
    target = Path(sys.argv[2])
    return build(target) if sys.argv[1] == "build" else verify(target)


if __name__ == "__main__":
    sys.exit(main())
