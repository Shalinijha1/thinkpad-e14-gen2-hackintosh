/*
 * SSDT-USB-Reset for ThinkPad E14 Gen 2 (Tiger Lake-LP, 500-series PCH).
 * Hides the ACPI root hub \_SB.PC00.XHCI.RHUB from macOS only, so macOS
 * enumerates the USB ports itself. Without this, 400/500-series and
 * Ice/Tiger Lake laptops commonly stall at "Still waiting for root device"
 * when booting from USB. Same fix OpCore-Simplify selects for this chipset
 * ("USB Reset"). RHUB has no _STA in the DSDT, so no rename is needed.
 * Windows and other OSes still get 0x0F (present).
 */
DefinitionBlock ("", "SSDT", 2, "E14G2", "UsbReset", 0x00001000)
{
    External (_SB_.PC00.XHCI.RHUB, DeviceObj)

    Scope (_SB.PC00.XHCI.RHUB)
    {
        Method (_STA, 0, NotSerialized)  // _STA: Status
        {
            If (_OSI ("Darwin"))
            {
                Return (Zero)
            }
            Else
            {
                Return (0x0F)
            }
        }
    }
}
