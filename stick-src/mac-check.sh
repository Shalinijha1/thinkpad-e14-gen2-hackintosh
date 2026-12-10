#!/bin/sh
# mac-check.sh - read-only check of how macOS sees this ThinkPad E14 Gen 2 (Intel).
#
# Run it in macOS Recovery: menu bar > Utilities > Terminal, then type
#     sh /Volumes/*/mac-check.sh
# and press Return.
#
# It writes ONE file, mac-check-report.txt, next to itself on the USB stick.
# It never writes to the laptop's own disk: every disk command below either lists
# information or reads data into /dev/null, and reading cannot change a disk.
#
# In the report every step is framed by "STEP n START" and "STEP n DONE" lines.
# A step with a START line but no DONE line is where the laptop froze or was switched off.

LC_ALL=C
export LC_ALL

TOTAL_STEPS=11
STEP_NO=0
FOUR_MIB=4194304

HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
if [ -z "$HERE" ]; then
  echo "Could not find the USB stick. Type exactly:  sh /Volumes/*/mac-check.sh"
  exit 1
fi
REPORT="$HERE/mac-check-report.txt"
PREVIOUS="$HERE/mac-check-report-previous.txt"

tell() {                      # a progress line on the screen
  printf '%s\n' "$*" 2>/dev/null >/dev/tty || printf '%s\n' "$*"
}

note() {                      # a line in the report
  printf '%s\n' "$*" >> "$REPORT"
}

hide_macs() {                 # hardware addresses are not needed for the diagnosis
  sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g'
}

run_step() {                  # run_step "title" function_name
  STEP_NO=$((STEP_NO + 1))
  tell "[$STEP_NO/$TOTAL_STEPS] $1"
  note ""
  note "===== STEP $STEP_NO START: $1 ($(date '+%H:%M:%S')) ====="
  sync
  "$2" >> "$REPORT" 2>&1
  note "===== STEP $STEP_NO DONE: $1 ($(date '+%H:%M:%S')) ====="
  sync
}

internal_disks() {            # whole internal physical disks, e.g. "disk0"
  diskutil list internal physical 2>/dev/null | sed -n 's#^/dev/\(disk[0-9][0-9]*\) .*#\1#p'
}

disk_bytes() {
  diskutil info "$1" 2>/dev/null | grep 'Disk Size' | sed -n 's/.*(\([0-9][0-9]*\) Bytes).*/\1/p' | head -n 1
}

read_into_null() {            # read_into_null disk block_size skip count "label"
  echo "--- read $5"
  tell "      reading $5 ..."
  dd if="/dev/r$1" of=/dev/null bs="$2" skip="$3" count="$4"
  sync
}

step_system() {
  sw_vers
  uname -a
  date
  uptime
  csrutil status
  echo "boot-args: $(nvram boot-args 2>&1)"
  echo "csr-active-config: $(nvram csr-active-config 2>&1)"
  echo "opencore-version: $(nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:opencore-version 2>&1)"
}

step_cpu() {
  sysctl -n machdep.cpu.brand_string
  sysctl machdep.cpu.family machdep.cpu.model machdep.cpu.stepping \
         machdep.cpu.core_count machdep.cpu.thread_count hw.memsize
  echo "--- power management (xcpm):"
  sysctl -a 2>/dev/null | grep -i xcpm | head -n 60
}

step_kexts() {
  echo "--- loaded drivers that are not Apple's (they come from the USB stick):"
  if command -v kmutil >/dev/null 2>&1; then
    kmutil showloaded 2>/dev/null | grep -v 'com\.apple\.'
  else
    kextstat 2>/dev/null | grep -v 'com\.apple\.'
  fi
}

step_disks() {
  ls /Volumes
  diskutil list
}

step_ssd_info() {
  system_profiler -timeout 60 SPNVMeDataType
  for d in $(internal_disks); do
    echo "--- diskutil info $d"
    diskutil info "$d"
  done
}

step_graphics_usb() {
  system_profiler -timeout 60 SPDisplaysDataType
  system_profiler -timeout 60 SPUSBHostDataType SPUSBDataType | hide_macs | head -n 200
}

step_audio() {
  for name in HDEF HDAS; do
    echo "--- ioreg $name"
    ioreg -l -w0 -r -n "$name" -d 1 | grep -E '"(class-code|layout-id|alc-layout-id|vendor-id|device-id|subsystem-id)"'
  done
  echo "--- AppleHDAController attached:"
  ioreg -w0 -r -c AppleHDAController -d 1 | head -n 5
  system_profiler -timeout 60 SPAudioDataType | head -n 40
}

step_network() {
  ifconfig -a | hide_macs
  echo "--- ping apple.com"
  ping -c 3 -t 10 apple.com
  echo "--- https://www.apple.com"
  curl -sS -I --max-time 15 https://www.apple.com | head -n 3
}

step_power() {
  pmset -g batt
  pmset -g | head -n 30
}

step_kernel_log() {
  dmesg | grep -iE 'itlwm|nvme|panic|error|fail|timeout|AppleALC|AppleHDA|stall|watchdog|VoodooPS2|USBToolBox' \
        | grep -viE 'ssid|passw|psk' | hide_macs | tail -n 300
}

step_ssd_read_test() {
  disks=$(internal_disks)
  if [ -z "$disks" ]; then
    echo "RESULT: macOS sees NO internal disk."
    return
  fi
  for d in $disks; do
    bytes=$(disk_bytes "$d")
    echo "disk=$d bytes=${bytes:-unknown}"
    if [ -z "$bytes" ]; then
      echo "size unknown, read test skipped for $d"
      continue
    fi
    blocks=$((bytes / FOUR_MIB))
    read_into_null "$d" 4m 0 2048 "8 GiB at the start of $d"
    read_into_null "$d" 4m $((blocks / 2)) 2048 "8 GiB in the middle of $d"
    read_into_null "$d" 4m $((blocks - 600)) 512 "2 GiB near the end of $d"
    read_into_null "$d" 4k 2000000 51200 "200 MiB in small 4 KiB pieces from $d"
    for pause in 20 60; do
      echo "--- idle for $pause seconds (lets the SSD drop into a power-saving state)"
      tell "      waiting $pause seconds on purpose ..."
      sleep "$pause"
      read_into_null "$d" 1m $((pause * 1000)) 256 "256 MiB after $pause s idle from $d"
    done
    echo "RESULT: read test on $d finished without hanging."
  done
}

if [ -s "$REPORT" ]; then
  mv -f "$REPORT" "$PREVIOUS"
fi
if ! : > "$REPORT" 2>/dev/null; then
  echo "Could not write the report onto the USB stick: $REPORT"
  exit 1
fi

tell ""
tell "Mac check for the ThinkPad E14 Gen 2. It takes about 5 minutes."
tell "It only READS. Nothing on the laptop's own disk is changed."
tell ""
note "mac-check report, $(date)"
note "A STEP with a START line but no DONE line is where the laptop stopped."

run_step "System and OpenCore" step_system
run_step "Processor and power management" step_cpu
run_step "Drivers loaded from the USB stick" step_kexts
run_step "Disks" step_disks
run_step "Samsung SSD details" step_ssd_info
run_step "Graphics and USB" step_graphics_usb
run_step "Sound" step_audio
run_step "Wi-Fi and internet" step_network
run_step "Battery" step_power
run_step "Kernel messages" step_kernel_log
run_step "SSD read test, about 2 minutes, read-only" step_ssd_read_test

note ""
note "===== ALL STEPS FINISHED ($(date '+%H:%M:%S')) ====="
sync

tell ""
tell "=================================================="
tell "  DONE. The report is saved on the USB stick."
tell "  Next: Apple menu > Shut Down."
tell "  Then start Windows and tell Claude: back"
tell "=================================================="
