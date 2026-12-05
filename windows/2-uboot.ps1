# 2-uboot.ps1 - Talks to U-Boot of the Sony PRS-T1 through the serial port (UART pads + USB-serial adapter).
#
# Modes (-Mode):
#   listen   Only listens (needs only GND and the reader's TX). Use it to check the wiring: you should see the
#            U-Boot and Linux messages when you press RESET. Writes nothing anywhere.
#   test     Stops U-Boot, checks the microSD (jpa image) and the internal memory, COPIES the two blocks that belong
#            to your reader (Id and Waveform) from the internal memory to the microSD, and boots the microSD ONCE
#            (in RAM). Writes ONLY to the microSD. Nothing is written to the internal memory (eMMC).
#   install  Same checks and copies as "test", then writes a new U-Boot environment to the internal memory
#            (eMMC, offset 0xC0000) so that the reader starts from the microSD by itself, and from the internal
#            memory when there is no (bootable) microSD. Only after ALL checks pass. Then resets the reader.
#   undo     Restores the original environment (copy of the "Normal Boot Env" at 0xF00000 into 0xC0000).
#
# How to use it: docs/en/guide.md, step 5 (docs/es/guia.md, paso 5). Every session is saved in logs\uboot-*.txt.
# The script waits for you to press RESET (a small hole on the back) with the reader ON; it then sends spaces
# to stop the automatic start ("Hit any key to stop autoboot").
#
# Self test without a reader (checks the environment builder against the files in tests\):
#   .\2-uboot.ps1 -SelfTest
param(
    [ValidateSet('listen', 'test', 'install', 'undo')][string]$Mode = 'listen',
    [string]$Port = '',
    [int]$WaitSeconds = 900,
    [int]$CaptureSeconds = 120,
    [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot

# ---------------------------------------------------------------- U-Boot environment (block of 0x20000 bytes)
# Format: CRC32 (little endian) of the following 0x1FFFC bytes + "name=value\0" ... + "\0" + zeros.
Add-Type -TypeDefinition @'
public static class Crc32Env {
  static uint[] T;
  static Crc32Env() { T = new uint[256]; for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; T[i] = c; } }
  public static uint Of(byte[] b, int off, int len) { uint c = 0xFFFFFFFFu; for (int i = off; i < off + len; i++) c = T[(c ^ b[i]) & 0xFF] ^ (c >> 8); return c ^ 0xFFFFFFFFu; }
}
'@
$EnvSize = 0x20000
function New-EnvBlock([object[]]$Vars) {
    # $Vars: list of @(name, value) in order. Returns @{ Bytes; Crc; Used }.
    $ms = New-Object IO.MemoryStream
    foreach ($v in $Vars) { $b = [Text.Encoding]::ASCII.GetBytes("$($v[0])=$($v[1])"); $ms.Write($b, 0, $b.Length); $ms.WriteByte(0) }
    $ms.WriteByte(0)
    $data = $ms.ToArray()
    if ($data.Length -gt $EnvSize - 4) { throw "Environment too big." }
    $block = New-Object byte[] $EnvSize
    [Array]::Copy($data, 0, $block, 4, $data.Length)
    $crc = [Crc32Env]::Of($block, 4, $EnvSize - 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]$crc), 0, $block, 0, 4)
    return @{ Bytes = $block; Crc = $crc; Used = 4 + $data.Length }
}
function Read-EnvVars([byte[]]$Data) {
    # $Data: the bytes after the CRC (at least up to the double zero). Returns the list of @(name, value).
    $vars = @(); $i = 0
    while ($i -lt $Data.Length -and $Data[$i] -ne 0) {
        $j = [Array]::IndexOf($Data, [byte]0, $i); if ($j -lt 0) { throw "Environment without end (read more bytes)." }
        $s = [Text.Encoding]::ASCII.GetString($Data, $i, $j - $i)
        $k = $s.IndexOf('='); if ($k -lt 1) { throw "Strange environment entry: '$s'" }
        $vars += , @($s.Substring(0, $k), $s.Substring($k + 1)); $i = $j + 1
    }
    if ($i -ge $Data.Length) { throw "Environment without end (read more bytes)." }
    return , $vars
}
function Get-Var($Vars, [string]$Name) { foreach ($v in $Vars) { if ($v[0] -eq $Name) { return $v[1] } }; return $null }
function New-SdFirstEnv($Orig) {
    # Builds "microSD first, internal memory if that fails" from the reader's OWN normal environment.
    # Same structure as the one tested on a PRS-T1 (firmware 1.0.05) on 2026-11-29 (kb: env-sd-fallback, CRC 3ffd9652).
    $bootcmd = Get-Var $Orig 'bootcmd'; $bootargs = Get-Var $Orig 'bootargs'
    foreach ($n in 'loadaddr', 'loadaddr_ramdisk') { if (-not (Get-Var $Orig $n)) { throw "The original environment has no '$n'." } }
    $re = '^(mmc read 2 \$\{loadaddr\} 0x[0-9A-Fa-f]+ 0x[0-9A-Fa-f]+);(mmc read 2 \$\{loadaddr_ramdisk\} 0x[0-9A-Fa-f]+ 0x[0-9A-Fa-f]+);bootm \$\{loadaddr\} \$\{loadaddr_ramdisk\}$'
    if ($bootcmd -notmatch $re) { throw "Unexpected original bootcmd: '$bootcmd'. Not continuing (please open an issue with your log)." }
    $emmcLoad = "$($Matches[1]); $($Matches[2])"
    if ($bootargs -notmatch '^console=\S+ init=/init bootdev=2 rawtable=0x[0-9A-Fa-f]+$') { throw "Unexpected original bootargs: '$bootargs'." }
    $new = @()
    foreach ($v in $Orig) { if ($v[0] -ne 'bootcmd' -and $v[0] -ne 'bootargs') { $new += , $v } }
    $new += , @('bootcmd', 'run bclr bsdargs bsdload bgo; run bclr bemmcargs bemmcload bgo')
    $new += , @('bootargs', $bootargs)
    $new += , @('bclr', 'mw.l ${loadaddr} 0 0x10; mw.l ${loadaddr_ramdisk} 0 0x10')
    $new += , @('bsdargs', 'setenv bootargs console=ttymxc4,115200 init=/init bootdev=0 rawtable=0xF40000')
    $new += , @('bsdload', 'mmc read 0 ${loadaddr} 0x800 0x1400; mmc read 0 ${loadaddr_ramdisk} 0x2800 0x258')
    $new += , @('bemmcargs', "setenv bootargs $bootargs")
    $new += , @('bemmcload', $emmcLoad)
    $new += , @('bgo', 'bootm ${loadaddr} ${loadaddr_ramdisk}')
    $new += , @('bootcmd_emmc', $bootcmd)
    return , $new
}

if ($SelfTest) {
    # tests\env-normal-original.bin = environment read from a PRS-T1 (1.0.05); tests\env-sd-fallback.bin = the one
    # that was written and works on that reader. The builder must reproduce it byte by byte.
    $o = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'tests\env-normal-original.bin'))
    $exp = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'tests\env-sd-fallback.bin'))
    $vars = Read-EnvVars ($o[4..($o.Length - 1)])
    $re = New-EnvBlock $vars
    $okOrig = ([BitConverter]::ToUInt32($o, 0) -eq $re.Crc)
    $nw = New-EnvBlock (New-SdFirstEnv $vars)
    $same = [Linq.Enumerable]::SequenceEqual([byte[]]$nw.Bytes, [byte[]]$exp)
    "original rebuilt with the same CRC ({0:x8}): {1}" -f $re.Crc, $okOrig
    "new environment = tested one (CRC {0:x8}, {1} bytes used): {2}" -f $nw.Crc, $nw.Used, $same
    if ($okOrig -and $same) { 'SELF TEST OK' } else { 'SELF TEST FAILED'; exit 1 }
    exit 0
}

# ---------------------------------------------------------------- serial port
$logDir = Join-Path $Repo 'logs'; New-Item -ItemType Directory -Force $logDir | Out-Null
$logFile = Join-Path $logDir ("uboot-{0}-{1:yyyyMMdd-HHmmss}.txt" -f $Mode, (Get-Date))
if (-not $Port) {
    $ports = @([System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object -Unique)
    if ($ports.Count -eq 0) { Write-Host "No serial (COM) port found. Is the USB-serial adapter plugged in? Is its driver installed?" -ForegroundColor Red; exit 1 }
    if ($ports.Count -eq 1) { $Port = $ports[0] }
    else {
        Get-CimInstance Win32_SerialPort -ErrorAction SilentlyContinue | ForEach-Object { Write-Host ("  {0}  {1}" -f $_.DeviceID, $_.Description) }
        Write-Host ("Serial ports: " + ($ports -join ', '))
        $Port = Read-Host "Which one is the USB-serial adapter? (for example COM4)"
    }
}
$p = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$p.Handshake = 'None'; $p.Encoding = [System.Text.Encoding]::GetEncoding(28591)
$log = New-Object System.IO.StreamWriter($logFile, $false, [System.Text.Encoding]::UTF8); $log.AutoFlush = $true
$script:written = $false
function Note([string]$t, [string]$c = 'Cyan') { Write-Host "`n[uboot] $t" -ForegroundColor $c; $log.WriteLine(("`n# {0:HH:mm:ss.fff} [uboot] " -f (Get-Date)) + $t) }
function Rd { if ($p.BytesToRead -gt 0) { $t = $p.ReadExisting(); Write-Host -NoNewline $t; $log.Write($t); return $t }; return '' }
function Wait-Prompt([int]$ms) {
    $r = [Diagnostics.Stopwatch]::StartNew(); $b = ''
    while ($r.ElapsedMilliseconds -lt $ms) { $b += (Rd); if ($b -match 'U-Boot\s*>\s*$') { return @{ ok = $true; txt = $b } }; Start-Sleep -Milliseconds 3 }
    return @{ ok = $false; txt = $b }
}
function Cmd([string]$c, [int]$ms = 10000, [switch]$Quiet) {
    $log.WriteLine(("`n# {0:HH:mm:ss.fff} >>> " -f (Get-Date)) + $c); $p.Write("$c`r")
    $r = Wait-Prompt $ms; if (-not $r.ok) { throw "No U-Boot prompt after '$c' (did the reader restart?)." }; return $r.txt
}
function Need([bool]$cond, [string]$what) {
    if (-not $cond) {
        if ($script:written) { throw "CHECK FAILED AFTER WRITING: $what" }
        throw "CHECK FAILED: $what. Nothing has been written to the internal memory."
    }
    Note "OK: $what" 'Green'
}
function Hex-Of([string]$txt) {   # hex bytes of a "md.b" output (the console mixes \r\n and \n\r)
    (($txt -split "[\r\n]+") | Where-Object { $_ -match '^[0-9a-f]{8}:' } | ForEach-Object { $x = ($_ -replace '^[0-9a-f]{8}:\s*', ''); $x.Substring(0, [math]::Min(47, $x.Length)) }) -join ' ' -replace '\s+', ' '
}
function Bytes-Of([string]$hex) { [byte[]]@(($hex.Trim() -split ' ') | Where-Object { $_ } | ForEach-Object { [Convert]::ToByte($_, 16) }) }
function Copy-Block([string]$name, [string]$blk, [string]$cnt, [string]$bytes) {
    $t = Cmd "mmc read 2 0x71000000 $blk $cnt" 15000; Need ($t -match 'blocks read: OK') "$name read from the internal memory"
    $t = Cmd "mmc write 0 0x71000000 $blk $cnt" 20000; Need ($t -match 'blocks (written|write): OK') "$name written to the microSD"
    $t = Cmd "mmc read 0 0x71400000 $blk $cnt" 15000; Need ($t -match 'blocks read: OK') "$name read back from the microSD"
    $t = Cmd "cmp.b 0x71000000 0x71400000 $bytes" 15000
    Need (($t -match 'Total of \d+ bytes were the same') -and ($t -notmatch '!=')) "$name identical on the microSD"
}
function Get-Prompt {
    Note "Waiting for U-Boot. Now: reader ON, microSD inside, cables connected -> press RESET (hole on the back) with a clip. (I wait up to $WaitSeconds s)" 'Yellow'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $WaitSeconds) {
        $buf = ''
        while ($clock.Elapsed.TotalSeconds -lt $WaitSeconds) {
            $p.Write(' '); $t = Rd
            if ($t) { $buf += $t; if ($buf.Length -gt 4096) { $buf = $buf.Substring($buf.Length - 4096) }; if ($buf -match 'Hit any key') { break } }
            Start-Sleep -Milliseconds 2
        }
        if ($buf -notmatch 'Hit any key') { break }
        for ($i = 0; $i -lt 20; $i++) { $p.Write(' '); Start-Sleep -Milliseconds 5; [void](Rd) }
        $p.Write([string][char]3); Start-Sleep -Milliseconds 50; $p.Write("`r")
        if ((Wait-Prompt 1500).ok) { Note "U-Boot prompt reached." 'Green'; return }
        Note "U-Boot did not stop: the adapter's TXD does not reach the reader's RX pad (check that cable). Press RESET again..." 'Yellow'
    }
    throw "No U-Boot prompt. If you saw no text at all: check GND and the reader's TX pad (use -Mode listen)."
}
function Check-Card-And-Reader {
    [void](Cmd 'mmcinfo 0')
    $t = Cmd 'mmc read 0 0x70800000 0x0 0x1'; Need ($t -match 'blocks read: OK') "microSD readable"
    $h = Hex-Of (Cmd 'md.b 0x708001b8 0x8'); Need ($h -match '^d9 b0 cc 1e') "the microSD has the jpa 1.0.07 image (disk id 1eccb0d9)   [$h]"
    $h = Hex-Of (Cmd 'md.b 0x708001fe 0x2'); Need ($h -match '^55 aa') "microSD partition table signature 55AA"
    $t = Cmd 'mmc read 2 0x70800000 0x7c00 0x1'; Need ($t -match 'blocks read: OK') "Id block of the internal memory readable"
    $t = Cmd 'md.b 0x70800000 0x40'
    Need ($t -match 'PRS-T1') "the internal memory belongs to a PRS-T1 (Id block)"
}
function Check-Sd-Kernel {
    $t = Cmd 'mmc read 0 0x70800000 0x800 0x1400' 15000; Need ($t -match 'blocks read: OK') "microSD kernel read"
    $t = Cmd 'mmc read 0 0x70C00000 0x2800 0x258' 15000; Need ($t -match 'blocks read: OK') "microSD ramdisk read"
    $t = Cmd 'iminfo 0x70800000' 15000; Need ($t -match 'Normal Kernel' -and $t -match 'Checksum \.\.\. OK') "microSD kernel valid"
    $t = Cmd 'iminfo 0x70C00000' 15000; Need ($t -match 'Normal Rootfs' -and $t -match 'Checksum \.\.\. OK') "microSD ramdisk valid"
}
function Read-Env([string]$sector, [string]$addr, [string]$what) {
    $t = Cmd "mmc read 2 $addr $sector 0x100" 15000; Need ($t -match '256 blocks read: OK') "$what read"
    $a = [Convert]::ToInt64($addr.Substring(2), 16)
    $hdr = Bytes-Of (Hex-Of (Cmd ("md.b 0x{0:x} 0x4" -f $a)))
    $t = Cmd ("crc32 0x{0:x} 0x1fffc" -f ($a + 4))
    $stored = [BitConverter]::ToUInt32($hdr, 0)
    $okCrc = $t -match ('==>\s*{0:x8}' -f $stored)
    $data = Bytes-Of (Hex-Of (Cmd ("md.b 0x{0:x} 0x800" -f ($a + 4)) 20000 -Quiet))
    return @{ Crc = $stored; CrcOk = $okCrc; Data = $data }
}

$log.WriteLine("# Start: {0:yyyy-MM-dd HH:mm:ss.fff}  Mode=$Mode Port=$Port" -f (Get-Date))
try {
    $p.Open(); $p.DiscardInBuffer()
    if ($Mode -eq 'listen') {
        Note "Listening on $Port (Ctrl+C to stop). Turn the reader on or press RESET: text must appear. Nothing is sent." 'Yellow'
        $r = [Diagnostics.Stopwatch]::StartNew(); while ($r.Elapsed.TotalSeconds -lt $WaitSeconds) { [void](Rd); Start-Sleep -Milliseconds 20 }
        return
    }
    if ($Mode -in 'install', 'undo') {
        # Asked BEFORE stopping U-Boot: at its prompt the watchdog restarts the reader after ~10 s without commands.
        $what = if ($Mode -eq 'install') { 'write the new start-up settings (U-Boot environment) to the INTERNAL memory of the reader' } else { 'restore the original start-up settings in the INTERNAL memory of the reader' }
        Write-Host "`nThis will $what (only after all checks pass)." -ForegroundColor Yellow
        if ((Read-Host 'Type YES to go on') -cne 'YES') { Note 'Cancelled: nothing written.' 'Yellow'; return }
    }
    Get-Prompt
    if ($Mode -eq 'undo') {
        $n = Read-Env '0x7800' '0x71800000' 'Normal Boot Env (0xF00000)'
        Need $n.CrcOk ("Normal Boot Env with a valid CRC ({0:x8})" -f $n.Crc)
        $t = Cmd 'mmc write 2 0x71800000 0x600 0x100' 20000; $script:written = $true
        Need ($t -match '256 blocks (written|write): OK') "Normal Boot Env copied to 0xC0000"
        $t = Cmd 'mmc read 2 0x71c00000 0x600 0x100' 15000; Need ($t -match '256 blocks read: OK') "0xC0000 read back"
        $t = Cmd 'cmp.b 0x71800000 0x71c00000 0x20000' 15000
        Need (($t -match 'Total of 131072 bytes were the same') -and ($t -notmatch '!=')) "0xC0000 identical to the original environment"
        Note "UNDONE. The reader starts again only from its internal memory. Resetting..." 'Green'
        $p.Write("reset`r")
    }
    else {
        Check-Card-And-Reader
        Copy-Block 'Id block (0xF80000)' '0x7c00' '0x100' '0x20000'
        Copy-Block 'Waveform block (0x1100000, screen calibration)' '0x8800' '0x1000' '0x200000'
        if ($Mode -eq 'test') {
            Check-Sd-Kernel
            [void](Cmd 'setenv bootargs console=ttymxc4,115200 init=/init bootdev=0 rawtable=0xF40000')
            Note "TEST OK. Booting the microSD once (only in RAM). Look at the screen (connect it) or at this text." 'Magenta'
            $p.Write("bootm 0x70800000 0x70C00000`r")
        }
        else {
            # 1. Current state of the internal memory
            $act = Read-Env '0x600' '0x71400000' 'active environment (0xC0000)'
            $nor = Read-Env '0x7800' '0x71800000' 'Normal Boot Env (0xF00000)'
            Need $nor.CrcOk ("Normal Boot Env with a valid CRC ({0:x8})" -f $nor.Crc)
            $t = Cmd 'cmp.b 0x71400000 0x71800000 0x20000' 15000
            $actIsNormal = ($t -match 'Total of 131072 bytes were the same') -and ($t -notmatch '!=')
            if (-not $actIsNormal) {
                $actVars = $null; try { $actVars = Read-EnvVars $act.Data } catch {}
                if ($act.CrcOk -and $actVars -and ((Get-Var $actVars 'bootcmd') -like 'run bclr bsdargs*')) {
                    Note "The microSD-first environment is ALREADY installed. Nothing to do." 'Green'; return
                }
                Need $false "the active environment is the normal one (it is not: maybe the reader is in recovery mode; see docs, Troubleshooting)"
            }
            Note "The active environment is the normal one (it can be restored with -Mode undo)." 'Green'
            # 2. Build the new environment from the reader's own one, and prove the parser with its CRC
            $orig = Read-EnvVars $nor.Data
            foreach ($v in $orig) { $log.WriteLine("#   original: $($v[0])=$($v[1])") }
            $re = New-EnvBlock $orig
            Need ($re.Crc -eq $nor.Crc) ("original environment understood (rebuilt with the same CRC {0:x8})" -f $re.Crc)
            $new = New-EnvBlock (New-SdFirstEnv $orig)
            foreach ($v in (New-SdFirstEnv $orig)) { $log.WriteLine("#   new: $($v[0])=$($v[1])") }
            Note ("New environment: {0} bytes, CRC {1:x8}" -f $new.Used, $new.Crc)
            # 3. Load it into RAM word by word and let U-Boot check it
            [void](Cmd 'mw.b 0x71000000 0 0x20000' 15000)
            $n = [int][math]::Ceiling($new.Used / 4.0)
            for ($i = 0; $i -lt $n; $i++) {
                $w = [BitConverter]::ToUInt32($new.Bytes, 4 * $i)
                [void](Cmd ("mw.l 0x{0:x8} 0x{1:x8}" -f (0x71000000 + 4 * $i), $w) 5000)
            }
            $t = Cmd 'crc32 0x71000004 0x1fffc'
            Need ($t -match ('==>\s*{0:x8}' -f $new.Crc)) ("U-Boot computes the same CRC for the new environment ({0:x8})" -f $new.Crc)
            $back = Bytes-Of (Hex-Of (Cmd ("md.b 0x71000000 0x{0:x}" -f (4 * $n)) 20000))
            $exp = $new.Bytes[0..(4 * $n - 1)]
            Need ([Linq.Enumerable]::SequenceEqual([byte[]]$back, [byte[]]$exp)) "new environment in RAM identical byte by byte"
            # 4. The microSD must be bootable before the reader depends on it
            Check-Sd-Kernel
            # 5. Write
            Note "WRITING the new environment to the internal memory (0xC0000, 256 sectors)..." 'Magenta'
            $t = Cmd 'mmc write 2 0x71000000 0x600 0x100' 20000; $script:written = $true
            Need ($t -match '256 blocks (written|write): OK') "256 sectors written to the internal memory"
            $t = Cmd 'mmc read 2 0x71c00000 0x600 0x100' 15000; Need ($t -match '256 blocks read: OK') "0xC0000 read back"
            $t = Cmd 'cmp.b 0x71000000 0x71c00000 0x20000' 15000
            Need (($t -match 'Total of 131072 bytes were the same') -and ($t -notmatch '!=')) "what was written is identical to the new environment"
            $t = Cmd 'crc32 0x71c00004 0x1fffc'; Need ($t -match ('==>\s*{0:x8}' -f $new.Crc)) "CRC of 0xC0000 correct"
            Note "INSTALLED AND VERIFIED. Resetting: it must start from the microSD by itself." 'Green'
            $p.Write("reset`r")
            $r = [Diagnostics.Stopwatch]::StartNew(); $b = ''
            while ($r.Elapsed.TotalSeconds -lt $CaptureSeconds) { $b += (Rd); Start-Sleep -Milliseconds 20; if ($b -match 'bootdev=0' -and $b.Length -gt 20000) { break } }
            if ($b -match 'MMC read: dev # 0, block # 2048' -and $b -match 'bootdev=0') { Note "IT STARTED FROM THE microSD BY ITSELF. You can disconnect the cables." 'Green' }
            elseif ($b -match 'MMC read: dev # 2, block # 2048') { Note "It started from the internal memory (is the microSD inside?)." 'Yellow' }
            else { Note "Not clear what started: look at the log." 'Yellow' }
            return
        }
    }
    $r = [Diagnostics.Stopwatch]::StartNew(); while ($r.Elapsed.TotalSeconds -lt $CaptureSeconds) { [void](Rd); Start-Sleep -Milliseconds 20 }
}
catch {
    Note "ERROR: $($_.Exception.Message)" 'Red'
    if ($script:written) { Note "Something was written. Do not panic: run this script again with -Mode undo (it restores the original environment)." 'Red' }
}
finally {
    if ($p.IsOpen) { $p.Close() }
    $log.WriteLine(("`n# End: {0:yyyy-MM-dd HH:mm:ss.fff}" -f (Get-Date))); $log.Close()
    Write-Host "`nLog: $logFile" -ForegroundColor Cyan
}
