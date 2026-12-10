# End-to-end test of stick\tools\set-wifi.ps1 on a scratch copy of the stick layout.
# Uses made-up network names only; never touches the real stick or the user's Wi-Fi settings.
# Usage: powershell -NoProfile -STA -ExecutionPolicy Bypass -File test_set_wifi.ps1 <staged-stick-dir> <output-dir>
param([Parameter(Mandatory)][string]$StickDir, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'

$root = Join-Path $OutDir 'setwifi-e2e'
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
$plistRel = 'EFI\OC\Kexts\itlwm.kext\Contents\Info.plist'
New-Item -ItemType Directory -Force -Path (Split-Path (Join-Path $root $plistRel)), (Join-Path $root 'tools') | Out-Null
Copy-Item -LiteralPath (Join-Path $StickDir $plistRel) -Destination (Join-Path $root $plistRel)
$originalBytes = [IO.File]::ReadAllBytes((Join-Path $root $plistRel))

# Library copy of the tool: everything before the start section, returning the form instead of showing it.
$source = [IO.File]::ReadAllText((Join-Path $StickDir 'tools\set-wifi.ps1'))
$library = $source.Substring(0, $source.IndexOf('# ---------------------------------------------------------------- start'))
$capture = @'
$form.StartPosition = 'Manual'
    $form.Location = New-Object System.Drawing.Point(-32000, -32000)
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
        try {
            $form.Refresh()
            $bitmap = New-Object System.Drawing.Bitmap $form.Width, $form.Height
            $form.DrawToBitmap($bitmap, (New-Object System.Drawing.Rectangle 0, 0, $form.Width, $form.Height))
            $bitmap.Save($CapturePath, [System.Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()
        } finally {
            $form.Close()
        }
    })
    [void]$form.ShowDialog()
'@
$library = $library.Replace('[void]$form.ShowDialog()', $capture)
$libPath = Join-Path $root 'tools\set-wifi-lib.ps1'
[IO.File]::WriteAllText($libPath, $library)
. $libPath

function Assert-True([bool]$Condition, [string]$What) {
    if (-not $Condition) { throw "FAIL: $What" }
    Write-Output "PASS $What"
}

$plist = Join-Path $root $plistRel
Save-WifiToStick -Ssid 'Test Net' -Password 'abcdefgh123'
$bytes = [IO.File]::ReadAllBytes($plist)
Assert-True (Test-Path -LiteralPath $BackupPath) 'backup created on first save'
Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($BackupPath)) -eq [Convert]::ToBase64String($originalBytes)) 'backup is byte-identical to the original'
Assert-True (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) 'no BOM written'
$crBefore = @($originalBytes | Where-Object { $_ -eq 13 }).Count
$crAfter = @($bytes | Where-Object { $_ -eq 13 }).Count
Assert-True (($crBefore -eq 0) -eq ($crAfter -eq 0)) "line-ending style kept (CR bytes before=$crBefore after=$crAfter)"
Assert-True ((Get-SavedWifiSummary) -eq 'Saved on the stick now: Test Net') 'summary shows the saved network'
Save-WifiToStick -Remove
Assert-True ((Get-SavedWifiSummary) -eq 'Saved on the stick now: no Wi-Fi.') 'remove leaves no network'
Save-WifiToStick -Ssid 'Second Net' -Password 'zyxwvuts99'
Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($BackupPath)) -eq [Convert]::ToBase64String($originalBytes)) 'backup not overwritten by later saves'
Assert-True ((Get-SavedWifiSummary) -eq 'Saved on the stick now: Second Net') 'save after remove works'

# Render the window to a picture (not shown on screen), with a made-up current network name.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::ThrowException)
function Get-CurrentWifiName { return 'Example Wi-Fi' }
$CapturePath = Join-Path $OutDir 'setwifi-window.png'
if (Test-Path -LiteralPath $CapturePath) { Remove-Item -LiteralPath $CapturePath }
Show-WifiWindow    # shown off every screen (-32000,-32000), captured, closed
Assert-True (Test-Path -LiteralPath $CapturePath) "window picture written: $CapturePath"
Remove-Item -LiteralPath $root -Recurse -Force
Write-Output 'E2E PASS'
