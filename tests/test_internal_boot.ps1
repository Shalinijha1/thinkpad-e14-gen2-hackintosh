# End-to-end test of stick-src\tools\internal-boot.ps1 on scratch folders: a made-up stick, a
# made-up EFI partition and a made-up bcdedit. It never touches the laptop's EFI partition, its
# F12 start menu or the real stick. The last part runs the tool's real helpers that need no
# administrator rights; where a helper would change something (mountvol), a made-up one stands in.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File test_internal_boot.ps1 <internal-boot.ps1> <scratch-dir>
# One PASS or FAIL line per check; the last line sums up, and the exit code is 1 when a check failed.
param([Parameter(Mandatory = $true)][string]$Tool, [Parameter(Mandatory = $true)][string]$OutDir)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$work = Join-Path $OutDir 'internal-boot-e2e'
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Path $work -Force | Out-Null

# The tool's functions only: everything before its start section.
$toolText = [IO.File]::ReadAllText($Tool)
$cut = $toolText.IndexOf('# ---------------------------------------------------------------- start')
if ($cut -lt 0) { throw 'FAIL: internal-boot.ps1 has no start section' }
$libPath = Join-Path $work 'internal-boot-lib.ps1'
[IO.File]::WriteAllText($libPath, $toolText.Substring(0, $cut))
. $libPath
$RealMountEsp = ${function:Mount-Esp}         # the real helpers, kept for the last part
$RealDismountEsp = ${function:Dismount-Esp}   # before the made-up machine replaces them
$RealBitLocker = ${function:Test-BitLockerOn}
$RealFreeBytes = ${function:Get-FreeBytes}

$script:Failures = 0
function Assert-True([bool]$Condition, [string]$What) {  # one line per check; a failed check does not stop the others
    if ($Condition) { Write-Host "PASS $What"; return }
    $script:Failures++
    Write-Host "FAIL $What"
}

function New-File([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text)
}

function Get-TreeHashes([string]$Root) {  # relative path -> SHA-256 of every file under Root
    $map = @{}
    if (-not (Test-Path -LiteralPath $Root)) { return $map }
    $base = (Get-Item -LiteralPath $Root).FullName.TrimEnd('\') + '\'
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force)) {
        $map[$file.FullName.Substring($base.Length)] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    return $map
}

function Test-SameTree($A, $B) {
    if ($A.Count -ne $B.Count) { return $false }
    foreach ($key in @($A.Keys)) { if (-not $B.ContainsKey($key) -or $B[$key] -ne $A[$key]) { return $false } }
    return $true
}

$stick = Join-Path $work 'stick'
$esp = Join-Path $work 'esp'
$stickOc = Join-Path $stick 'EFI\OC'
$espOc = Join-Path $esp 'EFI\OC'
$liveConfig = Join-Path $stickOc 'config.plist'
$IdRegex = '\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}'
$WinMgr = '{9dea862c-5cdd-4e70-acc1-f32b344d4795}'    # {bootmgr} as "bcdedit /v" shows it
$FwMgr = '{a5a30fa2-3d06-4e9f-b5f4-a01df9d1fcba}'     # {fwbootmgr}
$UsbEntry = '{22222222-2222-4222-8222-222222222222}'
$Loader = '{44444444-4444-4444-8444-444444444444}'    # the Windows loader ({current}) the store also holds

# ---- the made-up machine: start menu in memory, EFI partition in a folder
$script:Admin = $true
$script:BitLocker = $false
$script:BitLockerThrows = $false
$script:Free = 60MB
$script:FailOn = @()            # bcdedit calls, as text with wildcards, that fail
$script:BreakLogOnFail = $false # a failing call also makes the log read-only, like a stick pulled out
$script:IgnoreOrder = $false    # "bcdedit /set {fwbootmgr} displayorder" says yes but changes nothing
$script:BootSequence = ''       # an id the start menu names as its next one-time start (bootsequence)
$script:CopyGivesId = ''        # an id the made-up "bcdedit /copy" reports instead of a new one
$script:LockOnFail = $false     # a failing call also keeps a file of the new copy open (in use)
$script:Lock = $null
$script:Syncs = 0               # times the tool had Windows write the stick's cache out
$script:SyncFails = $false      # Windows cannot do that
$script:Serial = 0
$script:Calls = New-Object System.Collections.Generic.List[string]
$script:Entries = [ordered]@{}
$script:Order = New-Object System.Collections.Generic.List[string]

function Reset-Machine {  # a fresh EFI partition and start menu: Windows Boot Manager first, then a USB entry
    if ($script:Lock) { $script:Lock.Dispose(); $script:Lock = $null }
    if (Test-Path -LiteralPath $esp) { Remove-Item -LiteralPath $esp -Recurse -Force }
    New-File (Join-Path $esp 'EFI\Microsoft\Boot\bootmgfw.efi') 'made-up Windows Boot Manager'
    New-File (Join-Path $esp 'EFI\Microsoft\Boot\BCD') 'made-up BCD store'
    New-File (Join-Path $esp 'EFI\Boot\bootx64.efi') 'made-up fallback loader'
    $script:Calls.Clear()
    $script:Entries.Clear()
    $script:Order.Clear()
    $script:Entries[$WinMgr] = @{ Kind = 'Windows Boot Manager'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; Description = 'Windows Boot Manager' }
    $script:Entries[$UsbEntry] = @{ Kind = 'Firmware Application (101fffff)'; Path = ''; Description = 'USB HDD: made-up stick' }
    $script:Order.Add($WinMgr)
    $script:Order.Add($UsbEntry)
    $script:Admin = $true
    $script:BitLocker = $false
    $script:BitLockerThrows = $false
    $script:Free = 60MB
    $script:FailOn = @()
    $script:BreakLogOnFail = $false
    $script:IgnoreOrder = $false
    $script:BootSequence = ''
    $script:CopyGivesId = ''
    $script:LockOnFail = $false
    $script:Syncs = 0
    $script:SyncFails = $false
}

function Add-EntryLines($Lines, [string]$Id, $Entry) {  # one entry as "bcdedit /enum /v" shows it
    $Lines.Add('')
    $Lines.Add($Entry.Kind)
    $Lines.Add('-' * $Entry.Kind.Length)
    $Lines.Add("identifier              $Id")
    if ($Entry.Path) {
        $Lines.Add('device                  partition=\Device\HarddiskVolume1')
        $Lines.Add("path                    $($Entry.Path)")
    }
    $Lines.Add("description             $($Entry.Description)")
    if ($Entry.Kind -eq 'Windows Boot Manager') {  # a copy of {bootmgr} keeps these too, as in real output
        $Lines.Add("default                 $script:Loader")
        $Lines.Add('resumeobject            {33333333-3333-4333-8333-333333333333}')
        $Lines.Add("displayorder            $script:Loader")
        $Lines.Add('toolsdisplayorder       {b2721d73-1db4-4c62-bf78-c548a880142d}')
        $Lines.Add('timeout                 30')
    }
}

function Get-BcdText([bool]$All) {  # "bcdedit /enum all /v"; "/enum firmware" is taken to list only the start order
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($row in 'Firmware Boot Manager', '---------------------', "identifier              $script:FwMgr") { $lines.Add($row) }
    for ($i = 0; $i -lt $script:Order.Count; $i++) {
        $label = if ($i -eq 0) { 'displayorder            ' } else { '                        ' }
        $lines.Add($label + $script:Order[$i])
    }
    if ($script:BootSequence) { $lines.Add("bootsequence            $script:BootSequence") }
    $lines.Add('timeout                 0')
    foreach ($id in @($script:Entries.Keys)) {
        if ($All -or $script:Order.Contains($id)) { Add-EntryLines $lines $id $script:Entries[$id] }
    }
    if ($All) {
        Add-EntryLines $lines $script:Loader @{ Kind = 'Windows Boot Loader'; Path = '\WINDOWS\system32\winload.efi'; Description = 'Windows 11' }
    }
    return $lines.ToArray()
}

function Test-Failing([string]$Call) { return (@($script:FailOn | Where-Object { $_ -and $Call -like $_ }).Count -gt 0) }

function Invoke-Bcdedit([string[]]$Arguments) {  # the made-up bcdedit: records each call
    $call = $Arguments -join ' '
    $script:Calls.Add($call)
    if (Test-Failing $call) {
        if ($script:BreakLogOnFail -and $script:LogFile -and (Test-Path -LiteralPath $script:LogFile)) {
            Set-ItemProperty -LiteralPath $script:LogFile -Name IsReadOnly -Value $true
        }
        $inUse = Join-Path $script:espOc 'OpenCore.efi'
        if ($script:LockOnFail -and (Test-Path -LiteralPath $inUse)) { $script:Lock = [IO.File]::Open($inUse, 'Open', 'Read', 'None') }
        throw "bcdedit $call failed: made-up failure"  # with the ids in it, as a real message can have them
    }
    switch ($Arguments[0]) {
        '/enum' { return Get-BcdText ($Arguments[1] -eq 'all') }
        '/export' {
            [IO.File]::WriteAllText($Arguments[1], 'made-up BCD export')
            return 'The operation completed successfully.'
        }
        '/copy' {
            if ($script:CopyGivesId) { $id = $script:CopyGivesId }
            else { $script:Serial++; $id = '{00000000-0000-4000-8000-' + $script:Serial.ToString('d12') + '}' }
            $script:Entries[$id] = @{ Kind = 'Windows Boot Manager'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; Description = $Arguments[3] }
            return "The entry was successfully copied to $id."
        }
        '/set' {
            if ($Arguments[1] -ne '{fwbootmgr}') { $script:Entries[$Arguments[1]].Path = $Arguments[3] }
            elseif (-not $script:IgnoreOrder) { $script:Order.Add($Arguments[3]) }
            return 'The operation completed successfully.'
        }
        '/delete' {
            $script:Entries.Remove($Arguments[1])
            [void]$script:Order.Remove($Arguments[1])
            return 'The operation completed successfully.'
        }
    }
    throw "the made-up bcdedit does not know: $call"
}

# The tool calls these, so they name this script's variables with script: (PowerShell looks a
# bare name up through the callers first, and the tool's own $esp would hide this one).
function Test-Admin { return $script:Admin }
function Test-BitLockerOn {
    if ($script:BitLockerThrows) { throw 'made-up: Windows could not be asked about BitLocker' }
    return $script:BitLocker
}
function Mount-Esp { return $script:esp }
function Dismount-Esp([string]$Root) { }
function Get-FreeBytes([string]$Root) { return [long]$script:Free }
function Sync-Stick([string]$Stick) {
    if ($script:SyncFails) { throw 'made-up: Windows could not write the stick''s cache out' }
    $script:Syncs++
}

# ---- helpers
$script:Run = 0
$script:Screens = New-Object System.Collections.Generic.List[string]
function Invoke-Tool([string]$Do) {  # runs the tool's main function; returns its exit code, the lines it showed and its log
    $script:Run++
    $log = Join-Path $work ('run{0:d2}-{1}.txt' -f $script:Run, $Do)
    $script:LogFile = $log
    $err = ''
    try { $out = @(Invoke-Main -Action $Do -StickRoot $stick 6>&1) }
    catch { $out = @(); $err = ", but it stopped with an error: $($_.Exception.Message)" }
    $shown = @($out | Where-Object { $_ -is [Management.Automation.InformationRecord] } | ForEach-Object { "$($_.MessageData)" })
    $codes = @($out | Where-Object { $_ -isnot [Management.Automation.InformationRecord] })
    $code = -1
    if ($codes.Count -eq 1 -and $codes[0] -is [int]) { $code = $codes[0] }
    else { Assert-True $false "run $($script:Run) ($Do): the main function returns only its exit code$err" }
    $text = $shown -join "`r`n"
    $script:Screens.Add($text)
    $logText = if (Test-Path -LiteralPath $log -PathType Leaf) { [IO.File]::ReadAllText($log) } else { '' }
    return [pscustomobject]@{ Code = $code; Text = $text; Log = $logText }
}

function Get-WindowsSide {  # every file of the made-up EFI partition outside EFI\OC
    $all = Get-TreeHashes $esp
    $side = @{}
    foreach ($key in @($all.Keys)) {
        if (-not $key.StartsWith('EFI\OC\', [StringComparison]::OrdinalIgnoreCase)) { $side[$key] = $all[$key] }
    }
    return $side
}

function Get-StickCopy {  # the stick's EFI\OC as the laptop should get it: without macOS's ._ and .DS_Store files
    $all = Get-TreeHashes $stickOc
    $want = @{}
    foreach ($key in @($all.Keys)) {
        $leaf = Split-Path -Leaf $key
        if ($leaf -ne '.DS_Store' -and -not $leaf.StartsWith('._')) { $want[$key] = $all[$key] }
    }
    return $want
}

function Get-LaptopCopy {  # EFI\OC on the made-up EFI partition, without the tool's marker file
    $all = Get-TreeHashes $espOc
    $all.Remove('INTERNAL-BOOT.txt')
    return $all
}

function Get-Changes { return @($script:Calls | Where-Object { $_ -notlike '/enum*' }) }
function Get-OurIds { return @(@($script:Entries.Keys) | Where-Object { $script:Entries[$_].Path -eq '\EFI\OC\OpenCore.efi' }) }
function Get-CallIndex([string]$Pattern) {
    for ($i = 0; $i -lt $script:Calls.Count; $i++) { if ($script:Calls[$i] -like $Pattern) { return $i } }
    return -1
}

# ---- the made-up stick, laid out like the real one
New-File (Join-Path $stickOc 'OpenCore.efi') 'made-up OpenCore'
New-File $liveConfig 'made-up config 1-fast'
New-File (Join-Path $stickOc 'Drivers\OpenRuntime.efi') 'made-up OpenRuntime'
New-File (Join-Path $stickOc 'ACPI\SSDT-PLUG.aml') 'made-up SSDT'
New-File (Join-Path $stickOc 'Kexts\Lilu.kext\Contents\Info.plist') 'made-up Lilu'
New-File (Join-Path $stickOc 'Kexts\Old.kext\Contents\Info.plist') 'made-up kext that a later stick drops'
New-File (Join-Path $stickOc 'Kexts\itlwm.kext\Contents\Info.plist') 'made-up Wi-Fi settings'
New-Item -ItemType Directory -Path (Join-Path $stickOc 'Resources\Font') -Force | Out-Null
New-File (Join-Path $stickOc '._config.plist') 'made-up macOS AppleDouble file'
New-File (Join-Path $stickOc 'Kexts\.DS_Store') 'made-up macOS Finder file'
New-File (Join-Path $stick 'Boot-setups\1-fast\config.plist') 'made-up config 1-fast'
New-File (Join-Path $stick 'Boot-setups\2-graphics\config.plist') 'made-up config 2-graphics'
New-File (Join-Path $stick 'Boot-setups\3-old\config.plist') "made-up config 3-old`n<key>Target</key>`n`t<integer>67</integer>"

# ---- Status before anything
Reset-Machine
$windows = Get-WindowsSide
$r = Invoke-Tool 'Status'
Assert-True ($r.Code -eq 0) 'Status: exit code 0'
Assert-True ($r.Text -match 'boot setup 1-fast') 'Status: names the boot setup that is live on the stick'
Assert-True ($r.Text -match 'not on the laptop yet') 'Status: says OpenCore is not on the laptop yet'
Assert-True ($r.Text -match 'no "macOS \(OpenCore\)" entry') 'Status: says the F12 menu has no entry yet'
Assert-True (@(Get-Changes).Count -eq 0 -and -not (Test-Path -LiteralPath $espOc)) 'Status: changes nothing'

# ---- refusals before any change
$script:Admin = $false
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'administrator') 'Without administrator rights: refuses and says so'
Assert-True (@(Get-Changes).Count -eq 0 -and -not (Test-Path -LiteralPath $espOc)) 'Without administrator rights: changes nothing'
$script:Admin = $true

$script:BitLocker = $true
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'BitLocker') 'Install: refuses while BitLocker protects C:'
Assert-True (@(Get-Changes).Count -eq 0 -and -not (Test-Path -LiteralPath $espOc)) 'Install with BitLocker on: changes nothing'
$script:BitLocker = $false

# ---- Install
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0) 'Install: exit code 0'
Assert-True (Test-SameTree (Get-StickCopy) (Get-LaptopCopy)) 'Install: EFI\OC on the laptop equals the stick, byte for byte'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $espOc '._config.plist')) -and -not (Test-Path -LiteralPath (Join-Path $espOc 'Kexts\.DS_Store'))) "Install: macOS's ._ and .DS_Store files stay on the stick"
Assert-True (Test-Path -LiteralPath (Join-Path $espOc 'Resources\Font')) 'Install: empty folders come along too'
$marker = Join-Path $espOc 'INTERNAL-BOOT.txt'
Assert-True ((Test-Path -LiteralPath $marker) -and [IO.File]::ReadAllText($marker) -notmatch $IdRegex) 'Install: leaves its marker file in EFI\OC, without any entry id'
Assert-True (Test-SameTree $windows (Get-WindowsSide)) "Install: Windows' own files on the EFI partition are unchanged"
$ours = @(Get-OurIds)
Assert-True ($ours.Count -eq 1) 'Install: adds exactly one start-menu entry for \EFI\OC\OpenCore.efi'
Assert-True ($ours.Count -eq 1 -and $script:Entries[$ours[0]].Description -eq 'macOS (OpenCore)') 'Install: the entry is called "macOS (OpenCore)"'
Assert-True ($ours.Count -eq 1 -and $script:Order[0] -eq $WinMgr -and $script:Order[$script:Order.Count - 1] -eq $ours[0]) 'Install: Windows Boot Manager stays first; the new entry comes last'
$backups = @(Get-ChildItem -LiteralPath (Join-Path $stick 'Windows-EFI-backup') -Filter 'BCD-*')
Assert-True ($backups.Count -eq 1) "Install: saves Windows' start settings (BCD) on the stick"
Assert-True ((Get-CallIndex '/export*') -ge 0 -and (Get-CallIndex '/export*') -lt (Get-CallIndex '/copy*')) 'Install: the BCD backup comes before the first start-menu change'
Assert-True ($r.Text -match 'F12') 'Install: tells how to start macOS (F12)'
Assert-True ($r.Log -eq ($r.Text + "`r`n")) 'Install: the log on the stick holds exactly the lines shown'

$r = Invoke-Tool 'Status'
Assert-True ($r.Text -match 'same as the stick \(setup 1-fast\)') 'Status after Install: the laptop copy is the same as the stick'
Assert-True ($r.Text -match 'after Windows Boot Manager') 'Status after Install: the entry comes after Windows Boot Manager'

# ---- Install again, nothing changed
$script:Calls.Clear()
$sentinel = [datetime]'2001-01-01'
(Get-Item -LiteralPath (Join-Path $espOc 'OpenCore.efi')).LastWriteTimeUtc = $sentinel
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0 -and $r.Text -match 'already up to date') 'Install again: says it is already up to date'
Assert-True (@(Get-Changes).Count -eq 0) 'Install again: no second entry, no start-menu change'
Assert-True ((Get-Item -LiteralPath (Join-Path $espOc 'OpenCore.efi')).LastWriteTimeUtc -eq $sentinel) 'Install again: rewrites no file'

# ---- the stick changes (as after BOOT-SETUP or a new kext), then Install brings the laptop up to date
New-File $liveConfig 'made-up config 2-graphics'
Remove-Item -LiteralPath (Join-Path $stickOc 'Kexts\Old.kext') -Recurse -Force
New-File (Join-Path $stickOc 'Drivers\HfsPlus.efi') 'made-up HfsPlus'
$r = Invoke-Tool 'Status'
Assert-True ($r.Text -match 'differs from the stick in 3 files') 'Status: counts the 3 files the stick changed'
$script:Calls.Clear()
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0) 'Update: exit code 0'
Assert-True (Test-SameTree (Get-StickCopy) (Get-LaptopCopy)) 'Update: the laptop copy equals the stick again'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $espOc 'Kexts\Old.kext'))) 'Update: a kext the stick dropped is gone from the laptop, folder and all'
Assert-True ((Get-CallIndex '/copy*') -lt 0 -and @(Get-OurIds).Count -eq 1) 'Update: keeps the one start-menu entry'
Assert-True ($r.Text -match 'setup 2-graphics') 'Update: names the setup it copied'
Assert-True (Test-SameTree $windows (Get-WindowsSide)) "Update: Windows' own files are unchanged"

# ---- Remove
$r = Invoke-Tool 'Remove'
Assert-True ($r.Code -eq 0) 'Remove: exit code 0'
Assert-True (-not (Test-Path -LiteralPath $espOc)) 'Remove: EFI\OC is gone from the laptop'
Assert-True (@(Get-OurIds).Count -eq 0 -and $script:Entries.Count -eq 2 -and $script:Order[0] -eq $WinMgr) 'Remove: the entry is gone; Windows Boot Manager stays, first'
Assert-True (Test-SameTree $windows (Get-WindowsSide)) "Remove: Windows' own files are unchanged"
$script:Calls.Clear()
$r = Invoke-Tool 'Remove'
Assert-True ($r.Code -eq 0 -and $r.Text -match 'nothing to remove' -and @(Get-Changes).Count -eq 0) 'Remove again: nothing to remove, nothing changed'

# ---- the F12 entry fell out of the start order, then a second copy of it turned up
Reset-Machine
$r = Invoke-Tool 'Install'
$first = @(Get-OurIds)[0]
[void]$script:Order.Remove($first)
$script:Calls.Clear()
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0 -and @(Get-OurIds).Count -eq 1 -and $script:Order[$script:Order.Count - 1] -eq $first) 'Install: puts its entry back at the end of the start order'
Assert-True ((Get-CallIndex '/copy*') -lt 0 -and (Get-CallIndex '/export*') -ge 0 -and (Get-CallIndex '/export*') -lt (Get-CallIndex '/set*')) 'Install: repairs the old entry, after a BCD backup, instead of making a new one'
$script:Entries['{00000000-0000-4000-8000-999999999999}'] = @{ Kind = 'Firmware Application (101fffff)'; Path = '\EFI\OC\OpenCore.efi'; Description = 'macOS (OpenCore)' }
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0 -and @(Get-OurIds).Count -eq 1 -and @(Get-OurIds)[0] -eq $first) 'Install: keeps the entry that is in the start order and takes a second copy away'

# ---- an entry that is only the next one-time start (bootsequence) is not in the start order
Reset-Machine
$r = Invoke-Tool 'Install'
$first = @(Get-OurIds)[0]
[void]$script:Order.Remove($first)
$script:BootSequence = $first
$r = Invoke-Tool 'Status'
Assert-True ($r.Text -match 'not in the start order') 'Status: an entry named only as the next one-time start (bootsequence) is not in the start order'
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 0 -and @(Get-OurIds).Count -eq 1 -and $script:Order[$script:Order.Count - 1] -eq $first) 'Install: puts that entry back in the start order'

# ---- Status says Windows starts by itself only when Windows Boot Manager is first in the start order
Reset-Machine
$r = Invoke-Tool 'Install'
[void]$script:Order.Remove($UsbEntry)
$script:Order.Insert(0, $UsbEntry)
$r = Invoke-Tool 'Status'
Assert-True ($r.Text -match 'another entry comes first' -and $r.Text -notmatch 'Windows starts by itself') 'Status: when another entry comes before Windows Boot Manager, it does not say that Windows starts by itself'
[void]$script:Order.Remove($WinMgr)
$r = Invoke-Tool 'Status'
Assert-True ($r.Text -match 'Windows Boot Manager is not in the start order' -and $r.Text -notmatch 'after Windows Boot Manager') 'Status: when Windows Boot Manager is not in the start order, it says so instead of "after Windows Boot Manager"'

# ---- a boot setup that writes a log file at every start would fill the small EFI partition
Reset-Machine
Copy-Item -LiteralPath (Join-Path $stick 'Boot-setups\3-old\config.plist') -Destination $liveConfig -Force
$r = Invoke-Tool 'Install'
Copy-Item -LiteralPath (Join-Path $stick 'Boot-setups\2-graphics\config.plist') -Destination $liveConfig -Force
Assert-True ($r.Code -eq 1 -and $r.Text -match 'log file') 'Install: refuses a boot setup that writes a log file at every start (3-old)'
Assert-True (-not (Test-Path -LiteralPath $espOc) -and @(Get-Changes).Count -eq 0) 'Install of a logging setup: changes nothing'

# ---- a boot setup that lets OpenCore put itself first in the start order
Reset-Machine
New-File $liveConfig "made-up config of your own`n<key>LauncherOption</key>`n`t<string>Full</string>"
$r = Invoke-Tool 'Install'
New-File $liveConfig 'made-up config 2-graphics'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'LauncherOption') 'Install: refuses a boot setup whose LauncherOption lets OpenCore put itself first'
Assert-True (-not (Test-Path -LiteralPath $espOc) -and @(Get-Changes).Count -eq 0) 'Install of such a setup: changes nothing'

# ---- not enough room for Windows' updates
Reset-Machine
$script:Free = 20MB + 4KB
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not enough room') 'Install: refuses when less than 20 MB would stay free for Windows'
Assert-True (-not (Test-Path -LiteralPath $espOc) -and @(Get-Changes).Count -eq 0) 'Install without room: nothing written, start menu unchanged'

# ---- an EFI\OC that somebody else made
Reset-Machine
New-File (Join-Path $espOc 'OpenCore.efi') 'somebody else''s OpenCore'
$before = Get-TreeHashes $esp
$r = Invoke-Tool 'Status'
Assert-True ($r.Code -eq 0 -and $r.Text -match 'not made by INTERNAL-BOOT' -and $r.Text -match '3 saves it on the stick') 'Status: names an EFI\OC it did not make, and the choice (3) that replaces it'
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not made by INTERNAL-BOOT') 'Install: refuses to touch an EFI\OC it did not make'
$r = Invoke-Tool 'Remove'
Assert-True ($r.Code -eq 1 -and (Test-SameTree $before (Get-TreeHashes $esp)) -and @(Get-Changes).Count -eq 0) 'Remove: leaves an EFI\OC it did not make as it is'

# ---- Replace: an EFI\OC that somebody else made is saved on the stick first, then replaced
$script:backupDir = Join-Path $stick 'Windows-EFI-backup'
function Get-SavedCopies { return @(Get-ChildItem -LiteralPath $script:backupDir -Directory -Filter 'OpenCore-found-on-laptop-*' -ErrorAction SilentlyContinue | Sort-Object Name) }
function New-FoundCopy {  # an EFI\OC that somebody else put on the made-up EFI partition; returns its files' hashes
    New-File (Join-Path $script:espOc 'OpenCore.efi') 'somebody else''s OpenCore'
    New-File (Join-Path $script:espOc 'config.plist') 'somebody else''s config'
    New-File (Join-Path $script:espOc 'Kexts\Theirs.kext\Contents\Info.plist') 'a kext only that copy has'
    New-File (Join-Path $script:espOc '._config.plist') 'a macOS AppleDouble file in that copy'
    return (Get-TreeHashes $script:espOc)
}

Reset-Machine
$theirs = New-FoundCopy
$savedBefore = @(Get-SavedCopies).Count
$r = Invoke-Tool 'Replace'
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 0) 'Replace: exit code 0'
Assert-True ($saved.Count -eq $savedBefore + 1) 'Replace: saves the EFI\OC it found in a new folder on the stick'
Assert-True ($saved.Count -gt 0 -and (Test-SameTree $theirs (Get-TreeHashes $saved[-1].FullName))) 'Replace: the saved copy equals what was on the laptop, hidden files too, byte for byte'
Assert-True (Test-SameTree (Get-StickCopy) (Get-LaptopCopy)) 'Replace: EFI\OC on the laptop then equals the stick, with nothing of the old copy left'
Assert-True (Test-Path -LiteralPath (Join-Path $espOc 'INTERNAL-BOOT.txt')) 'Replace: the new copy carries the marker, so 1 and 2 know it as their own'
Assert-True (Test-SameTree $windows (Get-WindowsSide)) "Replace: Windows' own files are unchanged"
$ours = @(Get-OurIds)
Assert-True ($ours.Count -eq 1 -and $script:Order[0] -eq $WinMgr -and $script:Order[$script:Order.Count - 1] -eq $ours[0]) 'Replace: adds "macOS (OpenCore)" last; Windows Boot Manager stays first'
Assert-True ($saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: names the folder on the stick that holds the old copy'
Assert-True ((Get-CallIndex '/export*') -ge 0 -and (Get-CallIndex '/export*') -lt (Get-CallIndex '/copy*')) 'Replace: the BCD backup comes before the first start-menu change'
Assert-True ($script:Syncs -eq 1) 'Replace: has Windows write the saved copy out onto the stick'

$script:Calls.Clear()
$r = Invoke-Tool 'Replace'
Assert-True ($r.Code -eq 0 -and $r.Text -match 'already up to date' -and @(Get-SavedCopies).Count -eq $saved.Count -and @(Get-Changes).Count -eq 0) 'Replace on its own copy: works like 1, saves nothing and changes nothing'

Reset-Machine
$savedBefore = @(Get-SavedCopies).Count
$r = Invoke-Tool 'Replace'
Assert-True ($r.Code -eq 0 -and (Test-SameTree (Get-StickCopy) (Get-LaptopCopy)) -and @(Get-OurIds).Count -eq 1 -and @(Get-SavedCopies).Count -eq $savedBefore) 'Replace with no EFI\OC on the laptop: installs like 1 and saves nothing'

# ---- Replace refuses before any change
Reset-Machine
$theirs = New-FoundCopy
$savedBefore = @(Get-SavedCopies).Count
$script:BitLocker = $true
$r = Invoke-Tool 'Replace'
$script:BitLocker = $false
Assert-True ($r.Code -eq 1 -and $r.Text -match 'BitLocker') 'Replace: refuses while BitLocker protects C:'
Assert-True ((Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-SavedCopies).Count -eq $savedBefore -and @(Get-Changes).Count -eq 0) 'Replace with BitLocker on: the old copy stays, nothing saved, nothing changed'
$script:Free = 20MB + 4KB
$r = Invoke-Tool 'Replace'
$script:Free = 60MB
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not enough room') 'Replace: refuses when less than 20 MB would stay free once the old copy is gone'
Assert-True ((Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-SavedCopies).Count -eq $savedBefore -and @(Get-Changes).Count -eq 0) 'Replace without room: the old copy stays, nothing saved, nothing changed'

# ---- Replace: the old copy cannot be saved on the stick (a file of it is in use)
Reset-Machine
$theirs = New-FoundCopy
$savedBefore = @(Get-SavedCopies).Count
$held = [IO.File]::Open((Join-Path $espOc 'config.plist'), 'Open', 'Read', 'None')
try { $r = Invoke-Tool 'Replace' } finally { $held.Dispose() }
Assert-True ($r.Code -eq 1 -and $r.Text -match 'could not be saved on the stick' -and $r.Text -match 'Nothing on the laptop was changed') 'Replace: when the old copy cannot be saved on the stick, it stops and says so'
Assert-True ((Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-SavedCopies).Count -eq $savedBefore -and @(Get-Changes).Count -eq 0) 'Replace then: the old copy stays on the laptop, no half copy stays on the stick, the start menu is untouched'

# ---- Replace: the old copy is saved but cannot be deleted from the laptop
Reset-Machine
$theirs = New-FoundCopy
$RealRemoveFound = ${function:Remove-FoundCopy}
function Remove-FoundCopy([string]$Target) { throw 'made-up: a file of the old copy is in use' }
$r = Invoke-Tool 'Replace'
if ($RealRemoveFound) { Set-Item -Path function:Remove-FoundCopy -Value $RealRemoveFound } else { Remove-Item -Path function:Remove-FoundCopy }
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 1 -and $r.Text -match 'could not all be deleted' -and $r.Text -match 'press 3' -and $saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: when the old copy cannot be deleted, it says where it is saved and to press 3 again'
Assert-True ((Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-Changes).Count -eq 0) 'Replace then: no new copy and no start-menu change'
Assert-True ($script:Syncs -eq 1) 'Replace: the saved copy was written out onto the stick before the delete was tried'

# ---- Replace: the start menu cannot be changed after the old copy is gone
Reset-Machine
$theirs = New-FoundCopy
$script:FailOn = @('/set * path *')
$r = Invoke-Tool 'Replace'
$script:FailOn = @()
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 1 -and $r.Text -match 'taken away again' -and $saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: when the start menu cannot be changed, the new copy goes again and it says where the old copy is saved'
Assert-True ($saved.Count -gt 0 -and (Test-SameTree $theirs (Get-TreeHashes $saved[-1].FullName)) -and -not (Test-Path -LiteralPath $espOc) -and $script:Entries.Count -eq 2) 'Replace then: the old copy is safe on the stick; the laptop has no EFI\OC and the start menu is as before'

# ---- Replace: bcdedit does not answer, before anything is saved or deleted
Reset-Machine
$theirs = New-FoundCopy
$savedBefore = @(Get-SavedCopies).Count
$script:FailOn = @('/enum *')
$r = Invoke-Tool 'Replace'
$script:FailOn = @()
Assert-True ($r.Code -eq 1 -and (Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-SavedCopies).Count -eq $savedBefore) 'Replace: when bcdedit cannot read the start menu, it stops before saving or deleting anything'

# ---- Replace: Windows cannot write the saved copy out onto the stick
Reset-Machine
$theirs = New-FoundCopy
$script:SyncFails = $true
$r = Invoke-Tool 'Replace'
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 1 -and $r.Text -match 'stays on the laptop' -and $saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: when Windows cannot write the saved copy out onto the stick, it says so and where that copy is'
Assert-True ((Test-SameTree $theirs (Get-TreeHashes $espOc)) -and @(Get-Changes).Count -eq 0) 'Replace then: the old copy stays on the laptop and the start menu is untouched'

# ---- Replace: an error after the old copy is gone (bcdedit stops answering)
Reset-Machine
$theirs = New-FoundCopy
function Remove-FoundCopy([string]$Target) { Remove-Item -LiteralPath $Target -Recurse -Force; $script:FailOn = @('/enum *') }
$r = Invoke-Tool 'Replace'
if ($RealRemoveFound) { Set-Item -Path function:Remove-FoundCopy -Value $RealRemoveFound } else { Remove-Item -Path function:Remove-FoundCopy }
$script:FailOn = @()
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 1 -and $r.Text -match 'already deleted' -and $saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: an error after the old copy is gone still says where it is saved'
Assert-True ($saved.Count -gt 0 -and (Test-SameTree $theirs (Get-TreeHashes $saved[-1].FullName)) -and $script:Entries.Count -eq 2 -and $script:Order.Count -eq 2) 'Replace then: the old copy is safe on the stick and the start menu is as before'

# ---- Replace: less room than counted once the old copy is gone
Reset-Machine
$theirs = New-FoundCopy
function Remove-FoundCopy([string]$Target) { Remove-Item -LiteralPath $Target -Recurse -Force; $script:Free = 20MB + 4KB }
$r = Invoke-Tool 'Replace'
if ($RealRemoveFound) { Set-Item -Path function:Remove-FoundCopy -Value $RealRemoveFound } else { Remove-Item -Path function:Remove-FoundCopy }
$saved = @(Get-SavedCopies)
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not enough room' -and $r.Text -match 'already deleted' -and $saved.Count -gt 0 -and $r.Text.Contains($saved[-1].Name)) 'Replace: a refusal after the old copy is gone says that it was deleted, and where it is saved'

# ---- Replace: EFI\OC on the laptop is a file, not a folder
Reset-Machine
New-File $espOc 'a file where a folder belongs'
$before = Get-TreeHashes $esp
$savedBefore = @(Get-SavedCopies).Count
$r = Invoke-Tool 'Replace'
Assert-True ($r.Code -eq 1 -and (Test-SameTree $before (Get-TreeHashes $esp)) -and @(Get-SavedCopies).Count -eq $savedBefore -and @(Get-Changes).Count -eq 0) 'Replace: leaves an EFI\OC that is a file, not a folder, as it is'

# ---- a partition that is not the one Windows starts from
Reset-Machine
Remove-Item -LiteralPath (Join-Path $esp 'EFI\Microsoft') -Recurse -Force
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not the EFI partition Windows starts from') "Install: refuses a partition without Windows' boot manager"
Assert-True (-not (Test-Path -LiteralPath $espOc) -and @(Get-Changes).Count -eq 0) 'Install on a strange partition: changes nothing'

# ---- an incomplete stick
Reset-Machine
Move-Item -LiteralPath (Join-Path $stickOc 'OpenCore.efi') -Destination (Join-Path $work 'OpenCore.efi.away')
$r = Invoke-Tool 'Install'
Move-Item -LiteralPath (Join-Path $work 'OpenCore.efi.away') -Destination (Join-Path $stickOc 'OpenCore.efi')
Assert-True ($r.Code -eq 1 -and $r.Text -match 'OpenCore\.efi') 'Install: refuses a stick without EFI\OC\OpenCore.efi'
Assert-True (-not (Test-Path -LiteralPath $espOc) -and @(Get-Changes).Count -eq 0) 'Install from an incomplete stick: changes nothing'

# ---- an error in the checks before any change
Reset-Machine
$script:BitLockerThrows = $true
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'Stopped because of an error') 'Install: an error while checking BitLocker stops it with a message'
Assert-True (@(Get-Changes).Count -eq 0 -and -not (Test-Path -LiteralPath $espOc)) 'Install after a failed check: nothing changed'

# ---- bcdedit fails half way
Reset-Machine
$script:FailOn = @('/set * path *')
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'taken away again') 'Install: when bcdedit fails, the half-made entry is taken away again'
Assert-True ($script:Entries.Count -eq 2 -and $script:Order.Count -eq 2) 'Install after a bcdedit failure: the start menu is as before'
Assert-True (-not (Test-Path -LiteralPath $espOc)) 'Install after a bcdedit failure: a first copy leaves nothing behind'

Reset-Machine
$script:FailOn = @('/set {fwbootmgr} displayorder *')
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'taken away again') 'Install: when the start order cannot be changed, the half-made entry is taken away again'
Assert-True ($script:Entries.Count -eq 2 -and $script:Order.Count -eq 2 -and -not (Test-Path -LiteralPath $espOc)) 'Install after a start-order failure: the laptop is as before'

Reset-Machine
$script:IgnoreOrder = $true
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'not in the start menu after all') 'Install: checks afterwards that the entry really is in the start order'
Assert-True ($script:Entries.Count -eq 2 -and -not (Test-Path -LiteralPath $espOc)) 'Install when the start order ignores the change: the laptop is as before'

Reset-Machine
$script:FailOn = @('/set * path *', '/delete *')
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'Could not take the half-made entry away' -and $r.Text -match 'bcdedit /delete') 'Install: when even the clean-up fails, it says how to delete the entry by hand'
Assert-True ($script:Order.Count -eq 2 -and -not (Test-Path -LiteralPath $espOc)) 'Install after a failed clean-up: the start order is as before and no copy is left'

# ---- the BCD backup cannot be saved (the stick is full or read-only)
Reset-Machine
$script:FailOn = @('/export *')
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and -not (Test-Path -LiteralPath $espOc)) 'Install: when the BCD backup cannot be saved, the new copy is taken away again'
Assert-True ((Get-CallIndex '/copy*') -lt 0 -and $script:Entries.Count -eq 2 -and $script:Order.Count -eq 2) 'Install without a BCD backup: the start menu is not touched'
$script:FailOn = @()
$r = Invoke-Tool 'Install'
$script:FailOn = @('/export *')
$r = Invoke-Tool 'Remove'
Assert-True ($r.Code -eq 1 -and @(Get-OurIds).Count -eq 1 -and (Test-Path -LiteralPath $espOc)) 'Remove: when the BCD backup cannot be saved, it takes nothing away'

# ---- the log on the stick stops working during a failure (the stick pulled out or made read-only)
Reset-Machine
$script:FailOn = @('/set * path *')
$script:BreakLogOnFail = $true
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1 -and $r.Text -match 'taken away again' -and $r.Text -match 'log on the stick') 'Install: a log that cannot be written does not stop the clean-up, and it says so'
Assert-True ($script:Entries.Count -eq 2 -and $script:Order.Count -eq 2 -and -not (Test-Path -LiteralPath $espOc)) 'Install with a broken log: the laptop is as before'

# ---- the new copy cannot be taken away again (a file in it is in use)
Reset-Machine
$script:FailOn = @('/set * path *')
$script:LockOnFail = $true
$r = Invoke-Tool 'Install'
if ($script:Lock) { $script:Lock.Dispose(); $script:Lock = $null }
Assert-True ($r.Code -eq 1 -and $r.Text -match 'could not be taken away again' -and $r.Text -match 'press 2') 'Install: when the new copy cannot be taken away again, it says so and how to'
Assert-True ($script:Entries.Count -eq 2 -and (Test-Path -LiteralPath (Join-Path $espOc 'INTERNAL-BOOT.txt'))) 'Install then: the entry is gone, and what is left of the copy still carries the marker'
$script:FailOn = @()
$r = Invoke-Tool 'Remove'
Assert-True ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $espOc)) 'Remove: takes such a leftover away'

# ---- bcdedit names Windows Boot Manager itself as the new entry
Reset-Machine
$script:CopyGivesId = $WinMgr
$r = Invoke-Tool 'Install'
Assert-True ($r.Code -eq 1) "Install: stops when bcdedit names Windows Boot Manager's own id as the new entry"
Assert-True ((Get-CallIndex '/set*') -lt 0 -and (Get-CallIndex '/delete*') -lt 0) 'Install: then never changes or deletes that entry'
Assert-True (-not (Test-Path -LiteralPath $espOc)) 'Install: then leaves nothing behind on the EFI partition'

# ---- privacy: entry ids are version-1 UUIDs, which carry a network card address
$logged = @(Get-ChildItem -LiteralPath $work -Filter 'run*.txt' | Where-Object { [IO.File]::ReadAllText($_.FullName) -match $IdRegex })
$shown = @($script:Screens | Where-Object { $_ -match $IdRegex })
Assert-True ($logged.Count -eq 0 -and $shown.Count -eq 0) 'No run shows or logs an entry id'
$masked = @($script:Screens | Where-Object { $_ -match 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx' })
Assert-True ($masked.Count -gt 0) 'Lines that held an entry id were shown, with the id masked'

# ---- the real helpers that need no administrator rights
$lines = @(Invoke-Native 'cmd.exe' @('/c', 'echo one& echo two 1>&2') | ForEach-Object { $_.Trim() })
Assert-True ($lines -contains 'one' -and $lines -contains 'two') 'Invoke-Native: returns what a Windows tool prints, its error lines too, without stopping'
$message = ''
try { Invoke-Native 'cmd.exe' @('/c', 'exit 3') | Out-Null } catch { $message = $_.Exception.Message }
Assert-True ($message -match 'exit code 3') 'Invoke-Native: a Windows tool that fails is an error that names its exit code'
Assert-True ((& $RealBitLocker) -is [bool]) 'Test-BitLockerOn: answers yes or no on this computer, without an error'
$free = & $RealFreeBytes ($env:SystemDrive + '\')
Assert-True ($free -is [long] -and $free -gt 0) 'Get-FreeBytes: reads the free space of a drive'

# ---- Mount-Esp and Dismount-Esp, with a made-up mountvol and made-up partitions and disks
$script:TestLetter = Get-FreeLetter
$script:TestRoot = $script:TestLetter + ':\'
$script:TestVolume = '\\?\Volume{00000000-0000-4000-8000-00000000abcd}\'
$script:Native = New-Object System.Collections.Generic.List[string]
$script:Dismounted = New-Object System.Collections.Generic.List[string]
$script:Bus = 'NVMe'
$script:Parts = @()
function Invoke-Native([string]$Exe, [string[]]$Arguments) {  # a made-up mountvol: records each call, answers /L
    $script:Native.Add("$Exe $($Arguments -join ' ')")
    if ($Arguments -contains '/L') { return @("    $script:TestVolume") }
    return @()
}
function Dismount-Esp([string]$Root) { $script:Dismounted.Add($Root) }
$script:PartitionNoise = $false
function Get-Partition {  # made-up partitions; it can first report an error about another disk, as Windows can
    [CmdletBinding()] param()
    if ($script:PartitionNoise) { Write-Error 'made-up: a card reader without a card' }
    return $script:Parts
}
function Get-Disk([int]$Number) { return [pscustomobject]@{ Number = $Number; BusType = $script:Bus } }
function New-MadeUpPartition([string]$Type, [string[]]$Paths) { return [pscustomobject]@{ GptType = $Type; AccessPaths = $Paths; DiskNumber = 0 } }
$espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$dataType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'

$script:Parts = @((New-MadeUpPartition $espType @($script:TestVolume)), (New-MadeUpPartition $dataType @('C:\')))
try { $got = @(& $RealMountEsp) } catch { $got = @("it stopped: $($_.Exception.Message)") }
Assert-True ($got.Count -eq 1 -and $got[0] -eq $script:TestRoot -and $script:Native.Count -ge 1 -and $script:Native[0] -eq "mountvol.exe $($script:TestLetter): /S") 'Mount-Esp: mounts the EFI partition with mountvol /S and returns its root'
Assert-True ($script:Dismounted.Count -eq 0) 'Mount-Esp: finds the EFI partition by its volume name when Windows does not list the new drive letter yet'
$script:Parts = @(New-MadeUpPartition $dataType @($script:TestRoot))
$message = ''
try { & $RealMountEsp | Out-Null } catch { $message = $_.Exception.Message }
Assert-True ($message -match 'not an EFI system partition' -and $script:Dismounted.Count -eq 1) 'Mount-Esp: refuses a partition that is not an EFI system partition and takes the drive letter away again'
$script:Parts = @(New-MadeUpPartition $espType @($script:TestRoot))
$script:Bus = 'USB'
$message = ''
try { & $RealMountEsp | Out-Null } catch { $message = $_.Exception.Message }
Assert-True ($message -match 'USB' -and $script:Dismounted.Count -eq 2) 'Mount-Esp: refuses an EFI partition on a USB disk (a stick) and takes the drive letter away again'
$script:Parts = @(New-MadeUpPartition $espType @($script:TestVolume))
$script:Bus = 'NVMe'
$script:PartitionNoise = $true
$script:Dismounted.Clear()
try { $got = @(& $RealMountEsp) } catch { $got = @("it stopped: $($_.Exception.Message)") }
Assert-True ($got.Count -eq 1 -and $got[0] -eq $script:TestRoot -and $script:Dismounted.Count -eq 0) 'Mount-Esp: an error Windows reports about another disk does not hide the EFI partition'
& $RealDismountEsp $script:TestRoot
Assert-True ($script:Native[$script:Native.Count - 1] -eq "mountvol.exe $($script:TestLetter): /D") 'Dismount-Esp: takes the drive letter away with mountvol /D'

if ($script:Failures) { Write-Host "INTERNAL-BOOT E2E FAIL: $($script:Failures) checks failed"; exit 1 }
Write-Host 'INTERNAL-BOOT E2E PASS'
