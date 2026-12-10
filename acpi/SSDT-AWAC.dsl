/* E14 Gen 2: DSDT AWAC/_STA returns 0x0F when STAS==0, RTC/_STA when STAS==1.
 * Under macOS set STAS=1 so the legacy RTC (PNP0B00) is used and AWAC is hidden. */
DefinitionBlock ("", "SSDT", 2, "E14G2", "AWAC", 0x00000000)
{
    External (STAS, FieldUnitObj)
    Scope (\_SB)
    {
        Method (_INI, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                STAS = One
            }
        }
    }
}
