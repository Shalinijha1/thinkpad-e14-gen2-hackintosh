# macOS on ThinkPad E14 Gen 2 (Intel): compatibility report and installation plan

Prepared 5 Dec 2026. Everything below comes from read-only checks on this PC and from public sources. **Nothing on the system has been changed.**

---

## 1. Verdict

| Question | Answer |
|---|---|
| Can macOS 27 (Golden Gate) run on this PC? | **No.** macOS 27 runs on Apple silicon only, and no patch changes that. |
| Newest macOS that could run here | **macOS Tahoe 26.7.x** (last Intel release). **Recommended: Sequoia 15.8.x** for stability (see §4). |
| Graphics acceleration with standard Hackintosh tools (WhateverGreen, Dortania guide, OpCore-Simplify) | **No.** The Tiger Lake Xe iGPU (8086:9A78) is listed as unsupported in every macOS version, and this laptop has no other GPU. Without acceleration macOS is too slow for daily use. |
| Graphics acceleration at all? | **Only experimentally.** WhateverXe (b00t0x, open source, BSD-3, first release Oct 2026, now v0.8.7) lists **9A78** in its device table and was tested on 48-EU Tiger Lake-U, which matches this GPU. It is two months old and still under heavy development. |
| Licence | **Conflict.** Apple's macOS licence allows installation on Apple-branded computers only. No licence-compliant way exists to run macOS natively on this ThinkPad (see §2). |
| Security | **Conflict.** The only route to acceleration needs SIP partly disabled and an AMFI bypass (see §2). |

**In short:** the hardware can boot macOS, and most parts can be made to work. Two of your own rules (respect licensing, don't bypass security protections) cannot both hold if you go ahead. You need to decide that before any further step.

---

## 2. Decisions only you can make

### 2a. Licensing
The macOS Software License Agreement permits installing and running macOS only on Apple-branded hardware. Every Hackintosh, this one included, falls outside that licence. Using only Apple's own installer images (which I would do) avoids piracy and modified images. It does not make the installation licence-compliant.

### 2b. Security protections the graphics driver requires
WhateverXe's README states these requirements:
- SIP partly disabled: `csr-active-config = 03080000` (0x803). "Full SIP is not supported."
- An AMFI bypass kext (AMFIPass 1.4.1 Mod, or the newer AMFIAnchor) loaded through OpenCore.
- A third-party signed "WhateverXe Graphics" package that installs a graphics stack into `/Library` and rebuilds the Auxiliary Kernel Collection.
- Apple Secure Boot (OpenCore `SecureBootModel`) very likely has to be `Disabled` for this setup. I'll confirm this against the docs before building.

These settings weaken macOS's security on that installation only. They do not affect Windows.

### 2c. Software trust
OpenCorePkg, Lilu, AppleALC, VirtualSMC and the other acidanthera kexts are mature and widely trusted. WhateverXe is open source and its releases are signed by GitHub Actions, but it is new, it comes from a single developer, and it adapts Apple's own Tiger Lake graphics driver binaries. Before I recommend installing the Graphics package, I need to read what it ships and where those Apple binaries come from.

---

## 3. Hardware inventory (read-only scan of this PC)

| Component | Detected | Hardware ID |
|---|---|---|
| Model | Lenovo ThinkPad E14 Gen 2 (Intel), MTM 20TAS0E300 | SUBSYS 17AA:5087 |
| BIOS/UEFI | Lenovo R1EET65W v1.65 (22 Jul 2025), UEFI, **Secure Boot already off** | — |
| CPU | Intel Core i3-1115G4, Tiger Lake-U, 2C/4T, 3.0–4.1 GHz, x64 | CPUID 0x806C1 |
| iGPU | Intel UHD Graphics (Xe-LP, 48 EU) | **8086:9A78** |
| dGPU | None | — |
| RAM | 8 GB DDR4-3200, Samsung M471A1K43DB1, **single channel** (laptop has one SO-DIMM slot, max 32 GB) | — |
| Storage | Samsung PM991a 512 GB NVMe (MZALQ512HALU), GPT | 144D:A809 |
| Partitions | ESP **100 MB** · MSR 16 MB · C: NTFS 476 GB (331 GB free) · WinRE 0.87 GB | — |
| BitLocker | Off on C: | — |
| Wi-Fi | Intel Wireless-AC 9560 (CNVi) | 8086:A0F0 |
| Bluetooth | Intel Wireless Bluetooth | USB 8087:0AAA |
| Audio | Realtek ALC257 (HDA) + Intel Smart Sound DMIC array | 10EC:0257, 8086:A0C8 |
| Ethernet | Realtek RTL8111/8168 | 10EC:8168 |
| USB | 2× Intel USB 3.10 xHCI (PCH + Type-C/TCSS), Thunderbolt 4 | 8086:A0ED, 9A13, 9A1B |
| Keyboard | PS/2 | ACPI LEN0071 |
| Touchpad/TrackPoint | ELAN (PS/2 + SMBus) | ACPI LEN2145, SMBus 8086:A0A3 |
| Camera | USB UVC | 5986:212B |
| Fingerprint | Synaptics | 06CB:00DA |
| Display | 14" 1920×1080 eDP | — |
| OS | Windows 11 Pro 26200 | — |

Not readable without administrator rights: TPM state, ESP free space, ACPI tables, and BIOS menu settings (Sleep State, Thunderbolt, VT-d).

---

## 4. Component-by-component compatibility

| Component | Expected in macOS | How | Confidence |
|---|---|---|---|
| CPU (Tiger Lake) | Works; power management via XCPM | SMBIOS **MacBookPro16,2** (Ice Lake 13" 2020, still supported by Tahoe). CPUID spoof only if the kernel needs it. `AppleXcpmCfgLock` quirk (ThinkPads lock CFG). | High |
| **iGPU 9A78** | **Experimental acceleration** | WhateverXe + WhateverXe Graphics + AMFIPass/AMFIAnchor, SIP 0x803 | **Low–medium.** 48-EU Tiger Lake-U is tested; this exact laptop is not. |
| Internal display + brightness | Probably | WhateverXe eDP; SSDT-PNLF | Medium |
| HDMI 1.4 | Probably | WhateverXe | Medium |
| USB-C DisplayPort / Thunderbolt display | Unreliable / no | Known WhateverXe issue | Low |
| Wi-Fi AC 9560 | Works, but not as native AirPort | **itlwm + HeliPort** app. (AirportItlwm has no build past Sonoma 14.4.) | High |
| Bluetooth | Works; some LE accessories can be flaky | IntelBluetoothFirmware + IntelBTPatcher + BlueToolFixup | Medium–high |
| Speakers / headphones | Should work | AppleALC; ALC257 layout IDs 11, 18, 86, 96, 97, 99, 100, 101 to test | Medium–high |
| **Internal microphone** | **No** | Connected through Intel SST DMIC, which macOS doesn't support. Use a USB or Bluetooth mic. | High (it won't work) |
| Combo-jack mic | Maybe | Depends on the layout ID | Low |
| Ethernet | Works | RealtekRTL8111 | High |
| USB ports | Works after mapping | USBToolBox (mapping can be done from Windows) + UTBMap.kext | High |
| Thunderbolt 4 devices | No hot-plug | — | High (it won't work) |
| Keyboard, Fn keys | Works | VoodooPS2Controller + BrightnessKeys | High |
| Touchpad/TrackPoint (ELAN) | Likely | VoodooPS2 ELAN support (VoodooRMI/VoodooSMBus as fallback) | Medium |
| Battery % | Works | VirtualSMC SMCBatteryManager + ECEnabler | High |
| Sleep/wake | **Uncertain** | BIOS "Sleep State → Linux" (S3, fixed since BIOS 1.43). WhateverXe sleep is only verified on MIPI-DSI devices, not Tiger Lake eDP. | Low |
| Camera | Likely | Native UVC | Medium–high |
| Fingerprint | **No** | Touch ID can't be emulated | High (it won't work) |
| NVMe PM991a | Risky | Dortania: needs NVMeFix and "may still cause boot issues". I recommend avoiding it (see §5). | — |
| DRM streaming (Apple TV+, Netflix in Safari) | No | FairPlay unsupported | High (it won't work) |

**macOS version choice:**
- **Sequoia 15.8.x (recommended).** WhateverXe supports it. It's lighter than Tahoe on a 2-core CPU with 8 GB of single-channel RAM, and it still gets Apple security updates (15.8.3, Nov 2026).
- **Tahoe 26.7.x (newest possible).** WhateverXe supports 26.7 and later, and security updates are expected until about 2028. The heavier Liquid Glass UI will cost performance on a 48-EU GPU.

---

## 5. Where to install: external SSD recommended

Install macOS on an **external USB SSD** (USB-C 10 Gb/s, 256 GB or more), not the internal disk:

1. **The ESP is only 100 MB.** The macOS installer refuses internal targets whose EFI partition is under 200 MB. Resizing the ESP on the Windows disk is the riskiest operation in the whole project.
2. **The Samsung PM991a NVMe** is on Dortania's list of known kernel-panic drives.
3. **No Windows partitions change at all.** Rollback means unplugging the drive, so the setup is fully reversible.
4. OpenCore itself starts out on a USB stick. Nothing gets written to the internal ESP or the boot order. (Changed on 11 December 2026 at the owner's request: OpenCore is now also on the internal ESP, with one F12 entry. See 11.7 and 11.8.)

Fallback if you want macOS on the internal disk: shrink C: by about 100 GB (331 GB is free) and add NVMeFix. This partitions the Windows disk and requires a full image backup first. I don't recommend it.

---

## 6. Draft OpenCore EFI (to be generated with OpCore-Simplify, then checked by hand and validated)

- **OpenCore** 1.0.8 (latest, 27 Sep 2026), RELEASE build. Validate with the matching `ocvalidate`.
- **SMBIOS:** MacBookPro16,2. Serial/MLB/UUID generated with GenSMBIOS and checked as unused on Apple's coverage site.
- **ACPI** (generated from this laptop's DSDT with SSDTTime): SSDT-PLUG, SSDT-EC-USBX, SSDT-AWAC/RTC, SSDT-PNLF, plus SSDT-GPI0/XOSI only if I2C devices need them.
- **Kexts** (in load order): Lilu → VirtualSMC (+SMCProcessor, SMCBatteryManager) → **WhateverXe** → AMFIPass Mod / AMFIAnchor → AppleALC → RealtekRTL8111 → itlwm → IntelBluetoothFirmware, IntelBTPatcher, BlueToolFixup → VoodooPS2Controller → BrightnessKeys → ECEnabler → UTBMap (+USBToolBox) → RestrictEvents. Add NVMeFix only if the internal disk is used.
- **Quirks of note:** AppleXcpmCfgLock, DisableIoMapper (or VT-d off), SecureBootModel per WhateverXe requirements, ProvideCurrentCpuInfo.
- **NVRAM:** `csr-active-config 03080000`. Install boot-args: `-v keepsyms=1 debug=0x100 alcid=11`. The verbose flags are removed after install.
- **Excluded:** WhateverGreen (WhateverXe replaces it for this GPU; to be confirmed), anything for the fingerprint reader or Thunderbolt.

---

## 7. Backup and recovery plan (before any change)

1. **Full Windows system image** to an external drive (Macrium Reflect Free or Windows "Backup and Restore (Windows 7)" system image), then verify it.
2. **Windows recovery USB** (Control Panel → "Create a recovery drive", 32 GB stick).
3. **Personal files:** confirm OneDrive sync is complete, plus a separate copy of Documents/Desktop/Pictures.
4. **BIOS:** photograph every page of current settings so they can be restored. Note: BitLocker is off, so no recovery key is at risk.
5. **Rollback path:** OpenCore on USB, macOS on external SSD. Removing both returns the PC to exactly its current state. Windows Boot Manager, the ESP and partitions stay untouched.

---

## 8. Step-by-step plan, with approval gates

| Phase | What happens | Changes your system? | Needs your approval |
|---|---|---|---|
| 0 | Read-only inventory and research | No | Done |
| 1 | Download OpenCorePkg, OpCore-Simplify, SSDTTime, USBToolBox, kexts, WhateverXe (+ read its Graphics pkg). Dump ACPI tables (admin, read-only). Build and `ocvalidate` the EFI in a folder. | No (downloads only) | **Yes: downloads + one admin prompt** |
| 2 | Backups from §7 | No | Yes (you run them) |
| 3 | BIOS: Sleep State → Linux, Thunderbolt BIOS Assist on, VT-d off (optional), confirm Secure Boot off | **Yes (firmware settings)** | **Yes.** You make the changes yourself. |
| 4 | Fetch macOS recovery image from Apple's servers (`macrecovery.py`, official images only). Write it plus OpenCore to a USB stick, which **erases that stick**. | USB stick only | **Yes** |
| 5 | Boot the USB and install macOS to the **external SSD**, which erases that SSD | External SSD only | **Yes** |
| 6 | Post-install: WhateverXe Graphics pkg, layout-ID tests, USB map, power settings | macOS only | **Yes** |
| 7 | Verification: `system_profiler SPDisplaysDataType` (Metal, VRAM), audio, Wi-Fi, BT, sleep, battery, USB per port; a 1-hour stability test | No | — |

Only verified results get reported. If acceleration fails on this GPU, I'll say so and stop there; no unaccelerated install gets presented as working.

---

## Phase 1 results (5 Dec 2026): EFI built and validated, system unchanged

**Output:** `EFI-build/EFI` (36 MB). `ocvalidate` 1.0.8 reports **"No issues found"**. Build log: `EFI-build/build-log.txt`.

**Sources** (all official GitHub releases; SHA-256 checked where the project publishes sums):
OpenCore 1.0.8 · Lilu 1.7.2 · VirtualSMC 1.3.8 · AppleALC 1.9.8 · RestrictEvents 1.1.6 · BrightnessKeys 1.0.3 · VoodooPS2 2.3.7 · BrcmPatchRAM 2.7.2 (BlueToolFixup) · RealtekRTL8111 3.0.0 · itlwm 2.3.0 · IntelBluetoothFirmware 2.4.0 · ECEnabler 1.0.6 · USBToolBox 1.2.0 · **WhateverXe 0.8.7 (checksum OK)** · AMFIAnchor 0.1.2 + AMFIAnchorInjector · HfsPlus.efi (OcBinaryData) · ACPICA iasl 20260408.

**ACPI:** the DSDT was read from the Windows registry (no admin needed) and disassembled. Three patch files (SSDTs) were written for this firmware and compiled with 0 errors:
- `SSDT-AWAC`: sets `STAS=1` under macOS. The DSDT's AWAC/RTC `_STA` methods both key off STAS, and `\_SB._INI` doesn't exist, so nothing conflicts.
- `SSDT-USBX`: the EC is already named `\_SB.PC00.LPCB.EC`, so no fake EC is needed.
- `SSDT-PNLF`: under `\_SB.PC00.GFX0`, `_UID 0x13`.

**config.plist** follows OpCore-Simplify's own rules for Tiger Lake-LP, cross-checked against its source:
- CPUID spoofed to Ice Lake `0x0706E5`; SMBIOS MacBookPro16,2 with freshly generated serials.
- Quirks: AppleXcpmCfgLock, DisableIoMapper, DevirtualiseMmio, SetupVirtualMap, ProtectUefiServices, RebuildAppleMemoryMap, SyncRuntimePermissions.
- Security: SecureBootModel Disabled, SIP `03080000`.
- Boot-args: `-v keepsyms=1 debug=0x100 -allow3d -disablegfxfirmware -igfxdvmt`.
- iGPU properties: `framebuffer-patch-enable` + `framebuffer-stolenmem 0000C003`, because Lenovo doesn't expose a DVMT setting.
- Audio: `layout-id 11` on `Pci(0x1f,0x3)`.

**Graphics package review (WhateverXe-Graphics 0.4.6, checksum OK):**
- The install scripts are short and readable. They make no network calls, install no background services, and leave the System volume and NVRAM alone. They copy drivers to `/Library` and rebuild the auxiliary kernel collection (`kmutil ... --no-authentication`).
- **Licensing finding:** the payload contains **Apple's own proprietary drivers**, e.g. `com.apple.driver.AppleIntelTGLGraphicsFramebuffer`, built on Apple internal build 20A2313, plus Apple's Metal/GL/VA bundles and `libigc-tgl.dylib`. They have been **modified and re-signed with the developer's certificate**. Apple never released or licensed these for redistribution. This adds a second licence issue on top of the macOS EULA.
- **Trust finding:** `AMFIAnchorInjector` grants *platform-level* code trust to anything signed by the developer's CA. Whoever controls that signing key could sign code that macOS on this install fully trusts.

**Still open before first boot:**
1. **USB port map:** run USBToolBox `Windows.exe` (downloaded) and plug a USB 2 and a USB 3 device into each port, then add `UTBMap.kext`.
2. **CFG lock:** check later with ControlMsrE2; `AppleXcpmCfgLock` covers it meanwhile.
3. **Backups** from §7.
4. **BIOS:** Config → Power → Sleep State = Linux.
5. **Hardware:** a USB stick (≥16 GB, will be erased) and an external SSD (will be erased).
6. **Installer:** Sequoia recovery image from Apple via OpenCore's `macrecovery.py`.

---

## Install day checklist (keep this on your phone)

**Before you start:** Windows backups are done. The BIOS has Sleep State = Linux. The external SSD holds nothing you need. Use the charger, not the battery.

1. Plug in the **SanDisk USB** and the **external SSD**. Power on and press **F12**, then pick the SanDisk.
2. The OpenCore menu appears. Choose **"macOS Installer (dmg)"**; never an entry ending in "(external)". Lots of text scrolls; that's normal.
   - **If it stops or restarts:** photograph the last screen and send it. Don't keep retrying.
3. The installer opens in "macOS Recovery". Open **Disk Utility** → **View → Show All Devices**. Select the **external SSD's top-level device** (check that the name and size match the SSD, *not* the Samsung 512 GB internal drive). Then **Erase**: Name `macOS`, Format **APFS**, Scheme **GUID Partition Map**.
4. Quit Disk Utility, choose **Reinstall macOS Sequoia**, and pick the **macOS** disk. The installer downloads macOS from Apple (Wi-Fi isn't available yet, so plug in an Ethernet cable).
5. The laptop restarts several times. **Each time, press F12 → SanDisk**, then choose **"macOS Installer"** and later **"macOS"** in the OpenCore menu.
6. **After Setup Assistant:**
   - Install `WhateverXe-Graphics-0.4.6.pkg` (copy it over from the `downloads/graphics` folder, e.g. via the USB) and restart.
   - Check *About This Mac → More Info → System Report → Graphics/Displays*: it should show Metal support and more than 8 MB of VRAM.
7. **Wi-Fi:** install the HeliPort app (OpenIntelWireless/HeliPort releases) to join Wi-Fi networks.

**To go back to Windows at any time:** unplug the USB, or pick Windows in the OpenCore or F12 menu. Windows is never modified.

---

## 9. Alternatives if you decline (licence-compliant)

- **A Mac.** A used M1 MacBook Air or M1/M2 Mac mini runs macOS 27 fully licensed, with everything working. It's the only way to get real macOS within Apple's licence.
- **A cloud Mac** (AWS EC2 Mac, MacStadium, MacinCloud) if the goal is Xcode or Mac-only apps. These run on Apple hardware, so they're licensed.
- **Linux on this ThinkPad** if the goal is a non-Windows desktop. ArchWiki reports every component of this model working, including suspend.

---

### Sources
- Dortania OpenCore Install Guide, hardware limits: https://dortania.github.io/OpenCore-Install-Guide/macos-limits.html
- Dortania GPU Buyers Guide, Intel (Tiger Lake: "Highest Supported OS: None"): https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/intel-gpu.html
- OpCore-Simplify: https://github.com/lzhoang2801/OpCore-Simplify (issue #309 on Xe iGPU)
- WhateverXe: https://github.com/b00t0x/WhateverXe, device table https://github.com/b00t0x/WhateverXe/blob/main/docs/device-selection.md
- AppleALC supported codecs: https://github.com/acidanthera/AppleALC/wiki/Supported-codecs
- Lenovo PSREF, E14 Gen 2 Intel: https://psref.lenovo.com/syspool/Sys/PDF/ThinkPad/ThinkPad_E14_Gen_2_Intel/ThinkPad_E14_Gen_2_Intel_Spec.pdf
- E14 Gen 2 "Linux" S3 sleep fixed in BIOS 1.43: https://github.com/ramaureirac/thinkpad-e14-linux/issues/19
- macOS 27 Apple silicon only / Tahoe last Intel release: https://oclp.dev/macos-27-intel

---

## 10. Option B chosen: install on the internal disk (2026-12-05)

**Disk state today, read-only (unchanged from Phase 1):** Disk 0 is a SAMSUNG MZALQ512HALU (PM991a), 476.9 GB, GPT.

| # | Partition | Size | Notes |
|---|---|---|---|
| 1 | EFI System | 100 MB | Too small for the macOS installer, which needs at least 200 MB |
| 2 | MSR | 16 MB | |
| 3 | C: NTFS | 476 GB | 328.6 GB free |
| 4 | Recovery | 888 MB | WinRE |

- BitLocker on C: appears **off** (shell property value 2).
- The firmware is UEFI.

### Stage 1: boot test, no changes to the disk
1. The user turns Secure Boot off in BIOS and sets Sleep State to Linux. These are the user's own actions.
2. Press F12, then boot the USB stick, then choose the macOS recovery entry in OpenCore.
3. Check that the installer UI loads with no kernel panic, then check Wi-Fi with `ping -c 3 apple.com` in Terminal.
4. Run `diskutil list` in Terminal and confirm the Samsung disk is listed.
5. If the system panics, photograph the screen. **Stop: Option B is not viable on this drive**, and nothing has been changed.

### Stage 2: partition changes (each needs the user's explicit approval; the user runs them as administrator)
1. Copy important personal files to cloud storage first. There is no backup drive.
2. Shrink C: by the agreed size (proposed: 100 GB).
3. In the freed space, create a new **300 MB EFI System partition** (FAT32). Run `bcdboot C:\Windows /s <letter>: /f UEFI`.
4. Reboot and **verify Windows boots from the new ESP** before going further.
5. Only then delete the old 100 MB ESP.
6. Create a placeholder partition labelled `MACOS` in the rest of the freed space. In the installer, erase only that partition, as APFS.
- Rollback: delete MACOS, extend C:. The new ESP keeps working for Windows.

### Known risks of Option B
- **PM991a:** Samsung's PM981/PM991 family has known macOS kernel panics. Stage 1 tests boot but not sustained disk writes.
- **No Windows recovery USB:** the only stick holds the macOS installer. A failed ESP step could leave Windows unbootable until it is repaired from other media.
- **Unconfirmed:** whether the macOS installer accepts an ESP that is not the disk's first partition. This is only known once the installer formats MACOS.

## 11. Attempt 2: rebuilt stick (2026-12-05, 21:20)

**Attempt 1** (release OpenCore, WhateverXe on, no USB-Reset SSDT) failed. The exact symptom wasn't captured.

**Reference EFIs compared** (GitHub, read as data, nothing run):

| Repo | Laptop / CPU | What we took from it |
|---|---|---|
| manojbarot1/lenovo-T15-Gen2-hackintosh | ThinkPad T15 Gen 2i, Tiger Lake | Booter quirks match ours; SSDT-RHUB; **installs with VESA graphics, WhateverXe only after install**; **internal Samsung PM981 panics macOS**, so they hid it and used an external SSD |
| nerdjb/lenovo-flex5-14itl05-tahoe | IdeaPad Flex 5 14ITL05, Tiger Lake | Installer boot-args with `-igfxvesa`; USB-Reset |
| cost-12/...I3-1115G4-11TH, LessPlum3393/Dell-Latitude-3420 | **i3-1115G4, UHD 9A78** (same CPU and GPU) | Ice Lake CPUID spoof; RHUB / USB-Reset |
| dwiwinarno911, Soumyo78, Kaushal-snap, xiananliu, Audrey-cn | Tiger Lake + WhateverXe | USB-Reset in 7 of 9 configs; WEX boot-args |

**Changes on the stick (validated with ocvalidate; all 58 EFI files hash-verified on the stick):**
- **OpenCore 1.0.8 DEBUG.** `Target 67`, `DisplayLevel 0x80000042`: `opencore-*.txt` is written to the stick, and `ApplePanic` saves `panic-*.txt` on the next OpenCore boot.
- **SSDT-USB-Reset** (RHUB `_STA` 0 under Darwin). Picker set to `Builtin`, `Timeout 0` (waits).
- **Installer profile:**
  - boot-args `-v keepsyms=1 debug=0x100 -wexoff`.
  - Turned off: WhateverXe, AMFIAnchor and its injector, Bluetooth, BrightnessKeys, RestrictEvents, USBToolBox.
  - Added: **NVMeFix 1.1.3**.
- **After-install profile** saved as `D:\Post-install\config-after-install.plist`. It turns WhateverXe back on and adds `-wex-tgl-edp-keep`.
- Backup of the previous build: `EFI-build/EFI-backup-before-installer-profile`.

**Risk now rated high for Option B.** The PM991a is in the same Samsung OEM family as the T15's PM981, which panics macOS. The next boot shows whether the installer can see the disk without crashing.

### 11.1 Root cause of both failed attempts (from `opencore-2026-12-05-21*.txt` on the stick)
- **The macOS installer entry was never in the menu.** With `HideAuxiliary=true`, OpenCore does not scan for recovery images (the log says `Adding fs ... (aux hidden)`; docs: recovery is auxiliary, Spacebar shows it).
- The only USB entry was the stick's own `\EFI\BOOT\BOOTX64.EFI` ("NO NAME (external)"). Choosing it chainloads OpenCore again, giving `OC: Found previous image, aborting` and then `Halting on critical error`. The user picked it at 21:24, 21:26 and 21:35.
- macOS itself has therefore **not been tried yet**.

**Fix (validated, hash-verified on the stick):**
- `HideAuxiliary=false`.
- `ResetNvramEntry.efi` driver disabled, so no "Reset NVRAM" item.
- `EFI/BOOT/.contentVisibility` = `Disabled` hides the self entry.
- `com.apple.recovery.boot/.contentDetails` = `macOS Installer`, so the entry reads "macOS Installer (dmg)".

### 11.2 Attempt 3 (2026-12-05, 23:08 to 23:53): froze at `EXITBS:START`, now fixed
**What happened:** macOS Installer was booted three times, at 23:08, 23:16 and 23:22.
- Each time, all 13 kexts loaded (`OC: Prelinked status - Success`) and the Sequoia recovery kernel was patched (Darwin 24.4.0).
- Each time it then froze after `#[EB|LOG:EXITBS:START]`, where the bootloader hands over to the macOS kernel.
- The 23:53 boot went to Windows and logged `OC: Panic log does not exist`. The kernel never got far enough to save a crash report.

**What the logs rule out:**
- Memory layout: `MAT support is 1` and `All slides are usable`.
- `DevirtualiseMmio`, which did nothing (`saved 0 KB`).
- The CPU spoof, which applied (`Patch success CPUID release`, `XcpmCfgLock patch`).

**Root cause: `Kernel → Quirks → AppleXcpmExtraMsrs` was off.**
- The ThinkPad T14 Gen 2 reference ([BrunoBBS/thinkpad-T14-Gen2-hackintosh](https://github.com/BrunoBBS/thinkpad-T14-Gen2-hackintosh), Tiger Lake, Sequoia, `docs/TWEAKS.md` §3) says that without it, "Tiger Lake hangs at `EB|#LOG:EXITBS:START`".
- It is the only boot-relevant quirk where our config differs from that working ThinkPad.
- 17 of the 19 Intel Tiger Lake configs examined turn it on. That includes every ThinkPad (T14 Gen 2 ×2, T14s Gen 2, T15 Gen 2 ×3, X1 Carbon Gen 9) and the config with the same i3-1115G4.
- OpCore-Simplify turns it on only for HEDT CPUs. The build script copied that, and the earlier comparison script didn't check this key.

**Fix:**
- `AppleXcpmExtraMsrs = true` in both profiles, the installer and the after-install one.
- ocvalidate found no issues.
- All 59 EFI files on the stick hash-match the build.
- Backups are in `EFI-build/backup-before-attempt4/`, and the attempt-3 logs are in `logs/attempt3/`.

**Also checked; no change needed:**
- **ACPI:** every path the SSDTs use exists in this laptop's DSDT (`\_SB.PC00.XHCI.RHUB`, `\_SB.PC00.GFX0`, `STAS`). The embedded controller is already named `EC`, so SSDT-EC isn't needed.
- **USB:** the stick is a SanDisk Cruzer Blade (USB 2.0) on port 3 of the PCH USB controller (8086:A0ED). That is inside macOS's 15-port limit, so the installer can reach its own files without a USB map.
- **Input:** the keyboard (LEN0071) and the ELAN touchpad (LEN2145) are PS/2 devices, which VoodooPS2 handles. A USB mouse is connected as a fallback.
- **Reserved memory:** the ReservedMemory entries in the references are disabled samples or hibernation-only, so they aren't needed for booting.
- **Internal disk** (re-read, read-only): the layout is unchanged and C: has 332.4 GB free. Shrinking C: needs administrator rights, so the shrink limit is checked in Stage 2.
- **Wi-Fi:** the Wi-Fi check moves to the install run. The stick's itlwm config has sample entries again, so the user must re-enter their Wi-Fi name and password before installing.

### 11.3 Attempt 4 never reached macOS; attempt 5 stick (2026-12-06)
**What happened:** the attempt-4 guide said never to choose an entry ending in "(external)". But OpenCore's builtin picker adds " (external)" to every entry on a removable disk and " (dmg)" to recovery images (`BuiltinPicker.c`). So the macOS entry itself read "macOS Installer (external) (dmg)". The user rightly stopped there and then erased the stick.
- The rule was my mistake. The EFI was not the problem.
- The CPU fix from §11.2 is therefore **still untested**.
- The attempt-4 OpenCore logs were erased with the stick.

**Attempt-5 stick:**
- ocvalidate reports no issues in either profile.
- 70 files plus `MANIFEST.sha256`, SHA-256 verified on the stick with uncached reads.

**Changes:**
- **Picker:**
  - `.contentDetails` is `Install macOS from USB`. The menu reads `1. Install macOS from USB (external) (dmg)` / `2. Windows`, and the guide says "press 1".
  - In the builtin picker a number key starts that entry at once.
  - `Timeout 0` is kept, so the menu waits. The default entry comes from boot variables and could be Windows, so a countdown is riskier.
  - Reconsider `Timeout` for the installer's own restarts in Stage 2.
- **Recovery:** fresh macOS 15.6.1 (24G90) recovery from Apple's servers.
  - Downloaded with macrecovery, which verified it against the chunklist.
  - OpenCore checks it again at boot (`DmgLoading Signed`).
- **SET-WIFI** (Windows tool on the stick):
  - Writes the user's network into itlwm's `WiFiConfig` on the stick only, after a one-time backup of the original Info.plist.
  - Claude never reads that file after the save; only its hash is compared.
  - WPA3-only networks are not supported.
- **mac-check.sh** (run in Recovery's Terminal):
  - 11 read-only steps.
  - The report is written next to the script on the stick.
  - Each step is framed by START/DONE lines, so a freeze shows exactly where.
  - Includes a read-only SSD test of about 2 minutes: large reads at start, middle and end, 200 MiB in 4 KiB pieces, and reads after 20 s and 60 s idle (power-state wake-ups).
- **Post-install profile only:**
  - HDEF `class-code` = `00030400`. The audio controller (8086:A0C8) reports PCI class 0x040100, not the 0x0403 HD Audio class AppleHDA expects.
  - The installer profile is unchanged.
- **Build script:**
  - Now also requires the firmware boot files (`EFI/BOOT/BOOTx64.efi`, `OpenCore.efi`, the recovery image, its chunklist and the label files).
  - Verifies the stick past Windows' file cache (`FILE_FLAG_NO_BUFFERING`), so a faulty stick can't pass by being read from memory.

**Research (read as data, nothing run):**
- **Reference configs:** 29 of 31 Tiger Lake reference configs turn on `AppleXcpmExtraMsrs`. On boot-relevant settings ours now matches the majority everywhere except `Timeout`.
- **Samsung PM991a (MZALQ512HALU):**
  - Dortania lists it as unsupported, and acidanthera/bugtracker#1642 reports freezes on this model.
  - NVMeFix stays.
  - mac-check's read test is the go/no-go for installing on this disk (Option B).
- **Second SSD:** Lenovo PSREF lists two M.2 slots (2242 and 2280). If the SSD test fails, the dependable route is a second SSD with a Western Digital controller in the free 2280 slot, with Windows untouched on the Samsung.
- **Timings measured in the attempt-3 logs:**
  - The menu appears about 62 s after OpenCore starts (DEBUG logging to a USB 2.0 stick).
  - About 45 s pass from choosing the entry to `EXITBS:START`.
- **Starting Windows through OpenCore is safe with this EFI:**
  - `UpdateSMBIOSMode Custom` with `CustomSMBIOSGuid` lets Windows keep the Lenovo SMBIOS, so activation is unaffected.
  - `LauncherOption Disabled`.
  - No ACPI renames.
  - All four SSDTs are guarded by `_OSI ("Darwin")`.
- **For after install only** (not on the stick, nothing run): ForbiddenItlwm, WTLIntelGfx and IntelSSTDMIC are worth evaluating then.

**Order after a successful install:**
1. Update to 15.8.x.
2. Install the WhateverXe Graphics pkg and HeliPort.
3. Switch to `Post-install/config-after-install.plist`.
Every disk change in Stage 2 still needs the user's approval, one step at a time.

*Corrected in 11.4:* WEX's README orders it the other way: switch the OpenCore config first (WEX + AMFIAnchor), boot, then install the pkg.

### 11.4 macOS installed; speed-up (2026-12-08)
**State found:**
- The user installed macOS themselves. Internal disk:
  - p1 ESP 0.1 GB
  - p2 MSR
  - p3 C: 375.96 GB (Windows boots)
  - p4 APFS 100.87 GB
- The 0.9 GB Windows Recovery partition is gone (taken into p4), and `Winre.wim` is not in `System32\Recovery`. WinRE is very likely lost. Restoring it needs admin rights plus `winre.wim` from Microsoft's own install media, and the user's approval.
- The Windows clock runs 5 h 30 min behind, because macOS writes UTC to the hardware clock. The fix is `RealTimeIsUniversal=1`, a system setting, so it needs approval.
- The stick was unplugged during these checks.

**Why macOS is slow:**
- Setup 3 runs `-wexoff`, so there is no GPU acceleration: software rendering on 2C/4T.
- DEBUG OpenCore with file logging takes about 62 s to the menu, plus about 45 s to `EXITBS`.

**Stick layout** (`build_speedup.py`; all three setups pass ocvalidate):
- `Boot-setups/1-fast`
  - RELEASE 1.0.8 BOOTx64, OpenCore and OpenRuntime (zip digest matches GitHub).
  - Changes against 3-old: `Target 0`, `AppleDebug false`, `Timeout 5`, boot-args without `-v`.
  - This setup goes live.
- `Boot-setups/2-graphics`
  - 1-fast plus AMFIAnchor, AMFIAnchorInjector and WhateverXe enabled.
  - boot-args `keepsyms=1 debug=0x100 -allow3d -disablegfxfirmware -igfxdvmt -wex-tgl-edp-keep`.
- `Boot-setups/3-old`
  - The exact attempt-5 files (DEBUG binaries and config) that installed macOS.
- Switching tools:
  - `BOOT-SETUP.cmd` (Windows) switches setups by copying 4 files and checks each copy with `fc /b`.
  - `speedup.sh` (macOS) is a step-by-step helper. It switches to 2, opens the pkg, checks for acceleration and writes `speedup-report.txt`.
- Rescue and uninstall:
  - `rescue-graphics.sh` (Recovery) deletes the pkg's files and the AuxKC from the Data volume.
  - `Post-install/uninstall-graphics.sh` is the official uninstaller, used when macOS still works.
- Only 22 files (3.1 MB) get copied, so the saved Wi-Fi settings in itlwm's plist stay as they are.

**Key finding:** the pkg's `AppleIntelTGLGraphics(Framebuffer).kext` match `0x9A78` themselves, and they depend only on `AppleIntelTGLCompat` (Apple KPIs), not on WEX. After the pkg is installed they load with any config. So switching back to setup 1 or 3 does **not** undo the pkg. The undo is `uninstall.sh` in macOS, or `rescue-graphics.sh` from Recovery.

**Still to confirm from the stick's newest logs:**
- The default entry is the macOS volume, which `Timeout 5` relies on.
- The menu entry names, for the guide.
- The macOS version: the pkg needs 15.8.x, or 26.7 to 26.x.

All three were confirmed on 2026-12-10; see 11.5.

### 11.5 Logs read, stick updated, guide published (2026-12-10)
**From the 15 OpenCore logs on the stick** (copied to `logs/after-install/`, read with the SMBIOS lines filtered out):
- The builtin picker shows these lines, numbered in filesystem order (USB, then ESP, then APFS):
  1. `Install macOS from USB (external) (dmg)`
  2. `Windows`
  3. `macOS`
  4. `Recovery 15.8.3 (dmg)`
- **The default entry is macOS.** `efi-boot-device-data` points at the APFS volume on p4. With RequestBootVarRouting, OpenCore turns it into `Boot0080`, entry 0 of its BootOrder. So `Timeout 5` boots macOS. The same holds in every log from 2026-12-06 10:30 to 2026-12-08 14:54.
- The kernel is 24.6.0 and the recovery volume is 15.8.3, so the installed macOS is 15.8.x, as the pkg needs. `speedup.sh` still checks `sw_vers`.
- On the last macOS boot (2026-12-08 13:20), all 13 enabled kexts injected with `Success`. The only messages are benign: PeCoff SecDir, AmiEfiKeycodeProtocol, and hibernation not active.
- The log says "All slides are usable", so `ProvideCustomSlide` could be turned off. Not done, because it gives no speed gain.
- The last log (2026-12-08 14:54) ends at the menu with no "Should boot" line: nothing was started from it.

**Wording fixed before copying** (`SPEED-UP.txt`, `BOOT-SETUP.cmd`):
- The exact F12 entry: `USB HDD: SanDisk Cruzer Blade`.
- The 4 menu lines.
- The Time Machine prompt, "Time Machine can back up your Mac": click Close, because Set Up would erase the stick. Source: Apple's Mac User Guide, mh11430.
- Terminal is opened through Finder > Go > Utilities, so the steps don't depend on which key acts as Cmd.
- The full recovery entry text.
- zsh's "no matches found" is listed next to "No such file or directory".
- BOOT-SETUP now names part C by its exact heading.

**Stick updated** on 2026-12-10 at 11:19:
- Robocopy copied the 22-file overlay with `/E /IS /IT` and no purge. Exit code 3 means files copied, plus extras left in place.
- The 5 replaced files are backed up in `backup/stick-before-speedup-2026-12-10/`. They equal `Boot-setups/3-old` plus the old MANIFEST.
- An uncached verify against the new MANIFEST found 86 of 87 files unchanged. The one CHANGED file is itlwm's Info.plist, the saved Wi-Fi, which was not touched. The extras are Spotlight, the Windows EFI backup and the old logs.

**Guide:** the artifact "ThinkPad macOS speed-up guide" (https://claude.ai/artifact/KP2sRLFkpzKxSjRLr1tTQ9), private to the owner. The page source is `speedup-guide.html`.

**Still open:**
- The first real boot with setup 1 (RELEASE, `Timeout 5`) has not been seen yet.
- The 3 graphics runs; read `speedup-report.txt` afterwards.
- The Windows clock fix, which needs approval.
- Restoring WinRE, which needs approval.

### 11.6 Speed check, app check, own repository (2026-12-10, afternoon)
**Asked:** "run every single app" and "as fast as my Windows", then "make it like it was our own respiratory [repository] ... and hack it". "Hack" is read in the Hackintosh sense only: every rule from the first request still holds.

**What no setting changes** (now in the guide's "Which apps can run" and "Honest limits"):
- An Intel Mac cannot run apps built only for Apple's own chips, iPhone or iPad apps, Apple Intelligence, or apps that need macOS 26. Windows programs stay in Windows (menu key 2). Films protected by FairPlay do not play in Safari or the TV app.
- The i3 and the 8 GB limit both systems alike. A 16 GB DDR4-3200 SO-DIMM in the only slot is the upgrade that helps most.

**Windows baseline:**
- `stick-src/Speed-test/cpubench.pl` is plain Perl 5, so macOS's own perl 5.34 runs it unchanged.
- In Windows (battery, Balanced, Git for Windows perl) the best of 5 runs took 0.428 s on one core and 0.846 s with 4 copies at once.
- Repeat runs varied from 0.42 to 0.55 s, and once reached 0.75 s during a busy moment. So `speedup.sh` counts 75 % of the Windows speed or more as "about the same", and judges by the weaker of the two numbers.

**`speedup.sh`, new:**
- First line: "Checking this Mac. This takes up to a minute...". It measures before it acts.
- Speed check against the Windows line for the same power source.
- App check of /Applications and one level of subfolders: flags apps that are arm64 only, 32-bit only, or need a newer `LSMinimumSystemVersion`.
- A Low Power Mode hint, with the Energy Mode variant.
- New report sections: `pmset -g therm`, cores and threads, and the SSD's model, TRIM, link width and speed, and S.M.A.R.T. status.
- Kept out of the report: serials, volume names, user names, `/Volumes` and `/Users` paths (tested with planted names).
- The report is written through a temporary file. If the stick cannot be written, the script says so instead of claiming the report was saved.
- `tests/test_speedup.sh`: 154 checks pass (stub macOS commands, BWK and BSD tool behaviour, every screen line 79 columns or less).

**Repository** (this folder; start at `README.md`):
- Layout: `stick-src/`, `config/` (the 3 setups' config.plist with the 4 identity values redacted), `acpi/`, `docs/` (this plan and the guide), `tools/`, `tests/`.
- `.gitignore` is an allowlist, so `downloads/`, `stick*/`, `EFI-build/`, `backup/` and `logs/` stay out. `.gitattributes` keeps every byte exact.
- `tools/check.sh` runs everything in one command:
  - the leak check, of the files as they are and (once git exists) of the staged copies;
  - ASCII, line-ending and syntax checks;
  - 21 unit tests;
  - the helper tests;
  - the end-to-end test of the Wi-Fi tool on the official itlwm plist;
  - SHA-256 of 28 official downloads (`third-party.sha256`);
  - the staged stick against its manifest.
- `tools/leak_check.py` compares every file git would hold with this Mac's 4 real identity values and with this PC's own identifiers (BIOS, board and disk serial numbers, system UUID, network card addresses, computer name; asked from Windows), in hex, base64, UTF-16 and other spellings, never printed. It also looks for e-mail addresses and keys. Result: 41 files, 13 private values compared, 0 problems.
- `.githooks/pre-commit` runs the same check on the staged copies, so a commit can only hold what was checked (on once per clone: `git config core.hooksPath .githooks`).
- `tools/stage_stick.py verify` now accepts whichever boot setup is live, and names it. Before this, switching to setup 2 (which run 1 of the graphics steps does) would have shown 4 CHANGED boot files.
- `tools/build_speedup.py` resolves the repository path first. Through a relative path, Windows could not start `ocvalidate.exe`: error 206, because the absolute path is 258 characters long.
- Build: ocvalidate passes all 3 setups, and the new manifest is `5e7e06f8...`. All 17 boot files are byte-identical to those on the stick, so only 5 files change there.

**Review and fixes** (a code-reviewer agent read the whole change; each fix got a failing test first):
- The saved report could still name things: `system_profiler` prints a blank line after each heading, and a blank line ended the skip of the USB stick's volume list, so later volume names leaked. Blank lines are now skipped. A camera's name can carry its owner's name (an iPhone used as a camera), so only camera model IDs are kept. A last guard masks MAC and IPv4 addresses in the whole report, whatever printed them.
- Screen: a long app name is never cut inside a UTF-8 letter; display lines are trimmed to 79 columns; on a macOS without `kmutil` the driver check falls back to `kextstat`.
- Leak check: the spellings above, this PC's identifiers, exit status 2 when it was given no files, and the staged copies. `tools/redact_config.py` now replaces identity keys at any depth (also `DeviceProperties` and `NVRAM`) and refuses to write a file in which one survives. `tools/stage_stick.py verify` reports a damaged manifest line instead of crashing. `tools/check.sh` can no longer pass a leak check that git failed to feed (`pipefail`).
- Declined: comparing the saved Wi-Fi name and password with the repository. This project never reads that file, and git refuses it by name.
- A second review of the fixes could not run (the account's usage limit was reached); the 154 helper checks, 21 unit tests and the full `tools/check.sh` passed instead.

**On the stick:** `robocopy stick-update D:\` copied 24 files, deleted nothing, and failed on none. `tools/stage_stick.py verify D:/` read the stick back from the device: setup 1-fast live, 88 of 89 files unchanged, and the Wi-Fi file changed as expected after SET-WIFI. The three files it replaced are kept in `backup/stick-before-speedcheck-2026-12-10/`. The guide page was republished (version `1796923051-eef6`).

### 11.7 macOS without the stick (2026-12-11)

**Asked:** start macOS from the laptop itself, without the USB stick, and release the final version on GitHub. Nothing has to be installed again. macOS stays where it is on the internal disk; only OpenCore is copied to the laptop's EFI partition, and one entry is added to the F12 menu.

**`INTERNAL-BOOT.cmd` and `stick-src/tools/internal-boot.ps1`, new:**
- Offers Status, Install (1) and Remove (2), and asks Windows for administrator rights itself.
- Install copies the stick's `EFI\OC` to `EFI\OC` on the EFI partition Windows starts from and checks every file by SHA-256. It writes the marker `INTERNAL-BOOT.txt` and saves the BCD store (`bcdedit /export`) on the stick.
- It then adds "macOS (OpenCore)" with `bcdedit /copy {bootmgr}`, `/set <entry> path \EFI\OC\OpenCore.efi` and `/set {fwbootmgr} displayorder <entry> /addlast`. Windows Boot Manager stays first.
- It changes nothing in these cases:
  - no administrator rights;
  - BitLocker on, or Windows cannot tell;
  - an incomplete stick;
  - setup 3, whose `Misc/Debug/Target` 67 includes 0x40, a log file at every start;
  - a `LauncherOption` other than `Disabled`, which would let OpenCore put itself first;
  - a mounted partition that is not an EFI system partition, sits on a USB disk, or has no `EFI\Microsoft\Boot\bootmgfw.efi`;
  - an `EFI\OC` there without the marker;
  - less than 20 MB left free.
- Sizes on this laptop: the EFI partition holds 100 MB, Windows' files take 34.8 MB, and the stick's `EFI\OC` is 35.2 MB in 57 files. About 28 MB stay free.
- How it reads the start menu:
  - It uses `bcdedit /enum all /v`, so an entry outside the start order still counts.
  - It finds its entry by path and label, never by element names, which Windows translates.
  - It reads the start order as the first list of ids after `{fwbootmgr}`'s own id.
- When a step fails, it takes away what that run made: a half-made entry, or a new copy with its marker deleted last. Remove deletes only entries that have both its path and its label.
- Every entry id is masked on screen and in the log, because the ids are UUIDv1 values that hold the network card's address.

**Checked on this laptop (read only):**
- The EFI partition's `AccessPaths` hold only `\\?\Volume{...}\`, never the drive letter `mountvol /S` gives it. So the tool also matches the volume name that `mountvol X: /L` prints.
- `Get-Disk` reports `BusType` as a string: `NVMe` for the internal disk, `USB` for the stick.
- The Windows drive reports BitLocker protection 2, which means off.

**Tests:** `tests/test_internal_boot.ps1` runs 90 checks on a made-up stick, EFI partition and `bcdedit`. It also runs the real helpers that need no administrator rights: `Invoke-Native`, the BitLocker and free-space reads, and `Mount-Esp` with a made-up `mountvol` and `Get-Partition`. It is part of `tools/check.sh`.

**Reviews:** each fix got a failing test first.
- The first review found nothing critical or high. Fixed after it:
  - a failing start-menu step left a fresh copy behind;
  - a log that cannot be written could stop a rollback, so the log is now best effort;
  - the checks before the start ran outside the error handler;
  - a `bootsequence` id counted as being in the start order;
  - `LauncherOption` was not checked;
  - `/enum firmware` might not list an entry outside the start order;
  - the partition was searched for by its drive letter only.
- The second review approved the fixes. It found three low issues:
  - An error from `Get-Partition` about another disk would stop the tool. Fixed.
  - A file in use during a rollback. Fixed. This was a real bug: Windows deleted the marker before reaching the busy file, so the leftover looked foreign and Remove refused it.
  - The start order would be misread on a firmware menu without `displayorder`. Accepted: the firmware always has one, and the result would be "nothing changed".

**Known from Microsoft's documentation, not tried here:** `bcdedit /import <file>` puts an exported store back. `/import /clean` can stop some PCs from opening their firmware menu, so the README says to leave `/clean` out.

### 11.8 OpenCore on the laptop (2026-12-11, evening)

**First try:** INTERNAL-BOOT 1, run as administrator, changed nothing. The EFI partition already had an `EFI\OC` without INTERNAL-BOOT's marker.

**What that folder was** (a read-only look, run as administrator with the tool's own functions):
- 57 files, 35.5 MB, made on 2026-12-08 at 06:46. Two minutes earlier macOS had made `.Trashes`, `.Spotlight-V100` and `.fseventsd` on the partition, so the folder was copied there from macOS by hand. None of this project's scripts copies anything to the EFI partition.
- 54 files matched the stick. `config.plist` was the stick's setup 3 (a log file at every start), `OpenCore.efi` matched none of the stick's copies, and `Drivers\OpenRuntime.efi` differed too.
- Setup 3 had already written two 256 KB logs to the partition's root (8 and 9 December). With 24.1 MB free, about 95 more starts would have filled the partition, and a full EFI partition can stop Windows from updating its boot files.
- F12 already had an entry "OpenCore" (`\EFI\OC\OpenCore.efi` on that partition). Setup 3's `LauncherOption` is `Disabled`, so OpenCore did not make it. It was left as it is. It points at the same file, so it now starts the new copy.

**The owner's choice:** "Yes, replace it (Recommended)". INTERNAL-BOOT got choice 3, Replace:
- It first checks the room (counting the old folder as gone), that `bcdedit` answers, and that `EFI\OC` is a folder. BitLocker and the boot setup are checked as for 1.
- It copies the found `EFI\OC`, hidden files included, to `Windows-EFI-backup\OpenCore-found-on-laptop-<date>` on the stick, checks every byte, and has Windows write the stick's cache out (`Write-VolumeCache`).
- Only then does it delete the folder on the laptop and carry on as 1. Any stop after the delete names the saved copy.

**Reviews** (each fix got a failing test first):
- The first review blocked it on one high finding: an error inside the install, after the delete, would not have named the saved copy. Fixed, with three medium findings: the stick's cache is written out before the delete, a "Nothing was changed" line after the delete is corrected, and the tests cover errors after the delete. One low finding was also fixed: an `EFI\OC` that is a file is left alone.
- The second review approved.

**Result at 17:21** (INTERNAL-BOOT's log and a read-only look afterwards):
- The old folder is on the stick in `Windows-EFI-backup\OpenCore-found-on-laptop-2026-12-11-172129`, every file checked.
- The laptop's `EFI\OC` is the stick's setup 1-fast: 57 files, all the same byte for byte, plus the marker. 24.4 MB stay free.
- `EFI\Microsoft` (148 files, 31.8 MB) and `EFI\Boot` are unchanged. The two old log files and macOS's folders were left as they were.
- The BCD store was saved on the stick before "macOS (OpenCore)" was added.

**The real start order** (`displayorder` of `{fwbootmgr}`, read with `bcdedit` as administrator, ids hidden):
1. Windows Boot Manager
2. ubuntu (a leftover entry: its folder is gone)
3. to 10. Lenovo's device entries: USB CD, USB FDD, NVMe0, NVMe1, USB HDD, PXE BOOT, Other HDD, Other CD
11. the older "OpenCore"
12. "macOS (OpenCore)"

`bcdedit /enum firmware` lists the same entries in another order, with "macOS (OpenCore)" first. That order is neither the start order nor sorted by id, so the start order is read from `displayorder` only. The README now says how to read it.

**Fixed after the run:** the status line said "after Windows Boot Manager: Windows starts by itself" also when Windows Boot Manager was missing from the start order, or not first. It now says what is true in those cases. Two tests, red first; a third review approved. `tests/test_internal_boot.ps1` now runs 123 checks.

**Not tried yet:** starting macOS from F12 with "macOS (OpenCore)". That needs the owner at the laptop.
