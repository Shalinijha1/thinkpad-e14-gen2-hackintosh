# Boot test, attempt 5

Nothing on your laptop's internal disk changes in this test. Windows stays exactly as it is.
The same steps with pictures are in `GUIDE.html` on the stick and at the link Claude sent.

**What's different:** at the OpenCore menu you just press **1**. The words "(external)" and "(dmg)" only mean "the installer on the USB stick". The previous guide said never to choose "(external)". That rule was wrong, and it stopped you at the right entry.

## Before you start
- Plug in the charger and your USB mouse. Leave the stick in the same port the whole time.
- Open the guide on your phone.

## A. Put your Wi-Fi on the stick (on Windows, 2 minutes)
1. Open File Explorer and click the USB drive (D:).
2. Double-click **SET-WIFI**. The Wi-Fi name is filled in. Type your password, click **Save to USB stick**, then **OK**.
- The password is saved as plain text, only on the stick. Claude never sees it. **Remove saved Wi-Fi** in the same window wipes it again.
- A router set to "WPA3 only" won't work. Use WPA2 or a phone hotspot.

## B. Start from the USB stick
1. Restart the laptop. Tap **F12** about once a second until the **Boot Menu** appears.
   - If Windows starts instead, restart and try again, or press **Enter** at the red ThinkPad logo and then **F12**.
2. Choose the entry with **USB** or **SanDisk** and press **Enter**.
3. Slow white text for about a minute is normal: OpenCore is writing notes onto the stick.

## C. At the OpenCore menu, press 1
```
OpenCore Boot Menu

> 1. Install macOS from USB (external) (dmg)
  2. Windows

 |Shutdown|  |Restart|

Choose the Operating System:
```
- The menu waits. There is no countdown.
- Pressing **1** starts entry 1 even if the `>` sits in front of 2.
- If pressing 1 does nothing, use the arrow keys until `>` is in front of 1, then press **Enter**.
- If there is no "Install macOS from USB" line, take a photo, press **2** for Windows, and tell Claude.

## D. Wait (5 to 20 minutes)
1. About 45 seconds more of the same slow text. It ends with a line containing `EXITBS:START`. **Last time it froze there.**
2. Then macOS's own text should follow: smaller and faster. Pauses of a few minutes are normal, because the stick is slow.
3. Then the macOS Recovery window appears.

**Take a photo of the screen if:**
- nothing changes for **10 minutes**
- you see the word **panic**
- you see **"Still waiting for root device"** or a **circle with a line through it**
- the screen stays **black for 5 minutes**, or the laptop **restarts by itself**

## E. In macOS Recovery, run the check (about 5 minutes)
1. If asked for a language, choose **English**.
2. **Don't click "Reinstall macOS" or "Disk Utility".**
3. In the menu bar, click **Utilities → Terminal**, type this and press **Return**:
   ```
   sh /Volumes/*/mac-check.sh
   ```
   The `*` is **Shift + 8**. There is one space, after `sh`.
4. Lines `[1/11]` to `[11/11]` appear, then a box that says **DONE**.
5. Open the Apple menu and choose **Shut Down**.
- If Terminal says "No such file or directory": open **Disk Utility** (only for this), click **NO NAME**, click **Mount**, close Disk Utility, and type the line again.

## F. Back on Windows
Switch on normally. If the OpenCore menu appears, press **2**. Tell Claude: **back**.

## If something goes wrong
1. Take a photo of the screen first.
2. Hold the power button for 10 seconds.
3. Switch on, tap **F12**, choose the USB entry, and press **2** at the OpenCore menu. Starting Windows this way saves any crash report onto the stick.
4. Tell Claude **back** and send the photo.
