# macOS next to Windows on a ThinkPad E14 Gen 2

A reversible dual boot. Windows 11 stays the laptop's own system and starts when no key is
pressed. macOS 15.8 (Sequoia) lives in its own partition of the internal SSD and starts with
[OpenCore](https://github.com/acidanthera/OpenCorePkg) 1.0.8, either from the laptop's own EFI
partition (F12 at the Lenovo logo, then "macOS (OpenCore)") or from the USB stick. `INTERNAL-BOOT`
choice 2 takes the laptop's copy away again; with that copy gone and the stick unplugged, the
laptop is a plain Windows laptop. Built only from official releases (Apple's recovery image,
acidanthera and the driver authors' GitHub releases), each checked against a published or
recorded SHA-256.

## Machine

| Part | Detail |
|---|---|
| Laptop | Lenovo ThinkPad E14 Gen 2 (20TA) |
| Processor | Intel Core i3-1115G4, Tiger Lake, 2 cores / 4 threads |
| Graphics | Intel UHD Graphics, 48 EU |
| Memory | 8 GB DDR4-3200 in the only SO-DIMM slot |
| SSD | Samsung PM991a NVMe: Windows (partition 3), macOS APFS (partition 4) |
| Stick | SanDisk Cruzer Blade, FAT32: OpenCore, macOS Recovery, helpers |

## State on 11 December 2026

| Area | State |
|---|---|
| Starting macOS from the stick | works; boot setup 1-fast is live |
| macOS 15.8 on the internal SSD | installed and running |
| Graphics acceleration (WhateverXe 0.8.7, experimental) | on the stick; switched on by running `speedup.sh` three times on the Mac |
| Speed check against Windows, app check | new in `speedup.sh`; they run once graphics acceleration is on |
| Wi-Fi (itlwm 2.3.0 + HeliPort) | saved on the stick with `SET-WIFI` |
| Starting macOS without the stick (`INTERNAL-BOOT`) | on the laptop since 11 December (choice 3, setup 1-fast): every file checked against the stick, "macOS (OpenCore)" last in the start order, Windows Boot Manager first; the first start from F12 not tried yet |
| Bluetooth, brightness keys, USB map | not done yet |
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
  INTERNAL-BOOT.cmd, tools/internal-boot.ps1   Windows: puts OpenCore on the laptop's EFI partition
                      and "macOS (OpenCore)" in the F12 menu, or takes both away again
  Speed-test/         cpubench.pl and its result in Windows, for the speed check
  SPEED-UP.txt, README-FIRST.txt, GUIDE.html   step-by-step instructions
config/             the three boot setups' config.plist, with this Mac's identity redacted
acpi/               SSDT patches for this laptop (sources and compiled), after the OpenCorePkg samples
docs/               plan and history, stage-1 steps, the speed-up guide (published as a page)
tools/              build, verify, redact, leak check, diagnostics (Python 3, standard library)
tests/              helper tests with stub macOS commands, tool unit tests, Wi-Fi and INTERNAL-BOOT tests
.githooks/          pre-commit: refuses a commit whose staged files hold something private
third-party.sha256  SHA-256 of every official download used for the stick
LICENSE             MIT, for this project's own files
LICENSES/           OpenCorePkg's BSD-3-Clause notice, for config/ and acpi/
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

## Start macOS without the stick

Double-click `INTERNAL-BOOT` on the stick in Windows and click Yes when Windows asks for
administrator rights. It shows where things are, then:

- **1** copies the stick's `EFI\OC` (OpenCore, its settings, drivers and kexts; about 35 MB) to
  `EFI\OC` on the laptop's own EFI partition, checks every byte, and adds "macOS (OpenCore)" to
  the end of the F12 menu. Windows Boot Manager stays first: with no key pressed the laptop
  starts Windows; F12 at the Lenovo logo picks macOS. Run it again after a change on the stick
  (BOOT-SETUP, a new kext): it copies only what changed and puts a lost menu entry back.
- **2** takes the entry and the laptop's `EFI\OC` away again.
- **3** is 1 for a laptop whose EFI partition already has an `EFI\OC` that INTERNAL-BOOT did not
  make (one copied there by hand from macOS, for example). It first copies that folder, hidden
  files included, to `Windows-EFI-backup\OpenCore-found-on-laptop-<date>` on the stick and checks
  every byte; only then does it delete it from the laptop and carry on as 1. To put the old folder
  back: press 2, then as administrator `mountvol S: /S`, `robocopy <saved folder> S:\EFI\OC /E`
  and `mountvol S: /D`.

It changes nothing when it lacks administrator rights, when BitLocker is not off (or Windows
cannot tell), when the stick is incomplete, when the stick's boot setup writes a log file at
every start (setup 3) or lets OpenCore change the start order (`LauncherOption` other than
`Disabled`), when the partition is not the one Windows starts from or sits on a USB disk, when
an `EFI\OC` there was not made by INTERNAL-BOOT (1 and 2; 3 saves it first), or when less than
20 MB would stay free for Windows' updates. It never changes `EFI\Microsoft` or `EFI\Boot`.

Before each change to the start menu it saves Windows' boot configuration (the BCD store, with
`bcdedit /export`) in `Windows-EFI-backup\` on the stick; `bcdedit /import <that file>`, as
administrator, puts it back. Leave out `/clean` there: Microsoft describes PCs whose firmware
menu stopped opening after `/import /clean`. When a step fails, INTERNAL-BOOT takes away what it
had just made (a new copy, a half-made entry) and names anything it could not take back.

To see the start order yourself, run `bcdedit /enum {fwbootmgr}` as administrator and read
`displayorder` from top to bottom. `bcdedit /enum firmware` lists the same entries in another
order, so it does not show which one starts first.

It never shows an entry's id, because Windows makes them from the network card's address; for
the same reason the saved BCD files stay on the stick and never go into this repository. The
saved Wi-Fi settings are part of `EFI\OC`, so they are then on the laptop's EFI partition too.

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
  redaction, the leak check, SET-WIFI and INTERNAL-BOOT (with a made-up `bcdedit` and EFI
  partition, so no test touches the real start menu). The helper tests run its awk and sed as `gawk --posix` and
  `sed --posix`, the closest stand-ins on Windows for macOS's BWK awk and BSD sed; the first
  real run on the Mac is the final check, and its report shows what macOS printed.
- Honest results: a check that cannot run says so; nothing is reported as working before it
  has been seen working.

## Licence

This project's own files are under the MIT licence (`LICENSE`). The three `config/*.plist`
files start from OpenCorePkg's `Sample.plist`, and the SSDTs in `acpi/` follow OpenCorePkg's
ACPI samples, so OpenCorePkg's BSD-3-Clause notice (`LICENSES/OpenCorePkg-BSD-3-Clause.txt`)
applies to those parts as well. The repository holds no third-party program and no Apple
software: `third-party.sha256` names the official releases to download.

## Credits

OpenCore, Lilu, VirtualSMC, AppleALC, NVMeFix, RestrictEvents and the ACPI samples: acidanthera
(BSD-3-Clause). WhateverXe and AMFIAnchor, itlwm and HeliPort, VoodooPS2, ECEnabler,
BrightnessKeys, USBToolBox, IntelBluetooth, BrcmPatchRAM and RealtekRTL8111 belong to their
authors; the exact releases are in `third-party.sha256`. Tools used along the way:
macrecovery (OpenCorePkg), which fetched Apple's recovery image from Apple; iasl (ACPICA), which
compiled the SSDTs; GenSMBIOS (CorpNewt), which made the Mac identity kept out of this
repository; SSDTTime (CorpNewt) for the ACPI work; and OpCore-Simplify (lzhoang2601,
BSD-3-Clause), whose choice of the USB reset SSDT this project follows. macOS and its recovery
image belong to Apple, and Apple licenses macOS for Apple-branded computers only: a limit this
project names rather than hides.
