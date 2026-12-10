#!/bin/sh
# speedup.sh - turns on graphics acceleration (WhateverXe) on this ThinkPad, one step at a time,
# and shows how fast macOS is next to Windows and which apps cannot run on this Mac.
#
# Run it in Terminal:   sh /Volumes/*/speedup.sh
#
# Each time, it checks where you are and tells you the one next step.
# It asks before it changes anything, and the only files it changes are on this USB stick.
# The graphics installer it opens asks for your password itself.
# It also saves a short report (speedup-report.txt) on the stick for Claude: macOS version,
# drivers, graphics, a processor speed test, an app check (app names only), memory, power
# and the devices macOS sees. No user names, serial numbers, network addresses or Wi-Fi
# data. The report of the run before is kept as speedup-report-previous.txt.

PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
LC_ALL=C
export LC_ALL
APPS=/Applications
INSTALL_LOG=/var/log/install.log
LINE='sh /Volumes/*/speedup.sh'
SAME_SPEED_PERCENT=75   # macOS at this share of the Windows speed or more counts as the same
PROFILER_SECONDS=20     # time limit for each system_profiler call, so a run never hangs
TAB=$(printf '\t')

say() { printf '%s\n' "$*"; }
rule() { say '------------------------------------------------------------'; }

STICK=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
PKG="$STICK/Post-install/WhateverXe-Graphics-0.4.6.pkg"
REPORT="$STICK/speedup-report.txt"
SPEED_DIR="$STICK/Speed-test"
if [ "$(uname)" != Darwin ] || [ ! -d "$STICK/Boot-setups/2-graphics" ] || [ ! -f "$PKG" ]; then
    say "Run this in macOS Terminal, from the USB stick:  $LINE"
    exit 1
fi
say "Checking this Mac. This takes up to a minute..."

# ---------- what is true right now ----------
VER=$(sw_vers -productVersion)
BUILD=$(sw_vers -buildVersion)
LOADED=$(kmutil showloaded 2>/dev/null)
[ -n "$LOADED" ] || LOADED=$(kextstat 2>/dev/null)
running() { printf '%s\n' "$LOADED" | grep -F -q "$1 ("; }
yesno() { if "$@"; then printf yes; else printf no; fi; }
WEX=$(yesno running org.b00t0x.WhateverXe)
AMFI=$(yesno running org.b00t0x.AMFIAnchor)
TGL=$(yesno running com.apple.driver.AppleIntelTGLGraphicsFramebuffer)
has_accelerator() { ioreg -r -c IntelAccelerator -d 1 2>/dev/null | grep -q IntelAccelerator; }
ACCEL=$(yesno has_accelerator)
package_installed() {
    pkgutil --pkg-info org.b00t0x.WhateverXe.Common >/dev/null 2>&1 ||
        [ -d /Library/Extensions/AppleIntelTGLCompat.kext ]
}
PACKAGE=$(yesno package_installed)
CSR=$(nvram csr-active-config 2>/dev/null | awk '{ print $2 }')
SETUP=unknown
for s in 1-fast 2-graphics 3-old; do
    cmp -s "$STICK/Boot-setups/$s/config.plist" "$STICK/EFI/OC/config.plist" && SETUP=$s
done

version_ok() {  # the package installs on 15.8.x and on 26.7 or newer (26.x)
    major=${VER%%.*}
    rest=${VER#*.}
    minor=${rest%%.*}
    [ "$major" = 15 ] && [ "$minor" = 8 ] && return 0
    [ "$major" = 26 ] && [ "$minor" -ge 7 ] 2>/dev/null && return 0
    return 1
}

confirm() {
    printf 'Type yes and press Return: '
    read -r answer
    [ "$answer" = yes ] && return 0
    say "Nothing was changed."
    return 1
}

use_setup() {  # copy the four files of Boot-setups/$1 into place and check each copy
    for pair in BOOTx64.efi:EFI/BOOT/BOOTx64.efi OpenCore.efi:EFI/OC/OpenCore.efi \
        OpenRuntime.efi:EFI/OC/Drivers/OpenRuntime.efi config.plist:EFI/OC/config.plist; do
        src="$STICK/Boot-setups/$1/${pair%%:*}"
        dst="$STICK/${pair#*:}"
        if ! cp "$src" "$dst" || ! cmp -s "$src" "$dst"; then
            say "Could not write ${pair#*:} on the stick."
            say "Do not restart. Check that the stick is plugged in and run the line"
            say "again. If this message comes back, restart into Windows and tell Claude."
            return 1
        fi
    done
    sync
    SETUP=$1
}

restart_steps() {
    say "  1. Apple menu > Restart."
    say "  2. Tap F12 and choose the USB entry, as usual."
    say "  3. When macOS is back, open Terminal and run the same line again:"
    say "       $LINE"
}

# ---------- speed test: the same test file ran on Windows on this laptop ----------
power_source() {  # prints charger or battery
    if pmset -g ps 2>/dev/null | head -n 1 | grep -q 'AC Power'; then say charger; else say battery; fi
}

speed_test() {  # prints "single=<seconds> multi4=<seconds>", or nothing if the test cannot run
    [ -f "$SPEED_DIR/cpubench.pl" ] || return 0
    result=$(/usr/bin/perl "$SPEED_DIR/cpubench.pl" </dev/null 2>/dev/null)
    case "$result" in
        'single='*' multi4='*) say "$result" ;;
    esac
}

windows_lines() {  # the result lines of windows-result.txt, without comments or Windows line ends
    [ -f "$SPEED_DIR/windows-result.txt" ] || return 0
    tr -d '\r' < "$SPEED_DIR/windows-result.txt" | grep -E '^(battery|charger) single=[0-9.]+ multi4=[0-9.]+'
}

compare_speed() {  # $1 = the macOS result, $2 = charger or battery now; prints lines for the screen
    windows=$(windows_lines | awk -v want="$2" '
        first == "" { first = $0 }
        $1 == want { print; found = 1; exit }
        END { if (!found && first != "") print first }')
    printf '%s %s %s\n' "$1" "$2" "$windows" | awk -v same="$SAME_SPEED_PERCENT" '
        { split($1, a, "="); split($2, b, "="); mac1 = a[2] + 0; mac4 = b[2] + 0; now = $3 }
        NF < 6 {
            printf "  one core:   macOS %.2f s\n  all cores:  macOS %.2f s\n", mac1, mac4
            print "  (There is no Windows result on the stick to compare with.)"
            exit
        }
        {
            split($5, c, "="); split($6, d, "="); win1 = c[2] + 0; win4 = d[2] + 0
            printf "  one core:   Windows %.2f s   macOS %.2f s\n", win1, mac1
            printf "  all cores:  Windows %.2f s   macOS %.2f s\n", win4, mac4
            # the verdict uses the weaker of the two results
            share1 = mac1 > 0 ? int(win1 / mac1 * 100 + 0.5) : 0
            share4 = mac4 > 0 ? int(win4 / mac4 * 100 + 0.5) : 0
            share = share1 < share4 ? share1 : share4
            if (share >= 100) {
                print "  macOS is at least as fast as Windows on this test."
            } else if (share >= same) {
                printf "  macOS reaches %d%% of the Windows speed: about the same.\n", share
            } else {
                printf "  macOS reaches only %d%% of the Windows speed: slower than Windows.\n", share
                print "  Right after a start or an update macOS is busy for a while."
                print "  Wait 15 minutes, then run the same line again. Still slower then?"
                print "  Restart into Windows and tell Claude: back."
            }
            if ($4 != now) printf "  (Windows was measured on %s; this run is on the %s.)\n", $4, now
        }'
}

show_speed() {
    if [ -z "$SPEED" ]; then
        say "Speed check could not run (the file Speed-test/cpubench.pl is missing"
        say "or perl did not work). Next time you are in Windows, tell Claude: back."
        return 0
    fi
    say "Speed check (the same test ran on Windows on this laptop; lower is faster):"
    compare_speed "$SPEED" "$POWER"
}

low_power_on() { pmset -g 2>/dev/null | awk '$1 == "lowpowermode" && $2 == 1 { on = 1 } END { exit !on }'; }

# ---------- app check: can each app in Applications run on this Mac? ----------
newer_than_this_mac() {  # is macOS version $1 newer than the one running?
    printf '%s\n%s\n' "$1" "$VER" | awk -F. '
        NR == 1 { a = $1 + 0; b = $2 + 0; c = $3 + 0 }
        NR == 2 { x = $1 + 0; y = $2 + 0; z = $3 + 0 }
        END { exit !(a > x || (a == x && (b > y || (b == y && c > z)))) }'
}

add_problem() {  # add_problem <app name> <reason>: adds one "name<TAB>reason" line to APP_PROBLEMS
    APP_PROBLEMS="$APP_PROBLEMS$1$TAB$2
"
}

check_apps() {  # sets APP_COUNT and APP_PROBLEMS (one line per app that cannot run on this Mac)
    APP_COUNT=0
    APP_PROBLEMS=''
    for app in "$APPS"/*.app "$APPS"/*/*.app; do
        info="$app/Contents/Info.plist"
        [ -f "$info" ] || continue
        APP_COUNT=$((APP_COUNT + 1))
        name=$(basename "$app" .app)
        exe=$(plutil -extract CFBundleExecutable raw -o - "$info" 2>/dev/null)
        case "$(file -b -L "$app/Contents/MacOS/${exe:-$name}" 2>/dev/null)" in
            *x86_64*) ;;
            *arm64*) add_problem "$name" "made only for Apple's own chips (M1 or later)"; continue ;;
            *i386*|*ppc*) add_problem "$name" "an old 32-bit app; no macOS since 10.15 runs these"; continue ;;
        esac
        min=$(plutil -extract LSMinimumSystemVersion raw -o - "$info" 2>/dev/null)
        if [ -n "$min" ] && newer_than_this_mac "$min"; then
            add_problem "$name" "needs macOS $min or newer"
        fi
    done
}

app_problem_lines() {  # the problems as "Name: reason" lines, for the report
    printf '%s' "$APP_PROBLEMS" | awk -F "$TAB" '{ print $1 ": " $2 }'
}

show_app_check() {
    if [ -z "$APP_PROBLEMS" ]; then
        say "App check: $APP_COUNT apps in Applications. None of them is made only for"
        say "Apple's own chips or for a newer macOS."
        return 0
    fi
    say "App check: $APP_COUNT apps in Applications. These cannot run on this Mac:"
    # one line per app; when name and reason do not fit in 79 columns, the reason goes below
    printf '%s' "$APP_PROBLEMS" | awk -F "$TAB" '
        function cut(text, n) {  # the first n bytes of text, never ending inside a UTF-8 letter
            while (n > 0 && substr(text, n + 1, 1) >= "\200" && substr(text, n + 1, 1) <= "\277") n--
            return substr(text, 1, n)
        }
        {
        name = length($1) > 70 ? cut($1, 67) "..." : $1
        line = "  " name ": " $2
        if (length(line) <= 79) { print line } else { print "  " name ":"; print "      " $2 }
    }'
    say "The others passed this check. For an app made only for Apple's chips, look"
    say "on the maker's website for an Intel or Universal version."
}

# ---------- devices, for the report ----------
hide_private() {  # drops serial numbers and IDs, blanks hardware addresses
    grep -v -i -E 'serial|address|unique id|uuid' |
        sed -E -e 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g' -e 's/ *\(id=[0-9]+\)//g'
}

hide_paths() {  # home folder and volume names inside paths can be personal
    sed -E -e 's|/Users/[^/]+|/Users/USER|g' -e 's|/Volumes/[^/]+|/Volumes/STICK|g'
}

hide_addresses() {  # the report's last guard: blanks MAC and IPv4 addresses, whatever printed them
    # each line gets a space at both ends, so an address always has a neighbour and the pattern
    # needs no ^ or $ inside a group; the second pass catches an address right after another
    sed -E -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' -e 's/^/ /' -e 's/$/ /' \
        -e 's/([^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.])/\1x.x.x.x\3/g' \
        -e 's/([^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.])/\1x.x.x.x\3/g' -e 's/^ //' -e 's/ $//'
}

hardware() {  # camera models, audio, Bluetooth state, USB device names and SSD link; no personal names
    system_profiler -timeout "$PROFILER_SECONDS" SPCameraDataType SPAudioDataType \
        SPBluetoothDataType SPUSBHostDataType SPNVMeDataType 2>/dev/null |
        awk 'BEGIN { skip = -1 }
            /^[A-Za-z]/ { part = $1; print; next }
            part == "NVMExpress:" && /^ *(Model|TRIM Support|Link Width|Link Speed|S\.M\.A\.R\.T\. status): ./ { print; next }
            part == "Camera:" && /Model ID:/ { print; next }   # not the names: an iPhone camera carries its owner
            part == "Audio:" && /(Output Source|Input Source|Transport):/ { print; next }
            part == "Bluetooth:" && /(State|Chipset|Firmware Version|Transport):/ { print; next }
            part == "USB:" {
                if ($0 ~ /^[ \t]*$/) next   # a blank line says nothing about depth: it must not end a skip
                match($0, /^ */); indent = RLENGTH
                if (skip >= 0 && indent > skip) next   # inside a storage subtree: volume names
                skip = -1
                if ($0 ~ /^ *(Media|Volumes):$/) { skip = indent; next }
                if ($0 ~ /:$/) print
            }' | hide_private
}

report_text() {  # what Claude needs to know about this Mac; write_report masks paths
    say "speedup.sh report $(date '+%Y-%m-%d %H:%M:%S %z')"
    say "macOS $VER ($BUILD); boot setup on stick: $SETUP; csr-active-config: $CSR"
    say "WhateverXe=$WEX AMFIAnchor=$AMFI TGL-framebuffer=$TGL accelerator=$ACCEL package=$PACKAGE"
    say "cpu: $(sysctl -n machdep.cpu.brand_string 2>/dev/null); xcpm mode: $(sysctl -n machdep.xcpm.mode 2>/dev/null); memory bytes: $(sysctl -n hw.memsize 2>/dev/null)"
    say "cpu threads: $(sysctl -n hw.physicalcpu 2>/dev/null) cores, $(sysctl -n hw.logicalcpu 2>/dev/null) threads"
    say "--- speed test (Speed-test/cpubench.pl; seconds, lower is faster)"
    say "speed test: ${SPEED:-could not run}"
    say "power: $POWER;$(pmset -g ps 2>/dev/null | sed -n 2p | hide_private)"
    windows_lines | sed 's/^/Windows reference: /'
    say "--- memory, load and power settings"
    memory_pressure 2>/dev/null | tail -n 1
    say "swap: $(sysctl -n vm.swapusage 2>/dev/null)"
    say "load: $(sysctl -n vm.loadavg 2>/dev/null)"
    pmset -g 2>/dev/null | grep -E 'lowpowermode|hibernatemode|standby|powernap'
    say "--- thermal and speed limits (pmset -g therm)"
    pmset -g therm 2>/dev/null
    say "--- busiest processes (percent of one core; program names only)"
    ps -Ao pcpu=,comm= 2>/dev/null | sort -rn | head -n 8 | sed -E 's|^( *[0-9.]+ ).*/|\1|'
    say "--- app check: $APP_COUNT apps in $APPS"
    app_problem_lines
    say "--- non-Apple kexts running"
    printf '%s\n' "$LOADED" | awk 'NR > 1 && $6 !~ /^com\.apple\./ { print $6, $7 }'
    say "--- graphics"
    printf '%s\n' "$DISPLAYS" |
        grep -E 'Chipset Model|Bus:|VRAM|Vendor|Device ID|Metal|Resolution|Display Type|Online'
    say "--- devices macOS sees"
    say "$HARDWARE"
    say "--- network (names only)"
    networksetup -listallhardwareports 2>/dev/null | grep -E 'Hardware Port:|Device:'
    ioreg -r -c IONetworkInterface -d 1 -w0 2>/dev/null | grep -E '"(BSD Name|IOBuiltin|IOPrimaryInterface)"'
    say "--- graphics package files"
    ls -d /Library/Extensions/AppleIntelTGL*.kext /Library/GPUBundles/AppleIntelTGL* 2>/dev/null
    ls -l /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null | awk '{ print $5, $6, $7, $8, $9 }'
    say "--- install.log, WhateverXe lines (host name removed)"
    grep -i whateverxe "$INSTALL_LOG" 2>/dev/null | tail -n 30 | awk '{ $3 = ""; print }'
}

write_report() {  # writes through a temporary file; returns 1 if the stick cannot be written
    tmp="$STICK/speedup-report.tmp"
    if ! { report_text 2>&1 | hide_paths | hide_addresses > "$tmp"; } 2>/dev/null || [ ! -s "$tmp" ]; then
        rm -f "$tmp" 2>/dev/null
        return 1
    fi
    if [ -f "$REPORT" ]; then mv -f "$REPORT" "$STICK/speedup-report-previous.txt"; fi
    mv -f "$tmp" "$REPORT" && sync
}

# ---------- measure first, before a step can start anything else ----------
POWER=$(power_source)
SPEED=$(speed_test)
check_apps
HARDWARE=$(hardware)
DISPLAYS=$(system_profiler -timeout "$PROFILER_SECONDS" SPDisplaysDataType 2>/dev/null)

# ---------- the next step ----------
FINAL=no
rule
say "Speed-up helper    macOS $VER    boot setup on the stick: $SETUP"
say "WhateverXe: $WEX   AMFIAnchor: $AMFI   graphics package: $PACKAGE   acceleration: $ACCEL"
rule

if [ "$ACCEL" = yes ] && [ "$TGL" = yes ]; then
    FINAL=yes
    say "Graphics acceleration is ON."
    printf '%s\n' "$DISPLAYS" | grep -E 'Chipset Model|Metal|Resolution' | sed -E 's/^ +/  /' | cut -c1-79
    say ""
    say "All done. Keep the stick on boot setup 2."
    say "After any macOS update, run this line again. It tells you if the graphics"
    say "package needs installing again."

elif ! version_ok; then
    say "Your macOS is $VER. The graphics package installs only on macOS 15.8.x"
    say "(Sequoia) or macOS 26.7 and newer (Tahoe)."
    say ""
    say "Nothing was changed. Next: restart into Windows, plug in the stick and"
    say "tell Claude: back. Claude reads your version from the stick and gives you"
    say "the exact update steps."

elif [ "$PACKAGE" = yes ] && [ "$WEX" = no ]; then
    say "The graphics package is installed, but WhateverXe is not running."
    say "The package needs boot setup 2. Switch the stick back to setup 2?"
    say "(If you left setup 2 because macOS did not start with it, type no"
    say "and tell Claude.)"
    if confirm && use_setup 2-graphics; then
        say "Done. The stick now starts with setup 2. Next:"
        restart_steps
    fi

elif [ "$PACKAGE" = yes ]; then
    say "The graphics package is installed and WhateverXe is running, but the"
    say "graphics driver is not active yet."
    say ""
    say "If you have not restarted since installing it:"
    restart_steps
    say ""
    say "If you already restarted (or just updated macOS): install the package again."
    say "It rebuilds the driver list. Open the installer now?"
    if confirm; then
        say "In the Installer: Continue > Install > Continue Installation >"
        say "your Mac password > Install Software. When it says the installation"
        say "was successful, click Restart."
        say "Then tap F12, choose the USB entry, and run this line again."
        say "Still not active after that? Restart into Windows and tell Claude: back."
        open "$PKG"
    fi

elif [ "$WEX" = yes ] && [ "$AMFI" = yes ]; then
    say "STEP 2 of 3: install the graphics package."
    say "Boot setup 2 works: WhateverXe and AMFIAnchor are running."
    say ""
    say "The Installer window opens now. In it:"
    say "  1. Click Continue."
    say "  2. Click Install. If it asks whether you are sure, click"
    say "     Continue Installation."
    say "  3. Type the password you use to log in to this Mac. Click Install Software."
    say "  4. Wait 1 to 5 minutes. When it says the installation was successful,"
    say "     click Restart."
    say "  5. Tap F12, choose the USB entry. When macOS is back, run this line again:"
    say "       $LINE"
    say ""
    say "If the Installer shows an error: take a photo, click Close and do not restart."
    say "Restart into Windows later and tell Claude: back."
    open "$PKG"

elif [ "$SETUP" = 2-graphics ]; then
    say "The stick is already on boot setup 2, but WhateverXe is not running yet."
    say ""
    say "If you have not restarted since switching:"
    restart_steps
    say ""
    say "If you already restarted: restart into Windows, plug in the stick and tell"
    say "Claude: back."

else
    say "STEP 1 of 3: switch the USB stick to boot setup 2 (graphics)."
    say ""
    say "This changes only files on the USB stick. Nothing on your Mac's disk changes."
    say "If macOS does not start with setup 2: start Windows, double-click BOOT-SETUP"
    say "on the stick and press 1. That puts back the setup you use now."
    say ""
    if confirm && use_setup 2-graphics; then
        say ""
        say "Done. The stick now starts with setup 2. Next:"
        restart_steps
    fi
fi

if write_report; then SAVED=yes; else SAVED=no; fi
if [ "$FINAL" = yes ]; then
    rule
    show_speed
    say ""
    show_app_check
    if low_power_on; then
        say ""
        say "Low Power Mode is on, and it slows the processor down. To turn it off:"
        say "  Apple menu > System Settings > Battery."
        say "  Then next to Low Power Mode choose Never."
        say "  (If Battery shows Energy Mode instead, choose Automatic in both menus.)"
    fi
    say ""
    say "Run the same line any time to repeat the speed check and the app check."
fi
rule
if [ "$SAVED" = yes ]; then
    say "(A short report for Claude was saved on the stick: speedup-report.txt)"
else
    say "(The report could not be saved on the stick. Is the stick still plugged"
    say "in, with some free space? Then run the line again.)"
fi
