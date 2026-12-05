# 3-install.ps1 - Installs the boot menu, KOReader and the extras on the microSD, through USB (ADB).
#
# Before: steps 1 and 2 of the guide done (microSD with the jpa image, reader starting from the microSD).
# The reader must be ON, in "Sony Reader" (the Android of the microSD), connected to the PC by USB.
# It writes ONLY to the microSD of the reader (never to its internal memory):
#   - optional: makes the FAT partition of the microSD (books) use the whole card (its files are copied to the PC
#     first and copied back afterwards)
#   - /system/etc/install-recovery.sh            boot menu (Android or KOReader) + fixes for the Sony libraries
#   - /data/local/prstux-menu/                   menu program and pictures
#   - /data/local/tmp/arrancar-prstux.sh, usb-vigia.sh   start KOReader / keep ADB working
#   - FAT: prstux.img (KOReader), koreader-extra\ (plugins, patches, dictionaries, fonts), ShelfSync
# Usage:   .\3-install.ps1 [-Language es|en] [-PrstuxImage <file>] [-NoEnlarge] [-Update]
#   -Update  only copies the scripts, menu, plugins and patches again (keeps prstux.img and your KOReader settings)
param(
    [ValidateSet('', 'es', 'en')][string]$Language = '',
    [string]$PrstuxImage = '',
    [switch]$NoEnlarge,
    [switch]$Update
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Dev = Join-Path $Repo 'device'
$Dl = Join-Path $Repo 'downloads'; New-Item -ItemType Directory -Force $Dl | Out-Null
$LogDir = Join-Path $Repo 'logs'; New-Item -ItemType Directory -Force $LogDir | Out-Null
$Log = Join-Path $LogDir ("install-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
# Where the ready-made prstux.img is published (GitHub Release of this repository):
$ReleaseBase = 'https://github.com/yasypol/prs-t1-dualboot/releases/latest/download'
$PlatformToolsUrl = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'
$ShelfSyncUrl = 'https://github.com/Lyfts/ShelfSync/releases/download/1.8.5/shelfsync.koplugin.zip'
$ShelfSyncSha = 'a7ce29332b32c48e540a97992dfab01633ca6212d29b15c1048518198d29f87a'
$ShelfSyncApiSha = '3891041d7d328c51d16db0d7d574ea6f4b2522ed3fb82cff1d3dae259a100838'   # original api.lua of 1.8.5

function Say([string]$t, [string]$c = 'Cyan') { Write-Host $t -ForegroundColor $c; Add-Content -Path $Log -Value ("{0:HH:mm:ss} {1}" -f (Get-Date), $t) -Encoding UTF8 }
function Fail([string]$t) { throw $t }
function Sha256([string]$f) { (Get-FileHash $f -Algorithm SHA256).Hash.ToLower() }
function Ask([string]$q) { do { $a = (Read-Host "$q [y/n]").Trim().ToLower() } while ($a -notin 'y', 'n', 's', 'yes', 'no', 'si'); return ($a -in 'y', 's', 'yes', 'si') }

# ---------------------------------------------------------------- adb
$Adb = Join-Path $Repo 'tools\platform-tools\adb.exe'
if (-not (Test-Path $Adb)) {
    Say "Downloading Android platform-tools (adb) from Google..."
    $zip = Join-Path $Dl 'platform-tools-latest-windows.zip'
    Invoke-WebRequest -UseBasicParsing -Uri $PlatformToolsUrl -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath (Join-Path $Repo 'tools') -Force
}
function A {
    # Runs adb with the given arguments; returns its output (text). Throws if adb fails.
    # (Windows PowerShell 5.1 turns every stderr line of a program into an error: with 'Stop' that would abort.)
    $ErrorActionPreference = 'Continue'
    $out = & $Adb @args 2>&1 | ForEach-Object { "$_" }
    $txt = ($out -join "`n") -replace "`r", ''
    Add-Content -Path $Log -Value ("> adb " + ($args -join ' ') + "`n" + $txt) -Encoding UTF8
    if ($LASTEXITCODE -ne 0) { throw "adb $($args -join ' ') failed: $txt" }
    return $txt
}
function Sh([string]$cmd) { return (A shell $cmd) }
function Wait-Reader([int]$sec = 600) {
    Say "Waiting for the reader on USB (up to $sec s)..." 'Yellow'
    $ErrorActionPreference = 'Continue'
    $t = [Diagnostics.Stopwatch]::StartNew()
    while ($t.Elapsed.TotalSeconds -lt $sec) {
        $s = (& $Adb get-state 2>$null); if ("$s".Trim() -eq 'device') { Start-Sleep 3; return }
        Start-Sleep 2
    }
    Fail "The reader does not appear over ADB. Is it on, in Sony Reader, with the USB cable? (see docs, Troubleshooting)"
}
function Pull-Sector0([string]$to) {
    [void](Sh 'dd if=/dev/block/mmcblk0 of=/data/local/tmp/mbr-now.bin bs=512 count=1')
    [void](A pull /data/local/tmp/mbr-now.bin $to)
    return [IO.File]::ReadAllBytes($to)
}
function Get-Info {
    $i = @{}
    $i.Id = Sh 'id'
    $i.Mounts = Sh 'cat /proc/mounts'
    $i.Size = [long](Sh 'cat /sys/block/mmcblk0/size').Trim()
    $i.P4Start = [long](Sh 'cat /sys/block/mmcblk0/mmcblk0p4/start').Trim()
    $i.P4Count = [long](Sh 'cat /sys/block/mmcblk0/mmcblk0p4/size').Trim()
    return $i
}
function Check-Reader {
    $i = Get-Info
    if ($i.Id -notmatch 'uid=0') { Fail "ADB is not root. This must be the Android of the jpa microSD image." }
    if ($i.Mounts -notmatch '/dev/block/mmcblk0p10 /system ') { Fail "The reader is NOT running the system of the microSD (/system is not mmcblk0p10). Do step 2 of the guide first." }
    $mbr = Pull-Sector0 (Join-Path $env:TEMP 'prst1-mbr.bin')
    $diskId = (($mbr[440..443] | ForEach-Object { '{0:x2}' -f $_ }) -join '')
    if (($diskId -ne 'd9b0cc1e') -or ($mbr[510] -ne 0x55) -or ($mbr[511] -ne 0xAA)) { Fail "The microSD does not have the jpa partition table." }
    $s4 = [BitConverter]::ToUInt32($mbr, 446 + 48 + 8); $c4 = [BitConverter]::ToUInt32($mbr, 446 + 48 + 12)
    if ($s4 -ne $i.P4Start -or $c4 -ne $i.P4Count) { Fail "Partition table and kernel disagree about partition 4 (reboot the reader and try again)." }
    $i.Mbr = $mbr
    return $i
}
function Sd-Mounted($i) { return ($i.Mounts -match ' /mnt/sdcard vfat') }
function Mount-Sd { [void](Sh 'busybox mount -t vfat -o rw,noatime,utf8,uid=1000,gid=1015,fmask=0002,dmask=0002 /dev/block/mmcblk0p4 /mnt/sdcard') }

# ---------------------------------------------------------------- make partition 4 use the whole card
function Enlarge-P4($i) {
    $newCount = [long]([math]::Floor(($i.Size - $i.P4Start) / 8) * 8)
    $bak = Join-Path $Repo ("backups\p4-before-enlarge-{0:yyyyMMdd-HHmmss}" -f (Get-Date)); New-Item -ItemType Directory -Force $bak | Out-Null
    Say ("Partition 4 (books): {0:N1} GiB -> {1:N1} GiB" -f ($i.P4Count * 512 / 1GB), ($newCount * 512 / 1GB))
    Say "1/6 Copying its files to the PC ($bak)..."
    $nDev = ((Sh 'busybox find /mnt/sdcard -type f') -split "`n" | Where-Object { $_.Trim() }).Count
    [void](A pull /mnt/sdcard/. $bak)
    $nPc = (Get-ChildItem -Recurse -File -Force $bak).Count
    if ($nPc -ne $nDev) { Fail "Copy incomplete ($nPc of $nDev files). Nothing changed on the reader." }
    [IO.File]::WriteAllBytes((Join-Path $bak 'mbr-before.bin'), $i.Mbr)
    Say "   $nPc files copied." 'Green'
    Say "2/6 Stopping Android and unmounting the partition..."
    [void](Sh 'stop zygote'); Start-Sleep 3
    [void](Sh 'umount /mnt/sdcard'); Start-Sleep 1
    if ((Sh 'cat /proc/mounts') -match 'mmcblk0p4') { Fail "Partition 4 is still mounted. Reboot the reader and try again (nothing changed)." }
    Say "3/6 Writing the new partition table (only the size of partition 4 changes)..."
    $new = [byte[]]$i.Mbr.Clone(); [Array]::Copy([BitConverter]::GetBytes([uint32]$newCount), 0, $new, 446 + 48 + 12, 4)
    $newFile = Join-Path $bak 'mbr-new.bin'; [IO.File]::WriteAllBytes($newFile, $new)
    $now = Pull-Sector0 (Join-Path $env:TEMP 'prst1-mbr2.bin')
    if (-not [Linq.Enumerable]::SequenceEqual([byte[]]$now, [byte[]]$i.Mbr)) { Fail "Sector 0 changed meanwhile. Nothing written." }
    [void](A push $newFile /data/local/tmp/mbr-new.bin)
    [void](Sh 'busybox dd if=/data/local/tmp/mbr-new.bin of=/dev/block/mmcblk0 bs=512 count=1 conv=fsync')
    [void](Sh 'sync')
    $after = Pull-Sector0 (Join-Path $env:TEMP 'prst1-mbr3.bin')
    if (-not [Linq.Enumerable]::SequenceEqual([byte[]]$after, [byte[]]$new)) { Fail "The partition table read back is different! Do not turn the reader off; see docs, Troubleshooting. Old table: $bak\mbr-before.bin" }
    Say "   Partition table written and verified." 'Green'
    Say "4/6 Restarting the reader so that it sees the new size..."
    [void](A reboot); Start-Sleep 10; Wait-Reader
    $i2 = Get-Info
    if ($i2.P4Count -ne $newCount) { Fail "After restarting, partition 4 has $($i2.P4Count) sectors instead of $newCount." }
    Say "5/6 Formatting partition 4 (FAT32)..."
    [void](Sh 'stop zygote'); Start-Sleep 3
    [void](Sh 'umount /mnt/sdcard'); Start-Sleep 1
    if ((Sh 'cat /proc/mounts') -match 'mmcblk0p4') { Fail "Partition 4 is still mounted; cannot format. Your files are on the PC in $bak." }
    $f = Sh ("newfs_msdos -F 32 -c 8 -O MSWIN4.1 -m 0xf8 -o {0} -s {1} /dev/block/mmcblk0p4" -f $i.P4Start, $newCount)
    Say $f 'DarkGray'
    Mount-Sd
    if ((Sh 'cat /proc/mounts') -notmatch ' /mnt/sdcard vfat') { Fail "The new partition could not be mounted. Your files are on the PC in $bak." }
    Say "6/6 Copying the files back..."
    Get-ChildItem -Force $bak | Where-Object { $_.Name -notlike 'mbr-*.bin' } | ForEach-Object { [void](A push $_.FullName /mnt/sdcard/) }
    $n2 = ((Sh 'busybox find /mnt/sdcard -type f') -split "`n" | Where-Object { $_.Trim() }).Count
    if ($n2 -lt $nDev) { Fail "Only $n2 of $nDev files copied back. They are all on the PC in $bak." }
    Say ("Partition 4 now has {0:N1} GiB. Copy of the old files kept in {1}" -f ($newCount * 512 / 1GB), $bak) 'Green'
}

# ---------------------------------------------------------------- files
function Get-Prstux {
    if ($PrstuxImage) { if (-not (Test-Path $PrstuxImage)) { Fail "Not found: $PrstuxImage" }; return $PrstuxImage }
    $local = Join-Path $Repo 'prstux\out\prstux.img'
    if (Test-Path $local) { Say "Using the prstux.img you built: $local"; return $local }
    $img = Join-Path $Dl 'prstux.img'; $sum = "$img.sha256"
    Say "Downloading prstux.img (KOReader, ~320 MB) from the Release of this project..."
    Invoke-WebRequest -UseBasicParsing -Uri "$ReleaseBase/prstux.img.sha256" -OutFile $sum
    $want = ((Get-Content $sum -Raw).Trim() -split '\s+')[0].ToLower()
    if (-not ((Test-Path $img) -and (Sha256 $img) -eq $want)) { Invoke-WebRequest -UseBasicParsing -Uri "$ReleaseBase/prstux.img" -OutFile $img }
    if ((Sha256 $img) -ne $want) { Remove-Item $img; Fail "prstux.img downloaded with a wrong SHA-256 (deleted). Try again." }
    return $img
}
function Get-ShelfSync {
    $zip = Join-Path $Dl 'shelfsync.koplugin-1.8.5.zip'
    if (-not ((Test-Path $zip) -and (Sha256 $zip) -eq $ShelfSyncSha)) { Say "Downloading ShelfSync 1.8.5 (Goodreads etc.)..."; Invoke-WebRequest -UseBasicParsing -Uri $ShelfSyncUrl -OutFile $zip }
    if ((Sha256 $zip) -ne $ShelfSyncSha) { Fail "ShelfSync zip with a wrong SHA-256." }
    $x = Join-Path $Dl 'shelfsync'; if (Test-Path $x) { Remove-Item -Recurse -Force $x }
    Expand-Archive -Path $zip -DestinationPath $x
    $plugin = Get-ChildItem -Recurse -Directory $x | Where-Object Name -eq 'shelfsync.koplugin' | Select-Object -First 1
    if (-not $plugin) { $plugin = Get-Item $x }
    $api = Get-ChildItem -Recurse -File $plugin.FullName -Filter api.lua | Where-Object { $_.FullName -match 'goodreads' } | Select-Object -First 1
    if (-not $api -or (Sha256 $api.FullName) -ne $ShelfSyncApiSha) { Fail "ShelfSync: goodreads api.lua is not the expected one; not patching." }
    Copy-Item (Join-Path $Repo 'koreader\shelfsync\api.lua') $api.FullName -Force   # TLS certificate check + longer timeouts
    return $plugin.FullName
}
function Push-Exec([string]$src, [string]$dst) { [void](A push $src $dst); [void](Sh "chmod 755 $dst") }
function Set-KoLanguage([string]$lang) {
    Say "Setting the KOReader language ($lang)..."
    $R = '/data/local/prstux'
    [void](Sh 'busybox sh /data/local/tmp/arrancar-prstux.sh montar')
    $tmp = Join-Path $env:TEMP 'prst1-settings.reader.lua'
    [void](A pull "$R/koreader/settings.reader.lua" $tmp)
    $s = [IO.File]::ReadAllText($tmp) -replace '(?m)^\s*\["language"\] = "[^"]*",\r?\n', ''
    $s = $s -replace '(?m)^return \{', "return {`n    [`"language`"] = `"$lang`","
    [IO.File]::WriteAllText($tmp, $s.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
    [void](A push $tmp "$R/koreader/settings.reader.lua")
    [void](Sh "sync; for d in mnt/onboard system tmp dev/pts dev proc sys; do umount $R/`$d; done; umount $R; busybox losetup -d /dev/block/loop7")
}

# ---------------------------------------------------------------- main
try {
    Say "=== PRS-T1 dual boot: installer (log: $Log)"
    if (-not $Language) { $Language = (Read-Host "Language for the menu and KOReader / Idioma del menu y de KOReader (es/en)").Trim().ToLower() }
    while ($Language -notin 'es', 'en') { $Language = (Read-Host "Type es or en").Trim().ToLower() }
    Wait-Reader
    $i = Check-Reader
    Say ("Reader OK: root, system of the microSD, card {0:N1} GiB, partition 4 = {1:N1} GiB." -f ($i.Size * 512 / 1GB), ($i.P4Count * 512 / 1GB)) 'Green'

    if (-not $Update) {
        $free = ($i.Size - $i.P4Start - $i.P4Count) * 512
        if (-not $NoEnlarge -and $free -gt 256MB) {
            Say ("There are {0:N1} GiB unused at the end of the card." -f ($free / 1GB)) 'Yellow'
            if (Ask "Make the books partition use the whole card? (recommended; its files are copied to the PC first)") { Enlarge-P4 $i; $i = Check-Reader }
        }
        $img = Get-Prstux
    }
    $i = Get-Info
    if (-not (Sd-Mounted $i)) { Fail "The microSD partition is not mounted on the reader. If you turned on 'USB mass storage' on the reader, turn it off." }

    Say "Copying the boot menu and the start scripts..."
    [void](Sh 'mkdir /data/local/prstux; mkdir /data/local/prstux-menu')
    Push-Exec (Join-Path $Dev 'data\local\tmp\arrancar-prstux.sh') '/data/local/tmp/arrancar-prstux.sh'
    Push-Exec (Join-Path $Dev 'data\local\tmp\usb-vigia.sh') '/data/local/tmp/usb-vigia.sh'
    Push-Exec (Join-Path $Dev 'data\local\prstux-menu\menu-arranque') '/data/local/prstux-menu/menu-arranque'
    foreach ($g in 'menu-android.gray', 'menu-koreader.gray') { [void](A push (Join-Path $Dev "data\local\prstux-menu\$Language\$g") "/data/local/prstux-menu/$g") }
    if (-not $Update) { [void](Sh 'echo koreader > /data/local/prstux-menu/ultima') }
    $irs = Join-Path $Dev 'system\etc\install-recovery.sh'
    [void](A push $irs /data/local/tmp/install-recovery.sh)
    [void](Sh 'busybox mount -o remount,rw /system')
    [void](Sh 'busybox cp /data/local/tmp/install-recovery.sh /system/etc/install-recovery.sh; chmod 755 /system/etc/install-recovery.sh; sync')
    [void](Sh 'busybox mount -o remount,ro /system')
    $chk = Join-Path $env:TEMP 'prst1-irs.sh'; [void](A pull /system/etc/install-recovery.sh $chk)
    if ((Sha256 $chk) -ne (Sha256 $irs)) { Fail "install-recovery.sh on the reader is different from the one sent." }

    Say "Copying koreader-extra (plugins, patches, folders for dictionaries and fonts)..."
    [void](Sh 'mkdir /mnt/sdcard/koreader-extra; mkdir /mnt/sdcard/koreader-extra/plugins; mkdir /mnt/sdcard/koreader-extra/patches; mkdir /mnt/sdcard/koreader-extra/dict; mkdir /mnt/sdcard/koreader-extra/fonts; mkdir /mnt/sdcard/Sony_Reader; mkdir /mnt/sdcard/Sony_Reader/books; mkdir /mnt/sdcard/Sony_Reader/books/Calibre; mkdir /mnt/sdcard/Audio; mkdir /mnt/sdcard/Audio/Musica; mkdir /mnt/sdcard/Audio/Audiolibros')
    $kx = Join-Path $Dev 'sdcard\koreader-extra'
    Get-ChildItem (Join-Path $kx 'plugins') -Directory | ForEach-Object { [void](A push $_.FullName "/mnt/sdcard/koreader-extra/plugins/") }
    Get-ChildItem (Join-Path $kx 'patches') -File | ForEach-Object { [void](A push $_.FullName "/mnt/sdcard/koreader-extra/patches/") }
    [void](A push (Join-Path $kx 'README.txt') /mnt/sdcard/koreader-extra/README.txt)
    $ss = Get-ShelfSync
    [void](A push $ss /mnt/sdcard/koreader-extra/plugins/)

    if (-not $Update) {
        $have = (Sh 'ls -l /mnt/sdcard/prstux.img') -match 'prstux.img'
        if ($have -and -not (Ask "There is already a prstux.img on the card (KOReader with its settings). Replace it with a new one? (your KOReader settings and history would be lost)")) {
            Say "prstux.img kept."
        } else {
            Say "Copying prstux.img (KOReader, ~320 MB, takes a few minutes)..."
            [void](A push $img /mnt/sdcard/prstux.img)
            $dsum = ((Sh 'busybox sha256sum /mnt/sdcard/prstux.img').Trim() -split '\s+')[0].ToLower()
            if ($dsum -ne (Sha256 $img)) { Fail "prstux.img on the reader has a different SHA-256 ($dsum). Run the installer again." }
            Say "   prstux.img copied and verified." 'Green'
            Set-KoLanguage $Language
        }
    }
    [void](Sh 'sync')
    Say "INSTALLATION FINISHED. The reader restarts now: you will see the menu (page key < = KOReader, page key > = Sony Reader)." 'Green'
    [void](A reboot)
}
catch { Say "ERROR: $($_.Exception.Message)" 'Red'; Say "Log: $Log" 'Yellow'; exit 1 }
