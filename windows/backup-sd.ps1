# backup-sd.ps1 - Full copy (raw image) of the microSD of the reader, to restore it on a new card if it dies.
# ONLY READS the card. Reads up to the end of its last partition (the unused space after it is not copied), saves
# sd-YYYYMMDD.img + .sha1, then reads the card AGAIN and compares (the copy is only good if both reads agree).
# Restore: 1-write-sd.ps1 -Image <the .img> (on a card of the same size or bigger).
#
# If the card gives a read error, many USB card readers stop reading anything until unplugged: the script then STOPS
# and tells you what to do (unplug/plug the card reader, run again with -Resume -Skip <sector>). Skipped blocks are
# saved as zeros and listed in sd-YYYYMMDD.img.skipped.txt.
param(
    [int]$Disk = -1,
    [string]$Destination = '',
    [switch]$Resume,
    [string]$Skip = ''          # start sectors of 4 MiB blocks not to read (multiples of 8192), separated by commas
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'lib\disk.ps1')
if (-not $Destination) { $Destination = Join-Path $Repo ("backups\sd-{0:yyyyMMdd}" -f (Get-Date)) }
$LogDir = Join-Path $Repo 'logs'; New-Item -ItemType Directory -Force $LogDir | Out-Null
$Log = Join-Path $LogDir ("backup-sd-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
function L([string]$t, [string]$c = 'White') { $l = "{0:HH:mm:ss}  $t" -f (Get-Date); Write-Host $l -ForegroundColor $c; Add-Content -Path $Log -Value $l -Encoding UTF8 }
[long[]]$SkipList = @($Skip -split '[,; ]+' | Where-Object { $_ } | ForEach-Object { [long]$_ })
foreach ($s in $SkipList) { if ($s % 8192 -ne 0) { throw "-Skip: $s is not the start of a 4 MiB block (multiple of 8192)." } }
$Block = 4MB

function Read-Block($rd, [long]$pos, [byte[]]$buf, [int]$want) {
    $sector = [long]($pos / 512)
    if ($SkipList -contains $sector) { [Array]::Clear($buf, 0, $want); return $true }
    try {
        $rd.Position = $pos; $got = 0
        while ($got -lt $want) { $r = $rd.Read($buf, $got, $want - $got); if ($r -le 0) { throw "short read" }; $got += $r }
        return $false
    } catch {
        $list = ((@($SkipList) + $sector) -join ',')
        throw ("Read error in the block of sector {0} ({1}).`n  -> Unplug the card reader from the PC, plug it again, and run:`n     backup-sd.cmd -Resume -Skip {2}" -f $sector, $_.Exception.Message.Trim(), $list)
    }
}
function Read-Card([int]$disk, [long]$length, [string]$save, [bool]$resume) {
    $sha = [Security.Cryptography.SHA1]::Create(); $buf = New-Object byte[] $Block; $start = 0L; $out = $null
    if ($save -and $resume -and (Test-Path $save)) {
        $start = (Get-Item $save).Length
        if ($start % $Block -ne 0 -or $start -gt $length) { throw "The partial file ($start bytes) cannot be resumed." }
        L ("Resuming after {0:N0} MiB; hashing what is already copied..." -f ($start / 1MB))
        $fs = [IO.File]::OpenRead($save)
        try { while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) { [void]$sha.TransformBlock($buf, 0, $n, $null, 0) } } finally { $fs.Close() }
        $out = [IO.File]::Open($save, 'Append')
    } elseif ($save) { $out = [IO.File]::Create($save) }
    $rd = [RawDisk]::Open("\\.\PhysicalDrive$disk", $false)
    $pos = $start; $next = 0; $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while ($pos -lt $length) {
            $want = [int][math]::Min([long]$Block, [long]($length - $pos))
            [void](Read-Block $rd $pos $buf $want)
            [void]$sha.TransformBlock($buf, 0, $want, $null, 0)
            if ($out) { $out.Write($buf, 0, $want) }
            $pos += $want
            if ($sw.Elapsed.TotalSeconds -ge $next) { L ("  {0:N0} of {1:N0} MiB ({2:P0})" -f ($pos / 1MB), ($length / 1MB), ($pos / $length)); $next += 30 }
        }
        [void]$sha.TransformFinalBlock($buf, 0, 0)
    } finally { $rd.Close(); if ($out) { $out.Close() } }
    return ([BitConverter]::ToString($sha.Hash) -replace '-', '').ToLower()
}

try {
    Assert-Admin
    $d = Select-Card $Disk 'Will be READ (not modified)'
    # Length to copy: end of the last partition of the MBR (primary entries; the extended one covers the logical ones)
    $rd = [RawDisk]::Open("\\.\PhysicalDrive$($d.Number)", $false); $mbr = New-Object byte[] 512; [void]$rd.Read($mbr, 0, 512); $rd.Close()
    if ($mbr[510] -ne 0x55 -or $mbr[511] -ne 0xAA) { throw "This card has no partition table: is it the right one?" }
    $end = 0L
    for ($e = 0; $e -lt 4; $e++) { $s = [BitConverter]::ToUInt32($mbr, 446 + 16 * $e + 8); $c = [BitConverter]::ToUInt32($mbr, 446 + 16 * $e + 12); if ($c -gt 0) { $end = [math]::Max($end, [long]$s + $c) } }
    $length = [math]::Min($end * 512, $d.Size)
    L ("Copying {0:N2} GB (up to the end of the last partition, sector {1})." -f ($length / 1GB), $end)
    New-Item -ItemType Directory -Force $Destination | Out-Null
    if ((Get-PSDrive -Name ((Resolve-Path $Destination).Path.Substring(0, 1))).Free -lt $length + 1GB) { throw "Not enough free space in $Destination." }
    $img = Join-Path $Destination ('sd-{0:yyyyMMdd}.img' -f (Get-Date))
    if ((Test-Path $img) -and -not $Resume) { throw "$img already exists (use -Resume to continue it, or move it)." }

    $h1 = Read-Card $d.Number $length $img ([bool]$Resume)
    if ((Get-Item $img).Length -ne $length) { throw "The image does not have the expected size." }
    Set-Content -Path "$img.sha1" -Value "$h1  $(Split-Path $img -Leaf)" -Encoding ASCII
    if ($SkipList.Count) {
        $SkipList | ForEach-Object { "sectors $_ - $($_ + 8191): not read (zeros in the image)" } | Set-Content "$img.skipped.txt" -Encoding ASCII
        L "WARNING: $($SkipList.Count) block(s) of 4 MiB not read (zeros): see $img.skipped.txt and docs, 'Backup'." 'Yellow'
    }
    L "SHA-1 of the image: $h1. Reading the card a second time to compare..."
    $h2 = Read-Card $d.Number $length $null $false
    if ($h2 -ne $h1) { throw "The second read gives ${h2}: the copy is NOT reliable (bad card or card reader). Try again." }
    L "BACKUP OK: $img (both reads agree). Keep it in a second place too (NAS, external disk, cloud)." 'Green'
}
catch { L "ERROR: $($_.Exception.Message)" 'Red' }
finally { L "Log: $Log" }
