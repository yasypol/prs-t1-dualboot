# 1-write-sd.ps1 - Writes an image to the whole microSD (in the card reader of the PC) and verifies it.
#
# Without -Image: downloads the image of jpa (Sony firmware 1.0.07 with ADB and root, for booting from the microSD),
# unpacks it (needs 7-Zip) and checks its SHA-1. With -Image: writes that file, for example a backup made with
# backup-sd.ps1 (its .sha1 file next to it is used to check it).
# ERASES THE WHOLE CARD. Asks you to choose the disk and to confirm. Needs administrator rights.
param(
    [string]$Image = '',
    [string]$Sha1 = '',
    [int]$Disk = -1
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'lib\disk.ps1')
$Dl = Join-Path $Repo 'downloads'; New-Item -ItemType Directory -Force $Dl | Out-Null
$LogDir = Join-Path $Repo 'logs'; New-Item -ItemType Directory -Force $LogDir | Out-Null
$Log = Join-Path $LogDir ("write-sd-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
function L([string]$t, [string]$c = 'White') { $l = "{0:HH:mm:ss}  $t" -f (Get-Date); Write-Host $l -ForegroundColor $c; Add-Content -Path $Log -Value $l -Encoding UTF8 }

$JpaName = 'sd_card_PRS-T1_1.0.07_adb_enabled.bin'
$JpaSha1 = '536264be955c40379cf56b497327a1214a0c9dd0'
# jpa's site is the only source of this image: there is no working mirror (the archive.org copy cannot be downloaded).
$JpaUrls = @(
    "https://jpa.kapsi.fi/stuff/other/$JpaName.xz"
)

function Get-JpaImage {
    $bin = Join-Path $Dl $JpaName
    if (Test-Path $bin) { return $bin }
    $xz = "$bin.xz"
    if (-not (Test-Path $xz)) {
        foreach ($u in $JpaUrls) {
            try { L "Downloading the jpa image (~1 GB): $u"; Invoke-WebRequest -UseBasicParsing -Uri $u -OutFile "$xz.part"; Move-Item "$xz.part" $xz; break }
            catch { L "  failed: $($_.Exception.Message)" 'Yellow'; Remove-Item "$xz.part" -ErrorAction SilentlyContinue }
        }
        if (-not (Test-Path $xz)) { throw "Could not download the image from jpa's site (the only source). If you have a copy of $JpaName.xz, put it in $Dl and run this again: its SHA-1 is checked anyway." }
    }
    $7z = @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $7z) { throw "7-Zip is needed to unpack the .xz file. Install it (https://www.7-zip.org or 'winget install 7zip.7zip') and run this again." }
    L "Unpacking with 7-Zip (3.8 GB)..."
    & $7z e -y "-o$Dl" $xz | Out-Null
    if (-not (Test-Path $bin)) { throw "Unpacking failed." }
    return $bin
}

$locks = @()
try {
    Assert-Admin
    if (-not $Image) { $Image = Get-JpaImage; if (-not $Sha1) { $Sha1 = $JpaSha1 } }
    if (-not (Test-Path $Image)) { throw "Not found: $Image" }
    if (-not $Sha1 -and (Test-Path "$Image.sha1")) { $Sha1 = ((Get-Content "$Image.sha1" -Raw).Trim() -split '\s+')[0] }
    if (-not $Sha1) { throw "I need the SHA-1 of the image (-Sha1 or a file $Image.sha1)." }
    $img = Get-Item $Image
    L "Image: $($img.FullName) ($($img.Length) bytes). Checking its SHA-1..."
    $h = (Get-FileHash $img.FullName -Algorithm SHA1).Hash.ToLower()
    if ($h -ne $Sha1.ToLower()) { throw "SHA-1 of the image is $h, expected $Sha1. The file is damaged: download it again." }
    L "SHA-1 OK: $h" 'Green'
    if ($img.Length % 512 -ne 0) { throw "The image is not a multiple of 512 bytes." }

    $d = Select-Card $Disk 'WILL BE ERASED'
    if ($img.Length -gt $d.Size) { throw ("The image ({0:N2} GB) does not fit on this card ({1:N2} GB)." -f ($img.Length / 1GB), ($d.Size / 1GB)) }
    $ok = Read-Host ("Type YES to ERASE disk {0} ({1}, {2:N2} GB) and write the image" -f $d.Number, $d.FriendlyName, ($d.Size / 1GB))
    if ($ok -cne 'YES') { throw "Cancelled: nothing written." }

    $locks = Lock-CardVolumes $d.Number
    $src = [IO.File]::OpenRead($img.FullName)
    $dst = [RawDisk]::Open("\\.\PhysicalDrive$($d.Number)", $true)
    $buf = New-Object byte[] (4MB); $total = 0L; $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    try {
        while (($n = $src.Read($buf, 0, $buf.Length)) -gt 0) {
            $dst.Write($buf, 0, $n); $total += $n
            if ($sw.Elapsed.TotalSeconds -ge $next) { L ("Written {0:N0} of {1:N0} MiB ({2:P0}), {3:N1} MiB/s" -f ($total / 1MB), ($img.Length / 1MB), ($total / $img.Length), ($total / 1MB / [math]::Max($sw.Elapsed.TotalSeconds, 1))); $next += 15 }
        }
        $dst.Flush()
    } finally { $dst.Close(); $src.Close() }
    L ("Written: {0} bytes in {1:N0} s. Verifying (reading the card again)..." -f $total, $sw.Elapsed.TotalSeconds)
    foreach ($x in $locks) { try { $x.Close() } catch {} }; $locks = @()
    $hv = Read-CardSha1 $d.Number $img.Length { param($f) L ("Verified {0:P0}" -f $f) }
    if ($hv -ne $h) { throw "VERIFICATION FAILED: the card gives $hv. Try again; if it repeats, use another card." }
    L "DONE AND VERIFIED (SHA-1 of the card = image). Take the card out (do NOT format it if Windows asks)." 'Green'
}
catch { L "ERROR: $($_.Exception.Message)" 'Red' }
finally {
    foreach ($x in $locks) { try { $x.Close() } catch {} }
    L "Log: $Log"
}
