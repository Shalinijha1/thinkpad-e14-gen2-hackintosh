MACOS INSTALLER STICK - ThinkPad E14 Gen 2 (Intel), test run 5
==============================================================

The picture guide is GUIDE.html on this stick (double-click it on Windows).
Claude also gave you the same guide as a link, to follow on your phone.
Nothing in this test changes the laptop's own disk. Windows stays as it is.

A. ON WINDOWS (2 minutes)
   Double-click SET-WIFI on this stick. The Wi-Fi name is filled in:
   type your password, click "Save to USB stick", then OK.
   The password is saved as plain text on this stick only (Claude never
   sees it). "Remove saved Wi-Fi" in the same window wipes it again.
   A router set to "WPA3 only" will not work; use WPA2 or a phone hotspot.

B. START FROM THE STICK
   Charger in, USB mouse in, and the stick stays in the same port.
   Restart. Tap F12 about once a second until the Boot Menu appears.
   (No Boot Menu? Restart, press Enter at the red ThinkPad logo, then F12.)
   Choose the line with USB or SanDisk and press Enter.
   Slow white text for about a minute is normal.

C. AT THE OPENCORE MENU, PRESS 1

       OpenCore Boot Menu

       > 1. Install macOS from USB (external) (dmg)
         2. Windows

   "(external)" means "on the USB stick". This IS the right entry.
   The menu waits for you; there is no countdown.
   If 1 does nothing: arrow keys until > is in front of 1, then Enter.

D. WAIT 5 TO 20 MINUTES
   About 45 seconds more of slow text, ending with a line containing
   EXITBS:START (last time it froze there). Then smaller, faster macOS
   text, then the macOS Recovery window.
   Take a photo if nothing changes for 10 minutes, you see "panic",
   a circle with a line through it, or it restarts by itself.

E. IN MACOS RECOVERY
   Choose English if asked. Do NOT click Reinstall macOS or Disk Utility.
   Menu bar: Utilities > Terminal. Type exactly this, then press Return:

       sh /Volumes/*/mac-check.sh

   (* is Shift+8.) Wait about 5 minutes for DONE. Then Apple menu > Shut Down.
   "No such file or directory"? Open Disk Utility only for this: click
   NO NAME, click Mount, close Disk Utility, then type the line again.

F. BACK ON WINDOWS
   Switch on normally (if the OpenCore menu appears, press 2).
   Tell Claude: back

IF SOMETHING GOES WRONG
   Photo first. Hold the power button for 10 seconds. Switch on, tap F12,
   choose USB, then press 2 (Windows) at the OpenCore menu.
   Tell Claude: back

The Post-install folder is for after macOS is installed. Leave it alone for now.
