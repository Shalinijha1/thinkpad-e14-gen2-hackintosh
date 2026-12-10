#!/bin/sh
# rescue-graphics.sh - only for when macOS no longer starts after installing the
# WhateverXe graphics package.
#
# Run it in macOS Recovery (Utilities > Terminal):   sh /Volumes/*/rescue-graphics.sh
#
# It deletes the graphics package's files from the macOS on the internal disk
# (the same files the official uninstaller removes) and the driver list built from
# them, so macOS starts the way it did before. It asks first. Documents, apps and
# settings are not touched.

PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
say() { printf '%s\n' "$*"; }
ITEMS='Library/Extensions/AppleIntelTGLCompat.kext
Library/Extensions/AppleIntelTGLGraphics.kext
Library/Extensions/AppleIntelTGLGraphicsFramebuffer.kext
Library/GPUBundles/AppleIntelTGLGraphicsGLDriver.bundle
Library/GPUBundles/AppleIntelTGLGraphicsMTLDriver.bundle
Library/GPUBundles/AppleIntelTGLGraphicsVADriver.bundle
Library/GPUBundles/XeCompilerAdapter.bundle
Library/GPUBundles/XeMetalCompiler.bundle
Library/GPUBundles/XeOpenCL
Library/KernelCollections/AuxiliaryKernelExtensions.kc'

# Recovery can leave the macOS data volume unmounted: mount every APFS volume with the Data role.
for dev in $(diskutil apfs list 2>/dev/null | awk '/\(Role\):/ && /\(Data\)/ { print $(NF-1) }'); do
    diskutil mount "$dev" >/dev/null 2>&1
done

count=0
target=
for vol in /Volumes/*; do
    if [ -d "$vol/Library/Extensions/AppleIntelTGLCompat.kext" ] ||
        [ -d "$vol/Library/Extensions/AppleIntelTGLGraphicsFramebuffer.kext" ]; then
        count=$((count + 1))
        target=$vol
    fi
done

if [ "$count" -eq 0 ]; then
    say "No graphics package files were found on a mounted macOS disk."
    say "If FileVault is on: open Disk Utility, click the volume whose name ends in"
    say "\"- Data\", click Mount, type your Mac password, quit Disk Utility, then run"
    say "this line again. Otherwise there is nothing to remove: tell Claude."
    exit 1
fi
if [ "$count" -gt 1 ]; then
    say "More than one macOS disk has these files. Nothing was changed. Tell Claude."
    exit 1
fi

say "Graphics package found on: $target"
say "These items will be deleted:"
printf '%s\n' "$ITEMS" | while IFS= read -r rel; do
    if [ -e "$target/$rel" ]; then say "  $rel"; fi
done
printf 'Type yes and press Return to delete them: '
read -r answer
if [ "$answer" != yes ]; then
    say "Nothing was changed."
    exit 0
fi

printf '%s\n' "$ITEMS" | while IFS= read -r rel; do
    if [ -e "$target/$rel" ]; then
        rm -rf "$target/$rel" && say "  deleted $rel"
    fi
done
rm -f "$target"/private/var/db/receipts/org.b00t0x.WhateverXe.*
sync
printf '%s\n' "$ITEMS" | while IFS= read -r rel; do
    if [ -e "$target/$rel" ]; then say "  STILL THERE: $rel"; fi
done
say ""
say "Done. Next: Apple menu > Restart. Tap F12 and choose the USB entry."
say "macOS starts without the graphics driver, like before. Then tell Claude: back."
