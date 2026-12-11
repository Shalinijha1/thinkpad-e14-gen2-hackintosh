"""Turn the staged attempt-5 USB stick into the speed-up layout.

    python -I tools/build_speedup.py <repo> [timeout-seconds]

Reads <repo>/stick (the staged copy of what is on the USB stick) and writes:
  * three boot setups under Boot-setups/ (1-fast, 2-graphics, 3-old), each holding the
    four files that differ between them (BOOTx64.efi, OpenCore.efi, OpenRuntime.efi,
    config.plist);
  * setup 1-fast into the live EFI folder;
  * the helper files from <repo>/stick-src (with the Speed-test folder) and the
    official graphics uninstaller;
  * a fresh MANIFEST.sha256.
Every file that changes on the real stick is also written to <repo>/stick-update,
so only those files are copied and the stick's saved Wi-Fi settings stay untouched.
"""
import copy
import hashlib
import plistlib
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stage_stick  # noqa: E402  (my own staging helpers, same folder)

APPLE_NVRAM = stage_stick.APPLE_NVRAM
OLD_BOOT_ARGS = "-v keepsyms=1 debug=0x100 -wexoff"
FAST_BOOT_ARGS = "keepsyms=1 debug=0x100 -wexoff"
GRAPHICS_BOOT_ARGS = "keepsyms=1 debug=0x100 -allow3d -disablegfxfirmware -igfxdvmt -wex-tgl-edp-keep"
GRAPHICS_KEXTS = ("AMFIAnchor.kext", "AMFIAnchorInjector.kext", "WhateverXe.kext")
LIVE_PATHS = stage_stick.LIVE_PATHS  # file name inside a setup folder -> where it goes on the stick
ZIP_PATHS = {  # file name -> path inside the official OpenCore zip
    "BOOTx64.efi": "X64/EFI/BOOT/BOOTx64.efi",
    "OpenCore.efi": "X64/EFI/OC/OpenCore.efi",
    "OpenRuntime.efi": "X64/EFI/OC/Drivers/OpenRuntime.efi",
}
ZIP_DIGESTS = {  # published by GitHub for the acidanthera/OpenCorePkg 1.0.8 release assets
    "OpenCore-1.0.8-DEBUG.zip": "3f5f42b85703cf2c08e8dcd9245a52fb4326c9f4ef335c75b49f516cbbe131c6",
    "OpenCore-1.0.8-RELEASE.zip": "2011e8b7216ecb2645d97ea710df965947edd406846e92050b9bc4190be6d27b",
}
NEW_TEXT_FILES = (
    "BOOT-SETUP.cmd",
    "INTERNAL-BOOT.cmd",
    "tools/internal-boot.ps1",
    "speedup.sh",
    "rescue-graphics.sh",
    "SPEED-UP.txt",
    "Speed-test/cpubench.pl",
    "Speed-test/windows-result.txt",
)
LF_ONLY_FILES = ("speedup.sh", "rescue-graphics.sh", "Speed-test/cpubench.pl")  # run by macOS
UNINSTALLER = ("downloads/graphics-uninstall/uninstall.sh", "Post-install/uninstall-graphics.sh")


def zip_binaries(zip_path: Path) -> dict:
    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    if digest != ZIP_DIGESTS[zip_path.name]:
        raise SystemExit(f"{zip_path.name}: SHA-256 differs from the digest GitHub publishes")
    with zipfile.ZipFile(zip_path) as archive:
        return {name: archive.read(inner) for name, inner in ZIP_PATHS.items()}


def old_setup(stick: Path, debug_bins: dict) -> dict:
    """The files that installed macOS: from Boot-setups/3-old if built before, else the live EFI."""
    saved = stick / "Boot-setups" / "3-old"
    source = {name: (saved / name if saved.is_dir() else stick / live) for name, live in LIVE_PATHS.items()}
    files = {name: path.read_bytes() for name, path in source.items()}
    for name, data in debug_bins.items():
        if files[name] != data:
            raise SystemExit(f"old setup: {name} is not the OpenCore 1.0.8 DEBUG file")
    cfg = plistlib.loads(files["config.plist"])
    if cfg["NVRAM"]["Add"][APPLE_NVRAM]["boot-args"] != OLD_BOOT_ARGS or cfg["Misc"]["Debug"]["Target"] != 67:
        raise SystemExit("old setup: config.plist is not the attempt-5 installer config")
    return files


def make_fast(old_cfg: dict, timeout: int) -> dict:
    cfg = copy.deepcopy(old_cfg)
    cfg["Misc"]["Debug"]["Target"] = 0
    cfg["Misc"]["Debug"]["AppleDebug"] = False
    cfg["Misc"]["Boot"]["Timeout"] = timeout
    cfg["NVRAM"]["Add"][APPLE_NVRAM]["boot-args"] = FAST_BOOT_ARGS
    return cfg


def make_graphics(fast_cfg: dict) -> dict:
    cfg = copy.deepcopy(fast_cfg)
    entries = cfg["Kernel"]["Add"]
    paths = [entry["BundlePath"] for entry in entries]
    for kext in GRAPHICS_KEXTS:
        entries[paths.index(kext)]["Enabled"] = True
    if paths.index("Lilu.kext") > min(paths.index(k) for k in GRAPHICS_KEXTS):
        raise SystemExit("graphics: Lilu must load before AMFIAnchor and WhateverXe")
    cfg["NVRAM"]["Add"][APPLE_NVRAM]["boot-args"] = GRAPHICS_BOOT_ARGS
    return cfg


def text_bytes(path: Path) -> bytes:
    """Every text file on the stick is plain ASCII; .txt/.cmd/.ps1 get Windows line ends."""
    data = path.read_bytes()
    if not data.isascii():
        raise SystemExit(f"non-ASCII character in {path.name}")
    data = data.replace(b"\r\n", b"\n")
    return data.replace(b"\n", b"\r\n") if path.suffix.lower() in stage_stick.CRLF_SUFFIXES else data


def ocvalidate(tool: Path, config: Path) -> None:
    result = subprocess.run([str(tool), str(config)], capture_output=True, text=True)
    last = (result.stdout.strip().splitlines() or ["(no output)"])[-1]
    print(f"  ocvalidate {config.parent.name}: {last}")
    if result.returncode != 0:
        print(result.stdout + result.stderr)
        raise SystemExit(f"ocvalidate failed for {config}")


def build(workspace: Path, timeout: int) -> int:
    stick, overlay = workspace / "stick", workspace / "stick-update"
    zips = workspace / "downloads" / "zips"
    release = zip_binaries(zips / "OpenCore-1.0.8-RELEASE.zip")
    old = old_setup(stick, zip_binaries(zips / "OpenCore-1.0.8-DEBUG.zip"))
    old_cfg = plistlib.loads(old["config.plist"])
    fast_cfg = make_fast(old_cfg, timeout)
    setups = {
        "1-fast": {**release, "config.plist": plistlib.dumps(fast_cfg, sort_keys=False)},
        "2-graphics": {**release, "config.plist": plistlib.dumps(make_graphics(fast_cfg), sort_keys=False)},
        "3-old": old,
    }
    writes = {f"Boot-setups/{name}/{file}": data for name, files in setups.items() for file, data in files.items()}
    writes.update({LIVE_PATHS[file]: data for file, data in setups["1-fast"].items()})
    writes.update({name: text_bytes(workspace / "stick-src" / name) for name in NEW_TEXT_FILES})
    writes[UNINSTALLER[1]] = text_bytes(workspace / UNINSTALLER[0])

    if overlay.exists():
        shutil.rmtree(overlay)
    for rel, data in writes.items():
        for root in (stick, overlay):
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)

    tool = workspace / "downloads" / "extracted" / "OpenCore-1.0.8-RELEASE" / "Utilities" / "ocvalidate" / "ocvalidate.exe"
    oc = stick / "EFI" / "OC"
    problems = []
    for name in setups:
        config = stick / "Boot-setups" / name / "config.plist"
        ocvalidate(tool, config)
        cfg = plistlib.loads(config.read_bytes())
        stage_stick.describe(cfg, name)
        problems += stage_stick.missing_paths(cfg, oc, name)
    for rel in (*LF_ONLY_FILES, UNINSTALLER[1]):
        if b"\r" in (stick / rel).read_bytes():
            problems.append(f"{rel} has CR characters")
    if problems:
        print("\n".join(problems))
        return 1

    count = stage_stick.write_manifest(stick)
    shutil.copy2(stick / stage_stick.MANIFEST, overlay / stage_stick.MANIFEST)
    size = sum(p.stat().st_size for p in stage_stick.all_files(overlay))
    print(f"stick staged: {count} files + manifest; {len(writes) + 1} files to copy ({size / 1e6:.1f} MB)")
    return 0


def main() -> int:
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    timeout = int(sys.argv[2]) if len(sys.argv) == 3 else 5
    # absolute: through a relative path this deep, Windows cannot start ocvalidate.exe (error 206)
    return build(Path(sys.argv[1]).resolve(), timeout)


if __name__ == "__main__":
    sys.exit(main())
