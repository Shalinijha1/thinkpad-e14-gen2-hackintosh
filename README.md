# macOS next to Windows on a ThinkPad E14 Gen 2

A reversible dual boot. Windows 11 stays the laptop's own system. macOS 15.8 (Sequoia) lives in
its own partition of the internal SSD and starts from a USB stick with [OpenCore](https://github.com/acidanthera/OpenCorePkg) 1.0.8:
unplug the stick and the laptop is a plain Windows laptop again. Built only from official
releases (Apple's recovery image, acidanthera and the driver authors' GitHub releases), each
checked against a published or recorded SHA-256.

## Machine

| Part | Detail |
|---|---|
| Laptop | Lenovo ThinkPad E14 Gen 2 (20TA) |
| Processor | Intel Core i3-1115G4, Tiger Lake, 2 cores / 4 threads |
| Graphics | Intel UHD Graphics, 48 EU |
| Memory | 8 GB DDR4-3200 in the only SO-DIMM slot |
| SSD | Samsung PM991a NVMe: Windows (partition 3), macOS APFS (partition 4) |
| Stick | SanDisk Cruzer Blade, FAT32: OpenCore, macOS Recovery, helpers |

## State on 10 December 2026

| Area | State |
|---|---|
| Starting macOS from the stick | works; boot setup 1-fast is live |
| macOS 15.8 on the internal SSD | installed and running |
| Graphics acceleration (WhateverXe 0.8.7, experimental) | on the stick; switched on by running `speedup.sh` three times on the Mac |
| Speed check against Windows, app check | new in `speedup.sh`; they run once graphics acceleration is on |
| Wi-Fi (itlwm 2.3.0 + HeliPort) | saved on the stick with `SET-WIFI` |
| Bluetooth, brightness keys, USB map, OpenCore on the internal disk | not done yet |
| System Integrity Protection | partly relaxed in all three setups (`csr-active-config` 0x803), as since the install |
| Windows 11 | unchanged |

What macOS on this laptop cannot do, whatever the settings: run apps made only for Apple's own
chips (M1 or later), iPhone and iPad apps, Apple Intelligence, or apps that need macOS 26; play
films protected against copying in Safari or the TV app. Details: `docs/speedup-guide.html`
(section "Honest limits").

## Layout

```
stick-src/          files copied to the stick as they are: helpers and guides
  speedup.sh          macOS helper: graphics driver in 3 runs, speed check, app check, report
  rescue-graphics.sh  macOS Recovery: removes the graphics driver if macOS no longer starts
  BOOT-SETUP.cmd      Windows: switches the stick's boot setup (1 fast, 2 graphics, 3 old)
  SET-WIFI.cmd, tools/set-wifi.ps1   Windows: saves the Wi-Fi network for itlwm on the stick
  Speed-test/         cpubench.pl and its result in Windows, for the speed check
  SPEED-UP.txt, README-FIRST.txt, GUIDE.html   step-by-step instructions
config/             the three boot setups' config.plist, with this Mac's identity redacted
acpi/               SSDT patches (sources and compiled), from the OpenCorePkg samples
docs/               plan and history, stage-1 steps, the speed-up guide (published as a page)
tools/              build, verify, redact, leak check, diagnostics (Python 3, standard library)
tests/              helper tests with stub macOS commands, tool unit tests, Wi-Fi tool test
.githooks/          pre-commit: refuses a commit whose staged files hold something private
third-party.sha256  SHA-256 of every official download used for the stick
```

Not in git, on purpose (see `.gitignore`, an allowlist): `downloads/` and `recovery-new/`
(official files, large; `third-party.sha256` pins them), `stick/`, `stick-update/`,
`EFI-build/` and `backup/` (the real EFI: `config.plist` holds this Mac's serial numbers, and the
itlwm `Info.plist` can hold Wi-Fi settings), `logs/` (boot logs) and the laptop's own DSDT.

## Commands

Run from the repository folder in Git Bash, with Python 3:

```sh
bash tools/check.sh                       # every check: privacy, syntax, tests, downloads, staged stick
bash tools/check.sh --quick               # the same without the 3-minute helper test suite
python -I tools/build_speedup.py . 5      # stick/ and stick-update/: 3 boot setups, helpers, manifest; runs ocvalidate
python -I tools/redact_config.py .        # config/<setup>.plist from the build, identity replaced
python -I tools/stage_stick.py verify D:/ # re-hash the stick from the device, bypassing Windows' file cache
git config core.hooksPath .githooks       # once per clone: the leak check runs before every commit
```

`stick-update/` holds only the files that changed, so copying it never touches the stick's saved
Wi-Fi settings. In PowerShell, after checking that D: is the SanDisk stick:

```powershell
robocopy stick-update D:\ /E /IS /IT    # exit codes 0-3 mean success
```

On the Mac, in Terminal: `sh /Volumes/*/speedup.sh` (the steps are in `stick-src/SPEED-UP.txt`).

## Rules this project keeps

- Official, verifiable sources only; no modified macOS images, no pirated software.
- Windows, its recovery and the personal files stay untouched; every change to the internal
  disk, the firmware settings or the boot order needs the owner's explicit yes.
- Nothing private in git: `tools/leak_check.py` compares every file git would hold, as it is and
  as it is staged, with this Mac's identity from the real `config.plist` and with this PC's own
  serial numbers, UUID, network card addresses and computer name (asked from Windows), in hex,
  base64 and UTF-16 spellings too, never printing them; it also looks for e-mail addresses and
  keys. The saved Wi-Fi name and password are not compared: they exist only in the Wi-Fi file
  on the stick, which this project never reads and git refuses by name.
- Tests before code: `tests/` covers the helper's screens and report, the stick check, the
  redaction and the leak check. The helper tests run its awk and sed as `gawk --posix` and
  `sed --posix`, the closest stand-ins on Windows for macOS's BWK awk and BSD sed; the first
  real run on the Mac is the final check, and its report shows what macOS printed.
- Honest results: a check that cannot run says so; nothing is reported as working before it
  has been seen working.

## Credits

OpenCore, Lilu, VirtualSMC, AppleALC, NVMeFix, RestrictEvents and the SSDT samples: acidanthera
(BSD-3-Clause). WhateverXe and AMFIAnchor, itlwm and HeliPort, VoodooPS2, ECEnabler,
BrightnessKeys, USBToolBox, IntelBluetooth, BrcmPatchRAM and RealtekRTL8111 belong to their
authors; the exact releases are in `third-party.sha256`. macOS and its recovery image belong
to Apple, and Apple licenses macOS for Apple-branded computers only: a limit this project
names rather than hides.
