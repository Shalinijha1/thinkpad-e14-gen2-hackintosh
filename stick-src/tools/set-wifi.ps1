<#
.SYNOPSIS
  SET-WIFI: saves YOUR Wi-Fi name and password onto this USB stick, for the macOS installer.

.DESCRIPTION
  Started by double-clicking SET-WIFI.cmd in the top folder of the stick.

  The macOS installer downloads macOS from Apple, so it needs the internet. The laptop's
  Intel Wi-Fi works in the installer through the itlwm driver, which reads the network
  name and password from its own settings file on this stick:
      EFI\OC\Kexts\itlwm.kext\Contents\Info.plist
  This script changes only the WiFiConfig part of that one file; the rest of the file
  stays exactly as it was. Before its first change it keeps a copy of the original in
  tools\itlwm-Info.plist.original.

  It never reads passwords saved in Windows (it only reads the NAME of the network Windows
  is connected to, to fill in the name box), never shows the password unless you tick
  "Show password", and sends nothing anywhere.

.PARAMETER SelfTest
  Checks the editing logic on text in memory and prints PASS or FAIL.
  Opens no window and writes no file.
#>
[CmdletBinding()]
param([switch]$SelfTest)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$StickRoot     = Split-Path -Parent $PSScriptRoot
$PlistPath     = Join-Path $StickRoot 'EFI\OC\Kexts\itlwm.kext\Contents\Info.plist'
$BackupPath    = Join-Path $PSScriptRoot 'itlwm-Info.plist.original'
$Utf8NoBom     = New-Object System.Text.UTF8Encoding $false
$WifiSection   = [regex]'(?s)(<key>WiFiConfig</key>\s*<dict>)(?:\s*<key>[^<]*</key>\s*<dict>.*?</dict>)*(\s*</dict>)'
$SampleSsids   = @('ssdt', 'ssdt_5G', 'Redmi', 'CMCC-KtG6')
$MaxSsidBytes  = 32
$MinPassLength = 8
$MaxPassLength = 63
$FormWidth     = 440

# ---------------------------------------------------------------- editing the file

function Get-NewLine([string]$Text) {
    if ($Text.Contains("`r`n")) { return "`r`n" }
    return "`n"
}

function ConvertTo-PlistString([string]$Value) {
    # Escapes only what XML requires inside element text; quotes stay as typed.
    return $Value.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
}

function New-WifiEntryXml([string]$Ssid, [string]$Password, [string]$NewLine) {
    $in4 = "`t" * 4
    $in5 = "`t" * 5
    $lines = @(
        "$in4<key>WiFi_1</key>",
        "$in4<dict>",
        "$in5<key>password</key>",
        "$in5<string>$(ConvertTo-PlistString $Password)</string>",
        "$in5<key>ssid</key>",
        "$in5<string>$(ConvertTo-PlistString $Ssid)</string>",
        "$in4</dict>"
    )
    return $NewLine + ($lines -join $NewLine)
}

function Get-PlistValue($Dict, [string]$Key) {
    $node = $Dict.SelectSingleNode("key[.='$Key']/following-sibling::*[1]")
    if ($null -eq $node) { return $null }
    return $node.InnerText
}

function Get-WifiEntries([string]$Text) {
    # Parses the whole file as XML (throws if it is broken) and returns the saved networks.
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.PreserveWhitespace = $true
    $doc.LoadXml($Text)
    $keys = $doc.SelectNodes("//key[.='WiFiConfig']")
    if ($keys.Count -ne 1) { throw "Expected one WiFiConfig section, found $($keys.Count)." }
    $section = $keys[0].SelectSingleNode('following-sibling::*[1]')
    if ($null -eq $section -or $section.Name -ne 'dict') { throw 'The WiFiConfig section is not a dictionary.' }
    foreach ($entry in $section.SelectNodes('dict')) {
        [pscustomobject]@{
            Ssid     = Get-PlistValue $entry 'ssid'
            Password = Get-PlistValue $entry 'password'
        }
    }
}

function Set-WifiSection {
    param([string]$Text, [string]$Ssid, [string]$Password, [switch]$Remove)
    $match = $WifiSection.Match($Text)
    if (-not $match.Success) { throw 'The WiFiConfig section was not found in the Wi-Fi driver file.' }
    $entries = ''
    if (-not $Remove) { $entries = New-WifiEntryXml $Ssid $Password (Get-NewLine $Text) }
    $before = $Text.Substring(0, $match.Index)
    $after  = $Text.Substring($match.Index + $match.Length)
    return $before + $match.Groups[1].Value + $entries + $match.Groups[2].Value + $after
}

function Assert-WifiSection {
    param([string]$Text, [string]$Ssid, [string]$Password, [switch]$Remove)
    $entries = @(Get-WifiEntries $Text)
    if ($Remove) {
        if ($entries.Count -ne 0) { throw 'Check failed: a network is still saved after removing.' }
        return
    }
    if ($entries.Count -ne 1) { throw "Check failed: expected 1 saved network, found $($entries.Count)." }
    if ($entries[0].Ssid -cne $Ssid -or $entries[0].Password -cne $Password) {
        throw 'Check failed: what was saved is not exactly what was typed.'
    }
}

function Save-WifiToStick {
    param([string]$Ssid, [string]$Password, [switch]$Remove)
    if (-not (Test-Path -LiteralPath $PlistPath)) { throw "The Wi-Fi driver file is missing: $PlistPath" }
    if (-not (Test-Path -LiteralPath $BackupPath)) { Copy-Item -LiteralPath $PlistPath -Destination $BackupPath }
    $change = @{ Text = [IO.File]::ReadAllText($PlistPath, $Utf8NoBom) }
    if ($Remove) { $change.Remove = $true } else { $change.Ssid = $Ssid; $change.Password = $Password }
    $newText = Set-WifiSection @change
    $change.Text = $newText
    Assert-WifiSection @change
    [IO.File]::WriteAllText($PlistPath, $newText, $Utf8NoBom)
    if ([IO.File]::ReadAllText($PlistPath, $Utf8NoBom) -cne $newText) {
        throw 'The stick did not read back what was written. Try another USB port and run SET-WIFI again.'
    }
}

function Test-WifiInput([string]$Ssid, [string]$Password) {
    # Returns a message for the user, or '' when the details can be saved.
    if ($Ssid.Trim().Length -eq 0) { return 'Type the Wi-Fi name.' }
    if ([Text.Encoding]::UTF8.GetByteCount($Ssid) -gt $MaxSsidBytes) { return 'That Wi-Fi name is too long. Wi-Fi names have at most 32 letters.' }
    if ($Ssid -match '[\x00-\x1F\x7F]') { return 'The Wi-Fi name contains an invisible character. Type it again.' }
    if ($Password.Length -eq 0) { return '' }
    if ($Password.Length -lt $MinPassLength -or $Password.Length -gt $MaxPassLength) { return 'A Wi-Fi password has 8 to 63 characters. Check it and try again.' }
    if ($Password -match '[^\x20-\x7E]') { return 'The password contains a character that Wi-Fi passwords cannot have. Check it and try again.' }
    return ''
}

function Get-CurrentWifiName {
    # Best effort, to pre-fill the name box: the NAME of the network Windows uses now.
    # Saved passwords are never read. If this fails, the box simply starts empty.
    try {
        foreach ($line in (& netsh.exe wlan show interfaces)) {
            if ($line -match '^\s*SSID\s*:\s*(.+?)\s*$') { return $Matches[1] }
        }
    } catch {
        Write-Verbose "Could not read the current Wi-Fi name: $($_.Exception.Message)"
    }
    return ''
}

function Get-SavedWifiSummary {
    try {
        $entries = @(Get-WifiEntries ([IO.File]::ReadAllText($PlistPath, $Utf8NoBom)))
    } catch {
        return "Could not read the Wi-Fi file on the stick: $($_.Exception.Message)"
    }
    if ($entries.Count -eq 0) { return 'Saved on the stick now: no Wi-Fi.' }
    $names = @($entries | ForEach-Object { $_.Ssid })
    if (@($names | Where-Object { $SampleSsids -notcontains $_ }).Count -eq 0) {
        return "Saved on the stick now: only the driver's example networks, not yours."
    }
    return 'Saved on the stick now: ' + ($names -join ', ')
}

# ---------------------------------------------------------------- the window

function Show-Message($Owner, [string]$Text, [string]$Title, [string]$Icon) {
    $buttons = [System.Windows.Forms.MessageBoxButtons]::OK
    $kind = [System.Windows.Forms.MessageBoxIcon]$Icon
    if ($null -eq $Owner) {
        [void][System.Windows.Forms.MessageBox]::Show($Text, $Title, $buttons, $kind)
        return
    }
    [void][System.Windows.Forms.MessageBox]::Show($Owner, $Text, $Title, $buttons, $kind)
}

function Confirm-Choice($Owner, [string]$Text, [string]$Title) {
    $answer = [System.Windows.Forms.MessageBox]::Show($Owner, $Text, $Title,
        [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    return ($answer -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Invoke-Save($Form, [string]$Ssid, [string]$Password) {
    $problem = Test-WifiInput $Ssid $Password
    if ($problem) { Show-Message $Form $problem 'Check the Wi-Fi details' 'Warning'; return }
    if ($Password.Length -eq 0 -and -not (Confirm-Choice $Form "Save '$Ssid' as a network with NO password?" 'No password')) { return }
    try {
        Save-WifiToStick -Ssid $Ssid -Password $Password
    } catch {
        Show-Message $Form ('Not saved. ' + $_.Exception.Message) 'SET-WIFI' 'Error'
        return
    }
    $nl = [Environment]::NewLine
    Show-Message $Form ("Saved on the USB stick: $Ssid" + $nl + $nl + 'Close this window and go back to the guide.') 'Saved' 'Information'
    $Form.Close()
}

function Invoke-Remove($Form) {
    if (-not (Confirm-Choice $Form 'Remove every saved Wi-Fi network from this USB stick?' 'Remove Wi-Fi')) { return }
    try {
        Save-WifiToStick -Remove
    } catch {
        Show-Message $Form ('Nothing removed. ' + $_.Exception.Message) 'SET-WIFI' 'Error'
        return
    }
    Show-Message $Form 'Removed. No Wi-Fi is saved on this stick now.' 'Removed' 'Information'
    $Form.Close()
}

function New-Label([string]$Text, [switch]$Bold, [switch]$Gray) {
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.AutoSize = $true
    $label.MaximumSize = New-Object System.Drawing.Size($FormWidth, 0)
    $label.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 2)
    if ($Bold) { $label.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold) }
    if ($Gray) { $label.ForeColor = [System.Drawing.Color]::DimGray }
    return $label
}

function New-Button([string]$Text) {
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.AutoSize = $true
    $button.Padding = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
    return $button
}

function New-TextBox([string]$Text, [switch]$Secret) {
    $box = New-Object System.Windows.Forms.TextBox
    $box.Width = $FormWidth
    $box.Text = $Text
    $box.UseSystemPasswordChar = [bool]$Secret
    return $box
}

function Show-WifiWindow {
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'SET-WIFI - Wi-Fi for the macOS installer'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.AutoSize = $true
    $form.AutoSizeMode = 'GrowAndShrink'
    $form.Padding = New-Object System.Windows.Forms.Padding(16)

    $panel = New-Object System.Windows.Forms.FlowLayoutPanel
    $panel.FlowDirection = 'TopDown'
    $panel.WrapContents = $false
    $panel.AutoSize = $true
    $panel.AutoSizeMode = 'GrowAndShrink'
    $form.Controls.Add($panel)

    $ssidBox = New-TextBox (Get-CurrentWifiName)
    $passBox = New-TextBox '' -Secret
    $showBox = New-Object System.Windows.Forms.CheckBox
    $showBox.Text = 'Show password'
    $showBox.AutoSize = $true

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.Margin = New-Object System.Windows.Forms.Padding(0, 14, 0, 0)
    $saveButton = New-Button 'Save to USB stick'
    $removeButton = New-Button 'Remove saved Wi-Fi'
    $cancelButton = New-Button 'Cancel'
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $buttons.Controls.AddRange(@($saveButton, $removeButton, $cancelButton))

    $panel.Controls.Add((New-Label 'macOS downloads itself from Apple while it installs, so it needs the internet. Type the Wi-Fi this laptop should use. It is saved only on this USB stick.'))
    $panel.Controls.Add((New-Label (Get-SavedWifiSummary) -Gray))
    $panel.Controls.Add((New-Label 'Wi-Fi name' -Bold))
    $panel.Controls.Add($ssidBox)
    $panel.Controls.Add((New-Label 'Wi-Fi password' -Bold))
    $panel.Controls.Add($passBox)
    $panel.Controls.Add($showBox)
    $panel.Controls.Add((New-Label 'Tip: a phone hotspot works too. A router set to "WPA3 only" will not work here; use WPA2 or a hotspot.' -Gray))
    $panel.Controls.Add($buttons)
    $form.AcceptButton = $saveButton
    $form.CancelButton = $cancelButton

    $showBox.Add_CheckedChanged({ $passBox.UseSystemPasswordChar = -not $showBox.Checked })
    $saveButton.Add_Click({ Invoke-Save $form $ssidBox.Text $passBox.Text })
    $removeButton.Add_Click({ Invoke-Remove $form })
    $form.Add_Shown({ if ($ssidBox.Text) { [void]$passBox.Focus() } else { [void]$ssidBox.Focus() } })

    [void]$form.ShowDialog()
    $form.Dispose()
}

# ---------------------------------------------------------------- self-test

function Assert-OutsideUnchanged([string]$Before, [string]$After) {
    $a = $WifiSection.Match($Before)
    $b = $WifiSection.Match($After)
    $sameStart = $Before.Substring(0, $a.Index) -ceq $After.Substring(0, $b.Index)
    $sameEnd = $Before.Substring($a.Index + $a.Length) -ceq $After.Substring($b.Index + $b.Length)
    if (-not ($sameStart -and $sameEnd)) { throw 'text outside the WiFiConfig section changed' }
}

function Invoke-SelfTest {
    $original = [IO.File]::ReadAllText($PlistPath, $Utf8NoBom)
    $good = @(
        @('Home WiFi', 'correct horse 42'),
        @('Cafe & "Bar" <5G>', "p&ss<w>rd'42"),
        @('Open network', ''),
        @('Spaces ', '        ')
    )
    $bad = @(@('', 'abcdefgh'), @('x', 'short'), @(('y' * 33), 'abcdefgh'), @('z', ('p' * 64)), @('z', "tab`there1"))
    try {
        Write-Output ('INFO networks in the file now: ' + @(Get-WifiEntries $original).Count)
        $text = $original
        foreach ($case in $good) {
            $text = Set-WifiSection -Text $text -Ssid $case[0] -Password $case[1]
            Assert-WifiSection -Text $text -Ssid $case[0] -Password $case[1]
            Assert-OutsideUnchanged $original $text
            Write-Output "PASS save '$($case[0])'"
        }
        $text = Set-WifiSection -Text $text -Remove
        Assert-WifiSection -Text $text -Remove
        Assert-OutsideUnchanged $original $text
        Write-Output 'PASS remove'
        foreach ($case in $bad) {
            if ((Test-WifiInput $case[0] $case[1]) -eq '') { throw "input check accepted a bad entry: '$($case[0])'" }
        }
        foreach ($case in $good) {
            if ((Test-WifiInput $case[0] $case[1]) -ne '') { throw "input check refused a good entry: '$($case[0])'" }
        }
        Write-Output 'PASS input checks'
    } catch {
        Write-Output "FAIL $($_.Exception.Message)"
        Write-Output 'SELFTEST FAIL'
        exit 1
    }
    Write-Output 'SELFTEST PASS'
    exit 0
}

# ---------------------------------------------------------------- start

if ($SelfTest) { Invoke-SelfTest }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not (Test-Path -LiteralPath $PlistPath)) {
    Show-Message $null ("The Wi-Fi driver file was not found:`n$PlistPath`n`nStart SET-WIFI from the USB stick itself.") 'SET-WIFI' 'Error'
    exit 1
}
Show-WifiWindow
