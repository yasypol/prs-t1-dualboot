# disk.ps1 - Shared code for 1-write-sd.ps1 and backup-sd.ps1: raw access to a USB card reader and disk choice.
Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class RawDisk {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr t);
  public static FileStream Open(string path, bool write) {
    uint GENERIC_READ=0x80000000, GENERIC_WRITE=0x40000000, SHARE_RW=3, OPEN_EXISTING=3;
    var h = CreateFile(path, write ? (GENERIC_READ|GENERIC_WRITE) : GENERIC_READ, SHARE_RW, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
    if (h.IsInvalid) throw new IOException("CreateFile " + path + " error " + Marshal.GetLastWin32Error());
    return new FileStream(h, write ? FileAccess.ReadWrite : FileAccess.Read, 1 << 20, false);
  }
  [DllImport("kernel32.dll", SetLastError=true)]
  static extern bool DeviceIoControl(SafeFileHandle h, uint code, IntPtr inb, uint insz, IntPtr outb, uint outsz, out uint ret, IntPtr ov);
  // Locks and dismounts a volume (\\.\D:). The returned handle keeps the lock until closed.
  public static SafeFileHandle LockAndDismount(string vol) {
    uint GENERIC_READ=0x80000000, GENERIC_WRITE=0x40000000, SHARE_RW=3, OPEN_EXISTING=3, r;
    var h = CreateFile(vol, GENERIC_READ|GENERIC_WRITE, SHARE_RW, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
    if (h.IsInvalid) throw new IOException("CreateFile " + vol + " error " + Marshal.GetLastWin32Error());
    if (!DeviceIoControl(h, 0x00090018, IntPtr.Zero, 0, IntPtr.Zero, 0, out r, IntPtr.Zero)) throw new IOException("FSCTL_LOCK_VOLUME " + vol + " error " + Marshal.GetLastWin32Error());
    if (!DeviceIoControl(h, 0x00090020, IntPtr.Zero, 0, IntPtr.Zero, 0, out r, IntPtr.Zero)) throw new IOException("FSCTL_DISMOUNT_VOLUME " + vol + " error " + Marshal.GetLastWin32Error());
    return h;
  }
}
'@

function Assert-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "This needs administrator rights: start it with the .cmd file (it asks for them), or from 'Terminal (Admin)'."
    }
}

function Select-Card([int]$Disk, [string]$Purpose) {
    # Lists the USB disks between 1 and 256 GB and asks which one is the microSD. Never offers system/boot disks.
    $cands = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -ge 1GB -and $_.Size -le 256GB })
    if ($cands.Count -eq 0) { throw "No USB card found (1-256 GB). Put the microSD in the card reader of the PC. If Windows asks to FORMAT it: Cancel." }
    Write-Host "`nUSB disks that can be the microSD:" -ForegroundColor Cyan
    foreach ($c in $cands) {
        $letters = (@(Get-Partition -DiskNumber $c.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter):" }) -join ' ')
        Write-Host ("  Disk {0}:  {1}  {2:N2} GB  {3}" -f $c.Number, $c.FriendlyName, ($c.Size / 1GB), $letters)
    }
    if ($Disk -lt 0) {
        if ($cands.Count -eq 1) { $Disk = $cands[0].Number; Write-Host "Only one: disk $Disk." }
        else { $Disk = [int](Read-Host "Number of the disk that is the microSD") }
    }
    $d = $cands | Where-Object Number -eq $Disk
    if (-not $d) { throw "Disk $Disk is not in the list." }
    Write-Host ("`n{0}: disk {1}, '{2}', {3:N2} GB ({4} bytes)" -f $Purpose, $d.Number, $d.FriendlyName, ($d.Size / 1GB), $d.Size) -ForegroundColor Yellow
    return $d
}

function Lock-CardVolumes([int]$Disk) {
    # Card readers are "removable" and do not accept Set-Disk -IsOffline: lock and dismount their volumes instead.
    $locks = @()
    foreach ($l in @(Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { $_.DriveLetter })) {
        $locks += [RawDisk]::LockAndDismount("\\.\${l}:")
    }
    return , $locks
}

function Read-CardSha1([int]$Disk, [long]$Length, [scriptblock]$Progress) {
    # SHA-1 of the first $Length bytes of the disk.
    $rd = [RawDisk]::Open("\\.\PhysicalDrive$Disk", $false)
    $sha = [Security.Cryptography.SHA1]::Create(); $buf = New-Object byte[] (4MB); $left = $Length; $next = 0
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while ($left -gt 0) {
            $want = [int][math]::Min([long]$buf.Length, [long]$left); $got = 0   # Min(int,int) overflows above 2 GiB
            while ($got -lt $want) { $r = $rd.Read($buf, $got, $want - $got); if ($r -le 0) { throw "Short read" }; $got += $r }
            [void]$sha.TransformBlock($buf, 0, $got, $null, 0); $left -= $got
            if ($sw.Elapsed.TotalSeconds -ge $next) { & $Progress (1 - $left / $Length); $next += 15 }
        }
        [void]$sha.TransformFinalBlock($buf, 0, 0)
    } finally { $rd.Close() }
    return ([BitConverter]::ToString($sha.Hash) -replace '-', '').ToLower()
}
