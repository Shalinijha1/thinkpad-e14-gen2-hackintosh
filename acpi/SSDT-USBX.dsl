/* EC is already named \_SB.PC00.LPCB.EC, so no fake EC is needed; only USB power properties. */
DefinitionBlock ("", "SSDT", 2, "E14G2", "USBX", 0x00000000)
{
    Scope (\_SB)
    {
        Device (USBX)
        {
            Name (_ADR, Zero)
            Method (_DSM, 4, NotSerialized)
            {
                If ((Arg2 == Zero))
                {
                    Return (Buffer (One) { 0x03 })
                }
                Return (Package (0x08)
                {
                    "kUSBSleepPortCurrentLimit", 0x0BB8,
                    "kUSBSleepPowerSupply", 0x13EC,
                    "kUSBWakePortCurrentLimit", 0x0BB8,
                    "kUSBWakePowerSupply", 0x13EC
                })
            }
            Method (_STA, 0, NotSerialized)
            {
                If (_OSI ("Darwin")) { Return (0x0F) }
                Return (Zero)
            }
        }
    }
}
