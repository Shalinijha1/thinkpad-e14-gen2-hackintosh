<#
.SYNOPSIS
  INTERNAL-BOOT: lets the laptop start macOS without the USB stick.

.DESCRIPTION
  Started by double-clicking INTERNAL-BOOT.cmd in the top folder of the stick. That file asks
  Windows for administrator rights, shows the Status and offers Install (1), Remove (2) or
  Replace (3).

  Install copies EFI\OC from the stick (OpenCore, its settings, drivers and kexts) to EFI\OC on
  the laptop's own EFI partition, checks every byte of the copy, and adds "macOS (OpenCore)" to
  the END of the laptop's start menu (F12). Windows Boot Manager stays first, so the laptop
  still starts Windows when nobody presses a key. After a change on the stick (BOOT-SETUP, a
  new kext) Install copies only what changed, and it puts a lost menu entry back.

  Remove takes the menu entry and the laptop's EFI\OC away again. Status changes nothing.

  Replace is Install for a laptop whose EFI partition already has an EFI\OC that INTERNAL-BOOT
  did not make (one copied there by hand, say). It first copies that folder onto the stick, into
  Windows-EFI-backup\OpenCore-found-on-laptop-<date>, checks every byte of that copy and has
  Windows write it out onto the stick; only then does it delete the folder from the laptop and
  install. Without such a folder it is Install.

  Before any change it checks: administrator rights; BitLocker off on the Windows drive; a whole
  stick; a boot setup that writes no log file (logs would fill the laptop's small EFI
  partition) and leaves the start order to Windows (LauncherOption Disabled); that the partition
  is the one Windows starts from, inside the laptop; that EFI\OC there was made by INTERNAL-BOOT
  (its marker file INTERNAL-BOOT.txt) or is not there at all, unless Replace saved it first;
  and that at least 20 MB stay free for Windows' own updates. It never changes EFI\Microsoft or
  EFI\Boot. Before every change to the start menu it saves Windows' boot configuration (the BCD
  store, with bcdedit /export) on the stick; bcdedit /import puts it back. When a step fails, it
  takes away again what it had just made (a new copy, a half-made entry); what it cannot take
  back, it names, with the way to do it by hand.

  The ids Windows gives start-menu entries contain the network card's address, so every id is
  shown and logged as xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx.

.PARAMETER Action
  Status (the default), Install, Remove or Replace.

.PARAMETER StickRoot
  The top folder of the USB stick. Default: the folder above this script's folder.

.PARAMETER LogPath
  A text file that gets a copy of every line shown. Default: INTERNAL-BOOT-log.txt on the stick.
  If it cannot be written, the tool says so once and carries on.
#>
[CmdletBinding()]
param(
    [ValidateSet('Status', 'Install', 'Remove', 'Replace')][string]$Action = 'Status',
    [string]$StickRoot = '',
    [string]$LogPath = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$OcRel        = 'EFI\OC'
$MarkerName   = 'INTERNAL-BOOT.txt'
$BackupRel    = 'Windows-EFI-backup'   # the stick's folder for what INTERNAL-BOOT saves before a change
$LoaderPath   = '\EFI\OC\OpenCore.efi'
$EntryLabel   = 'macOS (OpenCore)'
$MinFreeBytes = 20MB          # kept free on the EFI partition for Windows' own updates
$ClusterBytes = 4KB           # every file and folder is counted as at least this much
$FileLogBit   = 0x40          # OpenCore Misc/Debug/Target: write a log file at every start
$BootMgrId    = '{9dea862c-5cdd-4e70-acc1-f32b344d4795}'   # {bootmgr}: Windows Boot Manager
$FwBootMgrId  = '{a5a30fa2-3d06-4e9f-b5f4-a01df9d1fcba}'   # {fwbootmgr}: the firmware's start menu
$EspTypeId    = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'   # GPT type of an EFI system partition
$GuidPattern  = '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
$HiddenId     = 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx'
$LogFile      = ''            # set by the start section below

# ---------------------------------------------------------------- showing and logging

function Write-Line([string]$Text = '') {  # shows a line and adds it to the log, every id hidden; a failing log is dropped, never the work
    $safe = $Text -replace $GuidPattern, $HiddenId
    Write-Host $safe
    if (-not $script:LogFile) { return }
    try { [IO.File]::AppendAllText($script:LogFile, $safe + "`r`n") }
    catch {
        $script:LogFile = ''
        $why = $_.Exception.Message -replace $GuidPattern, $HiddenId
        Write-Host "Note: the log on the stick could not be written ($why); from here on, only this window shows what happens."
    }
}

# ---------------------------------------------------------------- the stick and the copy

function Get-Sha([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

function Get-FreshName([string]$Base) {  # Base, or Base-2, Base-3 ... when that name is taken
    $path = $Base
    $n = 2
    while (Test-Path -LiteralPath $path) { $path = "$Base-$n"; $n++ }
    return $path
}

function Test-Skipped([string]$Rel) {  # macOS's Finder files and this tool's marker are never copied or compared
    $leaf = Split-Path -Leaf $Rel
    return ($leaf -eq '.DS_Store' -or $leaf.StartsWith('._') -or $Rel -eq $MarkerName)
}

# the files (with sizes) and folders under Root, by relative path; $All keeps the skipped ones too
function Get-OcTree([string]$Root, [bool]$All = $false) {
    $files = @{}
    $dirs = @{}
    if (Test-Path -LiteralPath $Root -PathType Container) {
        $base = (Get-Item -LiteralPath $Root).FullName.TrimEnd('\') + '\'
        foreach ($item in @(Get-ChildItem -LiteralPath $Root -Recurse -Force)) {
            $rel = $item.FullName.Substring($base.Length)
            if (-not $All -and (Test-Skipped $rel)) { continue }
            if ($item.PSIsContainer) { $dirs[$rel] = $true } else { $files[$rel] = $item.Length }
        }
    }
    return [pscustomobject]@{ Files = $files; Dirs = $dirs }
}

function Compare-OcFolders([string]$Source, [string]$Target, [bool]$All = $false) {  # what copying Source over Target has to do
    $src = Get-OcTree $Source $All
    $dst = Get-OcTree $Target $All
    $copy = @($src.Files.Keys | Sort-Object | Where-Object {
            -not $dst.Files.ContainsKey($_) -or $dst.Files[$_] -ne $src.Files[$_] -or
            (Get-Sha (Join-Path $Source $_)) -ne (Get-Sha (Join-Path $Target $_)) })
    return [pscustomobject]@{
        Copy    = $copy
        Extra   = @($dst.Files.Keys | Where-Object { -not $src.Files.ContainsKey($_) } | Sort-Object)
        NewDirs = @($src.Dirs.Keys | Where-Object { -not $dst.Dirs.ContainsKey($_) } | Sort-Object)
        OldDirs = @($dst.Dirs.Keys | Where-Object { -not $src.Dirs.ContainsKey($_) } | Sort-Object -Descending)
    }
}

function Get-DiffCount($Plan) { return $Plan.Copy.Count + $Plan.Extra.Count + $Plan.NewDirs.Count + $Plan.OldDirs.Count }

function Measure-Need([string]$Source, $Plan) {  # bytes the copy may take, every file and folder rounded up
    [long]$bytes = ($Plan.NewDirs.Count + 2) * $ClusterBytes  # new folders, EFI\OC itself and the marker file
    foreach ($rel in $Plan.Copy) {
        $size = (Get-Item -LiteralPath (Join-Path $Source $rel) -Force).Length
        $bytes += [long]([math]::Ceiling($size / $ClusterBytes) * $ClusterBytes)
    }
    return $bytes
}

function Copy-OcFiles([string]$Source, [string]$Target, $Plan) {  # makes Target like Source; deletes only inside Target
    foreach ($rel in $Plan.NewDirs) { New-Item -ItemType Directory -Path (Join-Path $Target $rel) -Force | Out-Null }
    foreach ($rel in $Plan.Copy) {
        $to = Join-Path $Target $rel
        $dir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Copy-Item -LiteralPath (Join-Path $Source $rel) -Destination $to -Force
    }
    foreach ($rel in $Plan.Extra) { Remove-Item -LiteralPath (Join-Path $Target $rel) -Force }
    foreach ($rel in $Plan.OldDirs) {
        $old = Join-Path $Target $rel
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    }
}

function Write-Marker([string]$Target, [string]$Note) {  # INTERNAL-BOOT.txt: how this tool knows the folder is its own
    $text = "Made by INTERNAL-BOOT from the macOS USB stick (tools\internal-boot.ps1).`r`n" +
        "$Note`r`nTo take it away again: run INTERNAL-BOOT on the stick and press 2.`r`n"
    [IO.File]::WriteAllText((Join-Path $Target $MarkerName), $text)
}

function Remove-OurCopy([string]$Target) {  # deletes EFI\OC with its marker last: if a file is in use, what is left stays known as ours
    foreach ($item in @(Get-ChildItem -LiteralPath $Target -Force | Where-Object { $_.Name -ne $MarkerName })) {
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
    }
    Remove-Item -LiteralPath $Target -Recurse -Force
}

function Undo-NewCopy([string]$Target, [string]$Done) {  # takes away the copy this run made, or says how to
    try {
        Remove-OurCopy $Target
        Write-Line $Done
    } catch {
        Write-Line "The new copy on the laptop could not be taken away again: $($_.Exception.Message)"
        Write-Line 'Windows starts as before. What is left still carries the INTERNAL-BOOT marker: restart Windows, run INTERNAL-BOOT again and press 2 to take it away.'
    }
}

function Copy-Checked([string]$Source, [string]$Target, $Plan, [string]$Setup, [bool]$Fresh) {  # true when the laptop's copy equals the stick
    try {
        if ($Fresh) {  # the marker comes first, so a copy that stops half way is still known as ours
            New-Item -ItemType Directory -Path $Target -Force | Out-Null
            Write-Marker $Target 'Copying started; if this line is still here, the copy did not finish.'
        }
        Copy-OcFiles $Source $Target $Plan
        $left = Get-DiffCount (Compare-OcFolders $Source $Target)
        if ($left) { throw "after copying, the laptop still differs from the stick in $left places" }
        Write-Marker $Target "Copied $(Get-Date -Format 'yyyy-MM-dd HH:mm'), boot $Setup."
    } catch {
        Write-Line "Copying to the laptop failed: $($_.Exception.Message)"
        if ($Fresh -and (Test-Path -LiteralPath $Target)) {
            Undo-NewCopy $Target 'The half-made copy was taken away again; the laptop is as before.'
        } else {
            Write-Line 'The copy on the laptop is now incomplete: run INTERNAL-BOOT again and press 1 to retry or 2 to take it away.'
        }
        return $false
    }
    if ($Fresh) { Write-Line "Copied OpenCore from the stick ($Setup) to the laptop's EFI partition: $($Plan.Copy.Count) files." }
    else { Write-Line "Brought OpenCore on the laptop up to date with the stick ($Setup): $($Plan.Copy.Count) files copied, $($Plan.Extra.Count) deleted." }
    Write-Line 'Checked: every file on the laptop is the same as on the stick, byte for byte.'
    return $true
}

function Get-LiveSetup([string]$Stick) {  # the Boot-setups folder whose config.plist is live on the stick, or $null
    $live = Join-Path $Stick 'EFI\OC\config.plist'
    $setups = Join-Path $Stick 'Boot-setups'
    if (-not (Test-Path -LiteralPath $live) -or -not (Test-Path -LiteralPath $setups)) { return $null }
    $hash = Get-Sha $live
    foreach ($dir in @(Get-ChildItem -LiteralPath $setups -Directory | Sort-Object Name)) {
        $config = Join-Path $dir.FullName 'config.plist'
        if ((Test-Path -LiteralPath $config) -and (Get-Sha $config) -eq $hash) { return $dir.Name }
    }
    return $null
}

function Get-SetupText([string]$Stick) {  # "setup 1-fast", or words for a setup BOOT-SETUP did not make
    $name = Get-LiveSetup $Stick
    if ($name) { return "setup $name" }
    return 'setup of your own'
}

function Get-LogTarget([string]$ConfigText) {  # OpenCore's Misc/Debug/Target number (0 when the text names none)
    $found = [regex]::Match($ConfigText, '<key>Target</key>\s*<integer>\s*(\d+)\s*</integer>')
    if ($found.Success) { return [long]$found.Groups[1].Value }
    return 0
}

function Get-LauncherOption([string]$ConfigText) {  # OpenCore's Misc/Boot/LauncherOption (Disabled, its default, when the text names none)
    $found = [regex]::Match($ConfigText, '<key>LauncherOption</key>\s*<string>([^<]*)</string>')
    if ($found.Success) { return $found.Groups[1].Value.Trim() }
    return 'Disabled'
}

function Test-OcSource([string]$Stick) {  # why the stick's EFI\OC cannot be copied, or $null when it can
    $oc = Join-Path $Stick $OcRel
    foreach ($name in 'OpenCore.efi', 'config.plist') {
        if (-not (Test-Path -LiteralPath (Join-Path $oc $name) -PathType Leaf)) {
            return "The stick has no $OcRel\$name, so there is nothing whole to copy. Nothing was changed."
        }
    }
    $config = [IO.File]::ReadAllText((Join-Path $oc 'config.plist'))
    $redo = 'Switch the stick to setup 1 or 2 with BOOT-SETUP, then run INTERNAL-BOOT again. Nothing was changed.'
    if ((Get-LogTarget $config) -band $FileLogBit) {
        return "The stick's boot $(Get-SetupText $Stick) writes a log file at every start, which would fill the laptop's small EFI partition. $redo"
    }
    $launcher = Get-LauncherOption $config
    if ($launcher -ne 'Disabled') {
        return "The stick's boot $(Get-SetupText $Stick) has LauncherOption $launcher, which lets OpenCore put itself first in the " +
            "laptop's start order, so Windows would no longer start by itself. $redo"
    }
    return $null
}

# ---------------------------------------------------------------- the laptop's EFI partition

function Get-LaptopState([string]$Target) {  # none, ours (INTERNAL-BOOT's marker is there) or foreign
    if (-not (Test-Path -LiteralPath $Target)) { return 'none' }
    if (Test-Path -LiteralPath (Join-Path $Target $MarkerName) -PathType Leaf) { return 'ours' }
    return 'foreign'
}

function Get-ForeignText {
    return "The laptop's EFI partition already has an EFI\OC folder that was not made by INTERNAL-BOOT. " +
        "1 and 2 leave it alone; 3 saves it on the stick, then puts the stick's OpenCore in its place."
}

function Invoke-Native([string]$Exe, [string[]]$Arguments) {  # runs a Windows tool; its lines, or an error that holds them
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'  # Windows PowerShell 5.1 would stop at the first line on stderr
    try {
        $lines = @(& $Exe @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $saved
    }
    if ($code -ne 0) { throw "$Exe $($Arguments[0]) failed (exit code $code): $($lines -join ' ')" }
    return $lines
}

function Get-FreeLetter {  # a drive letter no drive uses
    $used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
    foreach ($letter in 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'R', 'Q', 'P', 'O', 'N', 'M') {
        if ($used -notcontains $letter) { return $letter }
    }
    throw 'there is no free drive letter for the EFI partition'
}

function Find-PartitionOf([string]$Root) {  # the partitions that Root, or the volume mounted at Root (mountvol /L), belong to
    $names = @($Root) + @(Invoke-Native 'mountvol.exe' @($Root.Substring(0, 2), '/L') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $found = New-Object System.Collections.Generic.List[object]
    # an error Windows reports about some other disk (a card reader without a card) must not stop this;
    # Mount-Esp still stops unless exactly one EFI system partition answers to these names
    foreach ($part in @(Get-Partition -ErrorAction SilentlyContinue)) {
        $paths = @($part.AccessPaths)
        if (@($names | Where-Object { $paths -contains $_ }).Count) { $found.Add($part) }
    }
    return $found.ToArray()
}

function Mount-Esp {  # gives the EFI partition Windows starts from a drive letter; returns its root, like S:\
    $letter = Get-FreeLetter
    Invoke-Native 'mountvol.exe' @("${letter}:", '/S') | Out-Null
    $root = "${letter}:\"
    try {
        $part = @(Find-PartitionOf $root)
        if ($part.Count -ne 1 -or $part[0].GptType -ne $EspTypeId) { throw "$root is not an EFI system partition" }
        if ((Get-Disk -Number $part[0].DiskNumber).BusType -eq 'USB') {
            throw 'the EFI partition Windows starts from is on a USB disk, not inside the laptop'
        }
    } catch {
        Dismount-Esp $root
        throw
    }
    return $root
}

function Dismount-Esp([string]$Root) {  # takes the drive letter away again
    if (-not $Root) { return }
    $drive = $Root.Substring(0, 2)
    try { Invoke-Native 'mountvol.exe' @($drive, '/D') | Out-Null }
    catch { Write-Line "Note: the EFI partition still has the drive letter $drive; 'mountvol $drive /D' as administrator takes it away." }
}

function Test-WindowsEsp([string]$Root) {  # the EFI partition Windows starts from holds Windows Boot Manager
    return (Test-Path -LiteralPath (Join-Path $Root 'EFI\Microsoft\Boot\bootmgfw.efi') -PathType Leaf)
}

function Get-FreeBytes([string]$Root) { return [long](New-Object IO.DriveInfo $Root.Substring(0, 1)).AvailableFreeSpace }

function Test-BitLockerOn {  # true unless Windows reports BitLocker off (2) for the Windows drive; true when it cannot tell
    try {
        $drive = (New-Object -ComObject Shell.Application).NameSpace($env:SystemDrive + '\')
        return ($drive.Self.ExtendedProperty('System.Volume.BitLockerProtection') -ne 2)
    } catch {
        return $true
    }
}

function Test-Admin {
    $principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------------------------------------------------------------- the F12 start menu (Windows' BCD)

function Invoke-Bcdedit([string[]]$Arguments) { return Invoke-Native 'bcdedit.exe' $Arguments }

function Get-BcdLines {  # the whole BCD store with every id in full; "/enum firmware" might leave out an entry outside the start order
    return @(Invoke-Bcdedit @('/enum', 'all', '/v'))
}

function Split-BcdBlocks([string[]]$Lines) {  # bcdedit /enum output -> one text per entry (an empty line ends each)
    $blocks = New-Object System.Collections.Generic.List[string]
    $current = New-Object System.Collections.Generic.List[string]
    foreach ($line in $Lines) {
        if ($line.Trim()) { $current.Add($line); continue }
        if ($current.Count) { $blocks.Add($current -join "`n"); $current.Clear() }
    }
    if ($current.Count) { $blocks.Add($current -join "`n") }
    return $blocks.ToArray()
}

function Get-Ids([string]$Text) {  # every id in Text, lower case, in order
    return @([regex]::Matches($Text, "\{$GuidPattern\}") | ForEach-Object { $_.Value.ToLowerInvariant() })
}

function Find-OurEntries([string[]]$Lines) {  # ids of the entries that start \EFI\OC\OpenCore.efi under our label
    $path = '(?m)\s' + [regex]::Escape($LoaderPath) + '\s*$'
    $label = '(?m)\s' + [regex]::Escape($EntryLabel) + '\s*$'
    return @(Split-BcdBlocks $Lines | Where-Object { $_ -match $path -and $_ -match $label } |
        ForEach-Object { @(Get-Ids $_)[0] } | Where-Object { $_ })
}

# The firmware's start order, first to last: the first list of ids after the start menu's own id. That is displayorder,
# which bcdedit lists before bootsequence and timeout; element names are not read, because Windows translates them.
function Get-StartOrder([string[]]$Lines) {
    foreach ($block in @(Split-BcdBlocks $Lines)) {
        $ids = @(Get-Ids $block)
        if (-not $ids.Count -or $ids[0] -ne $FwBootMgrId) { continue }
        $order = New-Object System.Collections.Generic.List[string]
        $named = $false
        foreach ($row in @($block -split "`n")) {  # a row that starts with a space carries on the element above it
            if ($order.Count -and $row -notmatch '^\s') { break }  # the next element (bootsequence, timeout): the order has ended
            $rowIds = @(Get-Ids $row)
            if (-not $rowIds.Count) { continue }
            if (-not $named) { $named = $true; continue }  # the first id is the start menu's own (identifier)
            foreach ($id in $rowIds) { $order.Add($id) }
        }
        return $order.ToArray()
    }
    return @()
}

function Get-MenuText([string[]]$Lines) {  # one line about our entry in the F12 start menu
    $ours = @(Find-OurEntries $Lines)
    if (-not $ours.Count) { return "no ""$EntryLabel"" entry yet." }
    $order = @(Get-StartOrder $Lines)
    $copies = if ($ours.Count -gt 1) { " ($($ours.Count) copies; INTERNAL-BOOT 1 keeps one)" } else { '' }
    $at = [array]::IndexOf($order, $ours[0])
    $windows = [array]::IndexOf($order, $BootMgrId)
    $pick = 'F12 at the Lenovo logo picks macOS.'
    if ($at -lt 0) { return """$EntryLabel"" is there$copies but not in the start order; INTERNAL-BOOT 1 puts it back." }
    if ($windows -lt 0) {
        return """$EntryLabel""$copies is there, but Windows Boot Manager is not in the start order: the laptop tries what comes first there; $pick"
    }
    if ($at -lt $windows) {
        return """$EntryLabel""$copies comes before Windows Boot Manager, so the laptop starts macOS by itself."
    }
    if ($windows -gt 0) {
        return """$EntryLabel""$copies is there, after Windows Boot Manager, but another entry comes first: the laptop tries that one first; $pick"
    }
    return """$EntryLabel""$copies is there, after Windows Boot Manager: Windows starts by itself; $pick"
}

function Save-BcdBackup([string]$Stick) {  # bcdedit /export of Windows' boot configuration (the BCD store), onto the stick
    try {
        $dir = Join-Path $Stick $BackupRel
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $path = Get-FreshName (Join-Path $dir ('BCD-before-internal-boot-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss')))
        Invoke-Bcdedit @('/export', $path) | Out-Null
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'bcdedit wrote no backup file' }
    } catch {
        throw "could not save Windows' start settings (BCD) on the stick, so the start menu was left as it is: $($_.Exception.Message)"
    }
    Write-Line "Saved Windows' start settings (BCD) to $path"
}

function Undo-OurEntry([string]$Id) {  # deletes a half-made entry, or says how to
    try {
        Invoke-Bcdedit @('/delete', $Id) | Out-Null
        Write-Line 'The half-made start-menu entry was taken away again; Windows starts as before.'
    } catch {
        Write-Line "Could not take the half-made entry away again: $($_.Exception.Message)"
        Write-Line "It is called ""$EntryLabel"". To delete it: bcdedit /enum all, then bcdedit /delete with its id (as administrator)."
    }
}

function Add-OurEntry {  # true when "macOS (OpenCore)" is made, points at OpenCore and is last in the start order
    $known = @(Get-Ids (@(Get-BcdLines) -join "`n")) + $BootMgrId + $FwBootMgrId
    $answer = @(Invoke-Bcdedit @('/copy', '{bootmgr}', '/d', $EntryLabel)) -join ' '
    $id = @(Get-Ids $answer) | Select-Object -First 1
    if (-not $id) {
        Write-Line 'bcdedit made a copy of Windows Boot Manager but did not say which entry it is, so nothing more was changed.'
        Write-Line "To clean up: bcdedit /enum all (as administrator), then bcdedit /delete the entry called ""$EntryLabel""."
        return $false
    }
    if ($known -contains $id) {
        Write-Line 'bcdedit named an entry that was already there as the new one, so INTERNAL-BOOT stopped without changing anything more.'
        return $false
    }
    try {
        Invoke-Bcdedit @('/set', $id, 'path', $LoaderPath) | Out-Null
        Invoke-Bcdedit @('/set', '{fwbootmgr}', 'displayorder', $id, '/addlast') | Out-Null
        $after = @(Get-BcdLines)
        if (@(Find-OurEntries $after) -notcontains $id -or @(Get-StartOrder $after) -notcontains $id) {
            throw 'the new entry is not in the start menu after all'
        }
        Write-Line "Added ""$EntryLabel"" to the end of the F12 start menu."
        return $true
    } catch {
        Write-Line "Changing the start menu failed: $($_.Exception.Message)"
        Undo-OurEntry $id
        return $false
    }
}

function Set-OurEntry([string]$Stick, [string[]]$Ours, [string[]]$InOrder) {  # exactly one entry of ours, in the start order
    if ($Ours.Count -eq 1 -and $InOrder.Count -eq 1) { return $true }
    Save-BcdBackup $Stick
    if ($Ours.Count -eq 0) { return (Add-OurEntry) }
    $keep = if ($InOrder.Count) { $InOrder[0] } else { $Ours[0] }
    foreach ($spare in @($Ours | Where-Object { $_ -ne $keep })) {
        Invoke-Bcdedit @('/delete', $spare) | Out-Null
        Write-Line "Took a second ""$EntryLabel"" entry out of the start menu."
    }
    if ($InOrder -notcontains $keep) {
        Invoke-Bcdedit @('/set', '{fwbootmgr}', 'displayorder', $keep, '/addlast') | Out-Null
        Write-Line "Put ""$EntryLabel"" back at the end of the F12 start menu."
    }
    return $true
}

# ---------------------------------------------------------------- the three actions

function Get-LaptopText([string]$Stick, [string]$Esp) {  # one line about EFI\OC on the laptop
    $target = Join-Path $Esp $OcRel
    $state = Get-LaptopState $target
    if ($state -eq 'none') { return 'OpenCore is not on the laptop yet.' }
    if ($state -eq 'foreign') { return (Get-ForeignText) }
    $plan = Compare-OcFolders (Join-Path $Stick $OcRel) $target
    $files = $plan.Copy.Count + $plan.Extra.Count
    if ((Get-DiffCount $plan) -eq 0) { return "OpenCore on the laptop is the same as the stick ($(Get-SetupText $Stick))." }
    if ($files -eq 0) { return 'OpenCore on the laptop differs from the stick in its empty folders; INTERNAL-BOOT 1 brings it up to date.' }
    $noun = if ($files -eq 1) { 'file' } else { 'files' }
    return "OpenCore on the laptop differs from the stick in $files $noun; INTERNAL-BOOT 1 brings it up to date."
}

function Show-Status([string]$Stick, [string]$Esp) {
    $problem = Test-OcSource $Stick
    if ($problem) { Write-Line "Stick:   $problem" } else { Write-Line "Stick:   OpenCore with boot $(Get-SetupText $Stick)." }
    Write-Line "Laptop:  $(Get-LaptopText $Stick $Esp)"
    Write-Line ("         {0:N1} MB free on the laptop's EFI partition." -f ((Get-FreeBytes $Esp) / 1MB))
    Write-Line "F12:     $(Get-MenuText @(Get-BcdLines))"
    return 0
}

# true when at least $MinFreeBytes stay free after copying; Freed: what deleting an old copy first gives back
function Test-Room([string]$Source, [string]$Esp, $Plan, [long]$Freed = 0) {
    $need = Measure-Need $Source $Plan
    $free = (Get-FreeBytes $Esp) + $Freed
    if ($free - $need -ge $MinFreeBytes) { return $true }
    $when = if ($Freed) { ' once the old EFI\OC is gone' } else { '' }
    $sizes = "has {0:N1} MB free$when, the copy needs up to {1:N1} MB" -f ($free / 1MB), ($need / 1MB)
    Write-Line ("Not enough room: the laptop's EFI partition $sizes, and $($MinFreeBytes / 1MB) MB must stay free " +
        "for Windows' updates. Nothing was changed.")
    return $false
}

function Invoke-Install([string]$Stick, [string]$Esp) {
    $source = Join-Path $Stick $OcRel
    $target = Join-Path $Esp $OcRel
    $state = Get-LaptopState $target
    if ($state -eq 'foreign') { Write-Line "$(Get-ForeignText) Nothing was changed."; return 1 }
    $setup = Get-SetupText $Stick
    $plan = Compare-OcFolders $source $target
    $menu = @(Get-BcdLines)
    $ours = @(Find-OurEntries $menu)
    $order = @(Get-StartOrder $menu)
    $inOrder = @($ours | Where-Object { $order -contains $_ })
    $copyNeeded = (Get-DiffCount $plan) -gt 0
    if (-not $copyNeeded -and $ours.Count -eq 1 -and $inOrder.Count -eq 1) {
        Write-Line "Already up to date: the laptop has the same OpenCore as the stick ($setup), and ""$EntryLabel"" is in the F12 menu."
        return 0
    }
    if ($copyNeeded) {
        if (-not (Test-Room $source $Esp $plan)) { return 1 }
        if (-not (Copy-Checked $source $target $plan $setup ($state -eq 'none'))) { return 1 }
    }
    $entryOk = $false
    try { $entryOk = Set-OurEntry $Stick $ours $inOrder }
    catch { Write-Line "Changing the start menu stopped: $($_.Exception.Message)" }
    if (-not $entryOk) {
        if ($state -eq 'none') { Undo-NewCopy $target 'The new copy on the laptop was taken away again too.' }
        else { Write-Line 'Run INTERNAL-BOOT again to see where things are: 1 tries again, 2 takes OpenCore off the laptop.' }
        return 1
    }
    Write-Line 'Done. To start macOS without the stick: restart, press F12 at the Lenovo logo and choose "macOS (OpenCore)".'
    Write-Line 'When you press nothing, the laptop starts Windows as before. The USB stick keeps working too.'
    return 0
}

function Invoke-Remove([string]$Stick, [string]$Esp) {
    $target = Join-Path $Esp $OcRel
    $state = Get-LaptopState $target
    if ($state -eq 'foreign') { Write-Line "$(Get-ForeignText) Nothing was changed."; return 1 }
    $ours = @(Find-OurEntries @(Get-BcdLines))
    if ($state -eq 'none' -and -not $ours.Count) {
        Write-Line "Nothing to remove: the laptop has no OpenCore from this stick and no ""$EntryLabel"" entry."
        return 0
    }
    if ($ours.Count) {
        Save-BcdBackup $Stick
        foreach ($id in $ours) { Invoke-Bcdedit @('/delete', $id) | Out-Null }
        Write-Line "Took ""$EntryLabel"" out of the F12 start menu."
    }
    if ($state -eq 'ours') {
        Remove-OurCopy $target
        Write-Line "Deleted EFI\OC from the laptop's EFI partition; Windows' own files there are untouched."
    }
    Write-Line 'The laptop is as before INTERNAL-BOOT. The USB stick still starts macOS: F12, then the USB entry.'
    return 0
}

function Get-FreshPlan([string]$Source) {  # what copying Source to a laptop without EFI\OC has to do
    $src = Get-OcTree $Source
    return [pscustomobject]@{
        Copy = @($src.Files.Keys | Sort-Object); Extra = @(); NewDirs = @($src.Dirs.Keys | Sort-Object); OldDirs = @()
    }
}

function Measure-Tree([string]$Root) {  # bytes in every file under Root, hidden ones too: at least what deleting Root gives back
    [long]$bytes = 0
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -Recurse -Force -File)) { $bytes += $file.Length }
    return $bytes
}

# copies an EFI\OC this tool did not make onto the stick, every byte checked; returns its folder, or $null
function Save-FoundCopy([string]$Stick, [string]$Found) {
    $path = Get-FreshName (Join-Path (Join-Path $Stick $BackupRel) ('OpenCore-found-on-laptop-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss')))
    try {
        if (-not (Test-Path -LiteralPath $Found -PathType Container)) { throw 'EFI\OC there is a file, not a folder' }
        New-Item -ItemType Directory -Path $path -Force | Out-Null
        Copy-OcFiles $Found $path (Compare-OcFolders $Found $path $true)
        $left = Get-DiffCount (Compare-OcFolders $Found $path $true)
        if ($left) { throw "the copy on the stick differs from the laptop's in $left places" }
    } catch {
        Write-Line "The old EFI\OC on the laptop could not be saved on the stick: $($_.Exception.Message)"
        try { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force } }
        catch { Write-Line "Note: an incomplete copy is left on the stick in $path; it can be deleted." }
        Write-Line 'Nothing on the laptop was changed.'
        return $null
    }
    Write-Line "Saved the laptop's old EFI\OC on the stick, every file checked: $path"
    return $path
}

# has Windows write out what it still holds in memory for the stick
function Sync-Stick([string]$Stick) { Write-VolumeCache -DriveLetter $Stick.Substring(0, 1) }

function Remove-FoundCopy([string]$Target) { Remove-Item -LiteralPath $Target -Recurse -Force }  # deletes the EFI\OC Save-FoundCopy saved

function Invoke-Replace([string]$Stick, [string]$Esp) {  # Install, after saving an EFI\OC this tool did not make on the stick and deleting it
    $target = Join-Path $Esp $OcRel
    if ((Get-LaptopState $target) -ne 'foreign') { return (Invoke-Install $Stick $Esp) }
    $source = Join-Path $Stick $OcRel
    if (-not (Test-Room $source $Esp (Get-FreshPlan $source) (Measure-Tree $target))) { return 1 }
    $null = Get-BcdLines  # bcdedit has to answer before anything is saved or deleted
    $saved = Save-FoundCopy $Stick $target
    if (-not $saved) { return 1 }
    try { Sync-Stick $Stick }
    catch {
        Write-Line "Windows could not write the copy out onto the stick ($($_.Exception.Message)), so the old EFI\OC stays on the laptop."
        Write-Line "Nothing on the laptop was changed; the copy on the stick is in $saved."
        return 1
    }
    try { Remove-FoundCopy $target }
    catch {
        Write-Line "The old EFI\OC could not all be deleted from the laptop: $($_.Exception.Message)"
        Write-Line "It is saved on the stick in $saved. Windows starts as before: run INTERNAL-BOOT again and press 3."
        return 1
    }
    Write-Line "Deleted the old EFI\OC from the laptop's EFI partition; Windows' own files there are untouched."
    return (Complete-Replace $Stick $Esp $saved)
}

# Install once the old EFI\OC is gone; whatever stops it, it says where that copy is saved
function Complete-Replace([string]$Stick, [string]$Esp, [string]$Saved) {
    $code = 1
    try { $code = Invoke-Install $Stick $Esp }
    catch { Write-Line "Stopped because of an error: $($_.Exception.Message)" }
    if ($code -ne 0) {
        Write-Line "The old EFI\OC was already deleted from the laptop before this stop; it is saved on the stick in $Saved."
        Write-Line 'Windows starts as before. Run INTERNAL-BOOT again and press 1 to put OpenCore on the laptop.'
    }
    return $code
}

function Get-StartProblem([string]$Action, [string]$Stick) {  # why the action must not start, or $null
    if (-not (Test-Admin)) {
        return 'INTERNAL-BOOT needs administrator rights: start it with INTERNAL-BOOT.cmd on the stick and click Yes when Windows asks.'
    }
    if ($Action -ne 'Install' -and $Action -ne 'Replace') { return $null }
    if (Test-BitLockerOn) {
        return ('BitLocker is on for the Windows drive (or Windows could not tell). Changing the start menu then can make ' +
            'Windows ask for the BitLocker recovery key, so INTERNAL-BOOT stops here. Nothing was changed.')
    }
    return (Test-OcSource $Stick)
}

function Invoke-Main([string]$Action, [string]$StickRoot) {  # 0 when the action did what it says, 1 otherwise
    Write-Line ''
    Write-Line "INTERNAL-BOOT $Action, $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
    $esp = $null
    try {
        $problem = Get-StartProblem $Action $StickRoot
        if ($problem) { Write-Line $problem; return 1 }
        $esp = Mount-Esp
        if (-not (Test-WindowsEsp $esp)) {
            Write-Line 'The partition Windows opened is not the EFI partition Windows starts from (it has no EFI\Microsoft\Boot\bootmgfw.efi). Nothing was changed.'
            return 1
        }
        if ($Action -eq 'Install') { return (Invoke-Install $StickRoot $esp) }
        if ($Action -eq 'Replace') { return (Invoke-Replace $StickRoot $esp) }
        if ($Action -eq 'Remove') { return (Invoke-Remove $StickRoot $esp) }
        return (Show-Status $StickRoot $esp)
    } catch {
        Write-Line "Stopped because of an error: $($_.Exception.Message)"
        Write-Line 'Run INTERNAL-BOOT again to see where things are; the USB stick still starts macOS as before.'
        return 1
    } finally {
        Dismount-Esp $esp
    }
}

# ---------------------------------------------------------------- start

if (-not $StickRoot) { $StickRoot = Split-Path -Parent $PSScriptRoot }
$LogFile = if ($LogPath) { $LogPath } else { Join-Path $StickRoot 'INTERNAL-BOOT-log.txt' }
exit (Invoke-Main -Action $Action -StickRoot $StickRoot)
