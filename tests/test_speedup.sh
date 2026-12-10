#!/usr/bin/env bash
# test_speedup.sh - checks stick-src/speedup.sh on Windows (Git Bash) with stub macOS commands.
#
#   bash tests/test_speedup.sh [<repo>]       (tools/check.sh runs it)
#
# Each case builds a fake USB stick whose path has a space in it (like /Volumes/NO NAME),
# puts stub commands first in PATH, runs the helper with the case's answer on stdin and
# checks what it printed, what it saved in speedup-report.txt and which files it changed.
set -u
WS=${1:-$(cd "$(dirname "$0")/.." && pwd)}
SRC="$WS/stick-src"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export STUBS="$T/stubs" TEST_APPS="$T/Applications" TEST_LOG="$T/install.log"
S="$T/NO NAME"
PASS=0
FAIL=0
CASE=static

ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL [%s] %s\n' "$CASE" "$1"; }
has() { if grep -F -q -- "$2" "$3"; then ok; else bad "$1 lacks: $2"; fi; }
hasnt() { if grep -F -q -- "$2" "$3"; then bad "$1 should not show: $2"; else ok; fi; }
same() { if cmp -s "$2" "$3"; then ok; else bad "$1"; fi; }

stub() { cat > "$STUBS/$1"; chmod +x "$STUBS/$1"; }

make_stubs() {
    mkdir -p "$STUBS"
    # macOS has BWK awk and BSD sed: run the helper's awk and sed without GNU extensions
    stub awk <<'EOF'
#!/bin/bash
exec /usr/bin/gawk --posix "$@"
EOF
    stub sed <<'EOF'
#!/bin/bash
exec /usr/bin/sed --posix "$@"
EOF
    stub uname <<'EOF'
#!/bin/bash
echo Darwin
EOF
    stub sw_vers <<'EOF'
#!/bin/bash
case "$1" in -productVersion) echo "$T_VER" ;; -buildVersion) echo 24G320 ;; esac
EOF
    stub kmutil <<'EOF'
#!/bin/bash
[ "${T_KMUTIL:-yes}" = yes ] || exit 1   # T_KMUTIL=no: a macOS without kmutil
[ "$1" = showloaded ] || exit 1
echo 'Index Refs Address            Size       Wired      Name (Version) UUID <Linked Against>'
echo '    1  150 0                  0          0          com.apple.kpi.bsd (24.6.0) 1111 <>'
echo '   90    3 0xffffff7f90000000 0x1000     0x1000     as.vit9696.Lilu (1.7.2) 2222 <8 6 5 3 2 1>'
if [ "$T_WEX" = yes ]; then echo '  100    0 0xffffff7f9a000000 0x1000     0x1000     org.b00t0x.WhateverXe (0.8.7) 3333 <90 8 6 5 3 2 1>'; fi
if [ "$T_AMFI" = yes ]; then echo '  101    0 0xffffff7f9b000000 0x1000     0x1000     org.b00t0x.AMFIAnchor (0.1.2) 4444 <90 8 6 5 3 2 1>'; fi
if [ "$T_TGL" = yes ]; then echo '  150    0 0xffffff7f9c000000 0x1000     0x1000     com.apple.driver.AppleIntelTGLGraphicsFramebuffer (1.0) 5555 <8 6 5 3 2 1>'; fi
exit 0
EOF
    stub kextstat <<'EOF'
#!/bin/bash
# kextstat prints the same columns as kmutil showloaded
T_KMUTIL=yes exec "$STUBS/kmutil" showloaded
EOF
    stub ioreg <<'EOF'
#!/bin/bash
case "$*" in
    *IntelAccelerator*)
        if [ "$T_ACCEL" = yes ]; then echo '+-o IntelAccelerator  <class IntelAccelerator, id 0x100000500, registered>'; fi ;;
    *IONetworkInterface*)
        printf '%s\n' '+-o en0  <class IOEthernetInterface, id 0x1000005a0, registered>' '    {' \
            '      "BSD Name" = "en0"' '      "IOBuiltin" = Yes' '      "IOPrimaryInterface" = Yes' \
            '      "IOMACAddress" = <aabbccddeeff>' '    }' ;;
esac
exit 0
EOF
    stub pkgutil <<'EOF'
#!/bin/bash
[ "$T_PKG" = yes ]
EOF
    stub nvram <<'EOF'
#!/bin/bash
printf 'csr-active-config\t%%03%%08%%00%%00\n'
EOF
    stub sysctl <<'EOF'
#!/bin/bash
[ "$1" = -n ] && shift
case "$1" in
    machdep.cpu.brand_string) echo '11th Gen Intel(R) Core(TM) i3-1115G4 @ 3.00GHz' ;;
    machdep.xcpm.mode) echo 1 ;;
    hw.memsize) echo 8589934592 ;;
    hw.physicalcpu) echo 2 ;;
    hw.logicalcpu) echo 4 ;;
    vm.swapusage) echo 'total = 1024.00M  used = 300.00M  free = 724.00M  (encrypted)' ;;
    vm.loadavg) echo '{ 1.50 1.20 1.00 }' ;;
    *) exit 1 ;;
esac
EOF
    stub system_profiler <<'EOF'
#!/bin/bash
for t in "$@"; do case "$t" in
    SPDisplaysDataType)
        printf '%s\n' 'Graphics/Displays:' '    Intel UHD Graphics:' '      Chipset Model: Intel UHD Graphics' '      Vendor: Intel'
        if [ "$T_ACCEL" = yes ]; then echo '      Metal Support: Metal 3'; fi
        echo "          Resolution: $T_RES" ;;
    SPCameraDataType)
        # a camera can carry a person's name (an iPhone used as a camera): only Model ID lines may be kept
        printf '%s\n' 'Camera:' '' '    Integrated Camera:' '' '      Model ID: UVC Camera VendorID_6127 ProductID_24647' \
            '      Unique ID: 0x1234567817ef6047' '' "    Jane's iPhone Camera:" '' '      Model ID: iPhone15,2' ;;
    SPAudioDataType)
        printf '%s\n' 'Audio:' '    Devices:' '        Built-in Output:' '          Output Source: Internal Speakers' \
            '          Transport: Built-in' "        Jane's AirPods:" '          Transport: Bluetooth' \
            '        Built-in Microphone:' '          Input Source: Internal Microphone' ;;
    SPBluetoothDataType)
        printf '%s\n' 'Bluetooth:' '      Bluetooth Controller:' '          Address: 11:22:33:44:55:66' '          State: On' \
            '          Chipset: Intel' "      Jane's iPhone:" '          Address: 66:55:44:33:22:11' ;;
    SPUSBHostDataType)
        # as system_profiler prints it: a blank line after each heading that has details, two volumes
        printf '%s\n' 'USB:' '' '    USB 3.1 Bus:' '' '      Host Controller Driver: AppleUSBXHCITGL' '' \
            '        SanDisk Cruzer Blade:' '' '          Product ID: 0x5567' '          Serial Number: SERIALABC123' \
            '          Media:' "            Jane's Backup:" '' '              Capacity: 123.04 GB' '              Volumes:' \
            '                EFI:' '' '                  Capacity: 209.7 MB' '' "                Jane's Photos:" '' \
            "                  Mount Point: /Volumes/Jane's Photos" '' \
            '        USB Receiver:' '' '          Product ID: 0xc52b' '' '        Integrated Camera:' '' \
            '          Product ID: 0x6047' ;;
    SPNVMeDataType)
        printf '%s\n' 'NVMExpress:' '    Generic SSD Controller:' '        SAMSUNG MZALQ512HALU-000L2:' \
            '          Capacity: 512.11 GB (512,110,190,592 bytes)' '          TRIM Support: Yes' \
            '          Model: SAMSUNG MZALQ512HALU-000L2' '          Serial Number: S4NVMESERIAL99' \
            '          Link Width: x4' '          Link Speed: 8.0 GT/s' '          S.M.A.R.T. status: Verified' \
            '          Volumes:' "            Jane's Data:" '              Capacity: 100 GB' \
            '            Model:' '              Capacity: 10 GB' ;;
esac; done
exit 0
EOF
    stub pmset <<'EOF'
#!/bin/bash
case "$*" in
    '-g ps')
        if [ "$T_POWER" = AC ]; then echo "Now drawing from 'AC Power'"; else echo "Now drawing from 'Battery Power'"; fi
        printf ' -InternalBattery-0 (id=1234567)\t45%%; discharging; 3:10 remaining present: true\n' ;;
    '-g therm')
        printf '%s\n' 'Note: No thermal warning level has been recorded' \
            'Note: No performance warning level has been recorded' 'CPU Power notify' \
            '	CPU_Scheduler_Limit 	= 100' '	CPU_Available_CPUs 	= 4' '	CPU_Speed_Limit 	= 100' ;;
    '-g')
        printf '%s\n' 'System-wide power settings:' 'Currently in use:' ' standby              1' \
            ' hibernatemode        3' " lowpowermode         $T_LOWPOWER" ' powernap             0' ;;
esac
exit 0
EOF
    stub memory_pressure <<'EOF'
#!/bin/bash
echo 'The system has 8589934592 (2097152 pages with a page size of 4096).'
echo 'System-wide memory free percentage: 41%'
EOF
    stub ps <<'EOF'
#!/bin/bash
printf '%s\n' ' 35.0 /System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer' \
    ' 12.5 /Users/jdoe/Applications/Foo Bar.app/Contents/MacOS/Foo Bar Helper' \
    '  3.0 /System/Library/Frameworks/CoreServices.framework/Versions/A/Support/mds_stores' \
    '  0.0 /sbin/launchd'
EOF
    stub networksetup <<'EOF'
#!/bin/bash
printf '%s\n' 'Hardware Port: Ethernet' 'Device: en0' 'Ethernet Address: aa:bb:cc:dd:ee:ff' '' \
    'Hardware Port: Wi-Fi' 'Device: en1' 'Ethernet Address: 12:34:56:78:9a:bc'
EOF
    stub plutil <<'EOF'
#!/bin/bash
# plutil -extract KEY raw -o - FILE ; the fake Info.plist files hold KEY=VALUE lines
[ "$1" = -extract ] && [ "$3" = raw ] || exit 2
[ -f "$6" ] || exit 1
value=$(grep "^$2=" "$6" | head -n 1 | cut -d= -f2-)
[ -n "$value" ] || exit 1
echo "$value"
EOF
    stub file <<'EOF'
#!/bin/bash
# the fake executables hold the text that the real `file -b` prints for them
while [ "${1#-}" != "$1" ]; do shift; done   # skip -b, -L
if [ -f "$1" ]; then cat "$1"; else echo "cannot open \`$1' (No such file or directory)"; fi
EOF
    # install.log lines as the Installer writes them: host name in field 3, full package paths
    {
        echo "2026-12-10 11:30:01+01 Janes-MacBook Installer[812]: Opened from: /Volumes/Jane's USB/Post-install/WhateverXe-Graphics-0.4.6.pkg"
        echo '2026-12-10 11:30:40+01 Janes-MacBook installd[455]: PackageKit: Extracting file:///Users/jdoe/Downloads/WhateverXe-Graphics-0.4.6.pkg'
        echo '2026-12-10 11:31:05+01 Janes-MacBook Installer[812]: Some other line'
        # any line can carry an address: the report's last guard must blank it
        echo '2026-12-10 11:32:00+01 Janes-MacBook installd[455]: WhateverXe check from 192.168.1.23 via a1-b2-c3-d4-e5-f6'
    } > "$TEST_LOG"
    stub open <<'EOF'
#!/bin/bash
echo "OPENED $*" >> "$T_OPENLOG"
EOF
}

UNIVERSAL='Mach-O universal binary with 2 architectures: [x86_64:Mach-O 64-bit executable x86_64] [arm64]'
make_app() {  # make_app <path under Applications> <what `file -b` says> [minimum macOS]
    local dir="$TEST_APPS/$1" name
    name=$(basename "$1" .app)
    mkdir -p "$dir/Contents/MacOS"
    echo "CFBundleExecutable=$name" > "$dir/Contents/Info.plist"
    if [ -n "${3:-}" ]; then echo "LSMinimumSystemVersion=$3" >> "$dir/Contents/Info.plist"; fi
    printf '%s\n' "$2" > "$dir/Contents/MacOS/$name"
}

make_apps() {
    rm -rf "$TEST_APPS"
    make_app Universal.app "$UNIVERSAL" 12.0
    make_app ArmOnly.app 'Mach-O 64-bit executable arm64' 13.0
    make_app NeedsTahoe.app "$UNIVERSAL" 26.0
    make_app 'Old Intel.app' 'Mach-O 64-bit executable x86_64' 10.13
    make_app Utilities/Tool.app 'Mach-O 64-bit executable arm64e'
    mkdir -p "$TEST_APPS/Broken.app/Contents"   # no Info.plist: not an app to count
}

make_stick() {  # make_stick <setup now on the stick> [line for windows-result.txt | none]
    rm -rf "$S"
    local s f
    for s in 1-fast 2-graphics 3-old; do
        mkdir -p "$S/Boot-setups/$s"
        for f in BOOTx64.efi OpenCore.efi OpenRuntime.efi config.plist; do
            printf '%s %s\n' "$s" "$f" > "$S/Boot-setups/$s/$f"
        done
    done
    mkdir -p "$S/EFI/BOOT" "$S/EFI/OC/Drivers" "$S/Post-install" "$S/Speed-test"
    cp "$S/Boot-setups/$1/BOOTx64.efi" "$S/EFI/BOOT/"
    cp "$S/Boot-setups/$1/OpenCore.efi" "$S/Boot-setups/$1/config.plist" "$S/EFI/OC/"
    cp "$S/Boot-setups/$1/OpenRuntime.efi" "$S/EFI/OC/Drivers/"
    : > "$S/Post-install/WhateverXe-Graphics-0.4.6.pkg"
    # a fixed result keeps the cases fast and their verdicts predictable; REAL_BENCH=yes runs the real test
    if [ "${REAL_BENCH:-no}" = yes ]; then
        cp "$SRC/Speed-test/cpubench.pl" "$S/Speed-test/"
    else
        printf '%s\n' 'print "single=0.500 multi4=1.000\n";' > "$S/Speed-test/cpubench.pl"
    fi
    case "${2:-default}" in
        default) cp "$SRC/Speed-test/windows-result.txt" "$S/Speed-test/" ;;
        none) ;;
        *) printf '%s\r\n' '# test result' "$2" > "$S/Speed-test/windows-result.txt" ;;
    esac
    sed -e 's|^PATH=/usr/bin:/bin:/usr/sbin:/sbin$|PATH="$STUBS:/usr/bin:/bin"|' \
        -e 's|^APPS=/Applications$|APPS="$TEST_APPS"|' \
        -e 's|^INSTALL_LOG=/var/log/install.log$|INSTALL_LOG="$TEST_LOG"|' "$SRC/speedup.sh" > "$S/speedup.sh"
}

reset_env() {
    export T_VER=15.8.3 T_WEX=no T_AMFI=no T_TGL=no T_ACCEL=no T_PKG=no T_POWER=Battery T_LOWPOWER=0 \
        T_KMUTIL=yes T_RES='1920 x 1080 (1080p FHD - Full High Definition)'
}
final_env() { reset_env; export T_WEX=yes T_AMFI=yes T_TGL=yes T_ACCEL=yes T_PKG=yes; }

run() {  # run <case name> <answer typed at the prompt>; every screen line must fit 80 columns
    CASE=$1
    OUT="$T/$CASE.out"
    REP="$S/speedup-report.txt"
    export T_OPENLOG="$T/$CASE.opened"
    : > "$T_OPENLOG"
    printf '%s\n' "$2" | sh "$S/speedup.sh" > "$OUT" 2>&1
    # stdin is not echoed here, so the yes/no prompt and the next line share a line: split them
    wide=$(sed 's/^Type yes and press Return: //' "$OUT" | awk 'length > 79' | head -n 1)
    if [ -z "$wide" ]; then ok; else bad "screen line over 79 characters: $wide"; fi
}

# ---------- static checks on the files that go to the stick ----------
for f in speedup.sh Speed-test/cpubench.pl Speed-test/windows-result.txt; do
    if [ -f "$SRC/$f" ]; then ok; else bad "missing stick-src/$f"; continue; fi
    if LC_ALL=C grep -q '[^ -~[:space:]]' "$SRC/$f"; then bad "$f has non-ASCII characters"; else ok; fi
done
if grep -q $'\r' "$SRC/speedup.sh" "$SRC/Speed-test/cpubench.pl" 2>/dev/null; then bad "CR characters in an LF file"; else ok; fi
if sh -n "$SRC/speedup.sh" 2>"$T/syntax"; then ok; else bad "sh -n: $(cat "$T/syntax")"; fi
grep -q '^PATH=/usr/bin:/bin:/usr/sbin:/sbin$' "$SRC/speedup.sh" && ok || bad "PATH line changed: the test cannot put its stubs first"
grep -q '^APPS=/Applications$' "$SRC/speedup.sh" && ok || bad "no APPS=/Applications line for the app check"
grep -q '^INSTALL_LOG=/var/log/install.log$' "$SRC/speedup.sh" && ok || bad "no INSTALL_LOG=/var/log/install.log line"
# system_profiler can hang on odd hardware: every call needs a time limit
untimed=$(grep -E '^[^#]*system_profiler' "$SRC/speedup.sh" | grep -v -- '-timeout')
if [ -z "$untimed" ]; then ok; else bad "system_profiler without -timeout: $untimed"; fi

make_stubs
make_apps

# ---------- graphics on: the full speed and app results on screen ----------
final_env
make_stick 2-graphics
run final ''
has screen 'Graphics acceleration is ON.' "$OUT"
has screen 'Speed check' "$OUT"
has screen 'one core:   Windows 0.43 s   macOS ' "$OUT"
has screen 'all cores:  Windows 0.85 s   macOS ' "$OUT"
# 0.428/0.500 = 86% on one core, 0.846/1.000 = 85% on all cores: the weaker one counts
has screen 'macOS reaches 85% of the Windows speed: about the same.' "$OUT"
hasnt screen 'Windows was measured on' "$OUT"
has screen 'App check: 5 apps' "$OUT"
has screen "  ArmOnly: made only for Apple's own chips (M1 or later)" "$OUT"
has screen '  NeedsTahoe: needs macOS 26.0 or newer' "$OUT"
has screen "  Tool: made only for Apple's own chips (M1 or later)" "$OUT"
hasnt screen 'Universal:' "$OUT"
hasnt screen 'Old Intel:' "$OUT"
hasnt screen 'Broken' "$OUT"
hasnt screen 'Low Power Mode is on' "$OUT"
has report 'speed test: single=' "$REP"
has report 'power: battery' "$REP"
has report 'Windows reference: battery single=0.428 multi4=0.846' "$REP"
has report '--- app check: 5 apps' "$REP"
has report 'ArmOnly: made only for' "$REP"
has report 'WindowServer' "$REP"
has report 'Foo Bar Helper' "$REP"
has report 'free percentage: 41%' "$REP"
has report 'swap: total = 1024.00M' "$REP"
has report '"IOBuiltin" = Yes' "$REP"
has report 'Output Source: Internal Speakers' "$REP"
has report 'Input Source: Internal Microphone' "$REP"
has report 'State: On' "$REP"
has report 'Integrated Camera' "$REP"
has report 'SanDisk Cruzer Blade' "$REP"
has report 'USB Receiver:' "$REP"
hasnt report 'Volumes:' "$REP"
if grep -E -q '^ *EFI:$' "$REP"; then bad "report shows the USB volume EFI"; else ok; fi
has report 'Model ID: UVC Camera VendorID_6127 ProductID_24647' "$REP"
has report 'WhateverXe check from x.x.x.x via xx:xx:xx:xx:xx:xx' "$REP"
has report 'Device: en0' "$REP"
has report 'hibernatemode' "$REP"
has report 'cpu threads: 2 cores, 4 threads' "$REP"
has report 'CPU_Speed_Limit' "$REP"
has report 'No thermal warning level has been recorded' "$REP"
has report 'TRIM Support: Yes' "$REP"
has report 'Link Width: x4' "$REP"
has report 'Link Speed: 8.0 GT/s' "$REP"
has report 'S.M.A.R.T. status: Verified' "$REP"
hasnt report 'S4NVMESERIAL99' "$REP"
# a volume on the SSD may carry any name, even one that looks like a setting
if grep -E -q '^ *Model:$' "$REP"; then bad "report shows the SSD volume named Model"; else ok; fi
has report 'Opened from: /Volumes/STICK/Post-install/WhateverXe-Graphics-0.4.6.pkg' "$REP"
has report 'file:///Users/USER/Downloads/WhateverXe-Graphics-0.4.6.pkg' "$REP"
hasnt report 'Some other line' "$REP"
for secret in jdoe Jane SERIALABC123 11:22:33 66:55:44 aa:bb:cc 12:34:56 aabbccddeeff 0x1234567817ef6047 id=1234567 \
    192.168.1.23 a1-b2-c3; do
    hasnt report "$secret" "$REP"
done

# a second run keeps the first report as speedup-report-previous.txt
first_header=$(head -n 1 "$REP")
run final-again ''
if [ -f "$S/speedup-report-previous.txt" ]; then ok; else bad "no speedup-report-previous.txt"; fi
has previous "$first_header" "$S/speedup-report-previous.txt"

# ---------- what the speed result says ----------
final_env
export T_LOWPOWER=1
make_stick 2-graphics
run low-power ''
has screen 'Low Power Mode is on' "$OUT"
has screen 'next to Low Power Mode choose Never' "$OUT"

final_env
make_stick 2-graphics 'battery single=0.010 multi4=0.020'
run slower ''
has screen 'slower than Windows' "$OUT"
has screen 'Wait 15 minutes, then run the same line again.' "$OUT"
has screen 'tell Claude: back' "$OUT"

final_env
make_stick 2-graphics 'battery single=99 multi4=99'
run faster ''
has screen 'at least as fast as Windows' "$OUT"

final_env
export T_POWER=AC
make_stick 2-graphics
run charger ''
has screen 'Windows was measured on battery; this run is on the charger.' "$OUT"
has report 'power: charger' "$REP"

final_env
make_stick 2-graphics none
run no-windows-result ''
has screen 'no Windows result' "$OUT"
has screen 'one core:   macOS ' "$OUT"

final_env
REAL_BENCH=yes make_stick 2-graphics
run real-bench ''
has screen 'one core:   Windows 0.43 s   macOS ' "$OUT"
if grep -E -q '^speed test: single=[0-9]+\.[0-9]{3} multi4=[0-9]+\.[0-9]{3}$' "$REP"; then ok; else bad "real speed test result missing"; fi

final_env
make_stick 2-graphics
rm "$S/Speed-test/cpubench.pl"
run no-bench ''
has screen 'Speed check could not run' "$OUT"
has report 'speed test: could not run' "$REP"

# ---------- the existing steps still work, and stay short on screen ----------
reset_env
make_stick 1-fast
run step1-no 'no'
has screen 'STEP 1 of 3' "$OUT"
has screen 'Nothing was changed.' "$OUT"
hasnt screen 'Speed check' "$OUT"
hasnt screen 'App check' "$OUT"
has report 'speed test: single=' "$REP"
has report '--- app check: 5 apps' "$REP"
same "setup 1 must stay on the stick" "$S/Boot-setups/1-fast/config.plist" "$S/EFI/OC/config.plist"

reset_env
make_stick 1-fast
run step1-yes 'yes'
has screen 'Done. The stick now starts with setup 2.' "$OUT"
for pair in BOOTx64.efi:EFI/BOOT/BOOTx64.efi OpenCore.efi:EFI/OC/OpenCore.efi \
    OpenRuntime.efi:EFI/OC/Drivers/OpenRuntime.efi config.plist:EFI/OC/config.plist; do
    same "setup 2 ${pair%%:*} not in place" "$S/Boot-setups/2-graphics/${pair%%:*}" "$S/${pair#*:}"
done

reset_env
export T_WEX=yes T_AMFI=yes
make_stick 2-graphics
run step2 ''
has screen 'STEP 2 of 3' "$OUT"
has opened 'WhateverXe-Graphics-0.4.6.pkg' "$T_OPENLOG"
# the speed test runs before the Installer opens, so the two never compete
has report 'speed test: single=' "$REP"
first_line=$(head -n 1 "$OUT")
if [ "$first_line" = 'Checking this Mac. This takes up to a minute...' ]; then ok; else bad "first screen line: $first_line"; fi

reset_env
export T_PKG=yes
make_stick 1-fast
run package-no-wex 'no'
has screen 'The graphics package is installed, but WhateverXe is not running.' "$OUT"
has screen 'Nothing was changed.' "$OUT"

reset_env
export T_VER=15.7.1
make_stick 1-fast
run old-macos ''
has screen 'The graphics package installs only on macOS 15.8.x' "$OUT"
hasnt opened 'WhateverXe' "$T_OPENLOG"

# package installed and WhateverXe running, but no acceleration: offer to install again
reset_env
export T_WEX=yes T_AMFI=yes T_PKG=yes
make_stick 2-graphics
run reinstall-yes 'yes'
has screen 'graphics driver is not active yet' "$OUT"
has screen 'Install Software.' "$OUT"
has opened 'WhateverXe-Graphics-0.4.6.pkg' "$T_OPENLOG"

reset_env
export T_WEX=yes T_AMFI=yes T_PKG=yes
make_stick 2-graphics
run reinstall-no 'no'
has screen 'Nothing was changed.' "$OUT"
hasnt opened 'WhateverXe' "$T_OPENLOG"

# the stick is on setup 2 but WhateverXe did not load: restart steps, nothing opened
reset_env
make_stick 2-graphics
run waiting ''
has screen 'The stick is already on boot setup 2' "$OUT"
hasnt opened 'WhateverXe' "$T_OPENLOG"
same "setup 2 must stay on the stick" "$S/Boot-setups/2-graphics/config.plist" "$S/EFI/OC/config.plist"

# a file on the stick cannot be written during the switch: clear advice, no restart
reset_env
make_stick 1-fast
rm "$S/EFI/OC/config.plist"
mkdir "$S/EFI/OC/config.plist"
run switch-fails 'yes'
has screen 'Could not write EFI/OC/config.plist on the stick.' "$OUT"
has screen 'Do not restart.' "$OUT"
hasnt screen 'Done. The stick now starts with setup 2.' "$OUT"

# a long app name is split over two screen lines; the report keeps one line
final_env
make_stick 2-graphics
make_app 'Microsoft Remote Desktop Connection Beta.app' 'Mach-O 64-bit executable arm64'
run long-name ''
has screen '  Microsoft Remote Desktop Connection Beta:' "$OUT"
has screen "      made only for Apple's own chips (M1 or later)" "$OUT"
has report "Microsoft Remote Desktop Connection Beta: made only for Apple's own chips (M1 or later)" "$REP"
rm -rf "$TEST_APPS/Microsoft Remote Desktop Connection Beta.app"

# the report cannot be saved: say so, and keep the last good report as it was
final_env
make_stick 2-graphics
run save-ok ''
cp "$REP" "$T/report-before"
mkdir "$S/speedup-report.tmp"
run save-fails ''
has screen 'The report could not be saved' "$OUT"
hasnt screen 'A short report for Claude was saved' "$OUT"
same "a failed save must leave the last report as it was" "$T/report-before" "$REP"

# a display with a long resolution name still fits the screen
final_env
export T_RES='1920 x 1200 (WUXGA - Widescreen Ultra Extended Graphics Array)'
make_stick 2-graphics
run wide-display ''
has screen 'Resolution: 1920 x 1200 (WUXGA - Widescreen Ultra Extended Graphics Array)' "$OUT"

# a long app name with letters beyond ASCII is never cut inside a letter
final_env
make_stick 2-graphics
a66=$(printf '%066d' 0 | tr 0 A)
accented="${a66}$(printf '\303\251')tude Collection"
make_app "$accented.app" 'Mach-O 64-bit executable arm64'
run accented-name ''
if iconv -f UTF-8 -t UTF-8 "$OUT" > /dev/null 2>&1; then ok; else bad "screen shows a letter cut in half"; fi
has screen "  $a66...:" "$OUT"
rm -rf "$TEST_APPS/$accented.app"

# a macOS without kmutil: kextstat lists the same kexts
final_env
export T_KMUTIL=no
make_stick 2-graphics
run kextstat ''
has screen 'Graphics acceleration is ON.' "$OUT"
has report 'as.vit9696.Lilu (1.7.2)' "$REP"

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
