$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Drawing

$src = "C:\Users\star_\AppData\Local\Programs\DeepSeek Harness\DeepSeek Harness.exe"
$outDir = "C:\Users\star_\.deepseek-harness\android-build\icon\exe"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$code = @'
using System;
using System.Runtime.InteropServices;

public class ResDump {
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern IntPtr LoadLibraryEx(string lpFileName, IntPtr hFile, uint dwFlags);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool FreeLibrary(IntPtr hModule);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool EnumResourceNames(IntPtr hModule, IntPtr lpszType, EnumResNameProc lpEnumFunc, IntPtr lParam);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr FindResource(IntPtr hModule, IntPtr lpName, IntPtr lpType);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr LoadResource(IntPtr hModule, IntPtr hResInfo);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr LockResource(IntPtr hResData);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern uint SizeofResource(IntPtr hModule, IntPtr hResInfo);

    public delegate bool EnumResNameProc(IntPtr hModule, IntPtr lpszType, IntPtr lpszName, IntPtr lParam);

    public static System.Collections.Generic.List<byte[]> DumpIcons(string path) {
        var list = new System.Collections.Generic.List<byte[]>();
        IntPtr h = LoadLibraryEx(path, IntPtr.Zero, 0x00000002);
        if (h == IntPtr.Zero) throw new Exception("LoadLibraryEx failed: " + Marshal.GetLastWin32Error());
        try {
            EnumResourceNames(h, (IntPtr)3, delegate(IntPtr hm, IntPtr t, IntPtr n, IntPtr p) {
                IntPtr info = FindResource(hm, n, (IntPtr)3);
                if (info == IntPtr.Zero) return true;
                uint size = SizeofResource(hm, info);
                IntPtr data = LoadResource(hm, info);
                if (data == IntPtr.Zero) return true;
                IntPtr ptr = LockResource(data);
                if (ptr == IntPtr.Zero) return true;
                byte[] buf = new byte[size];
                Marshal.Copy(ptr, buf, 0, (int)size);
                list.Add(buf);
                return true;
            }, IntPtr.Zero);
        } finally { FreeLibrary(h); }
        return list;
    }
}
'@
Add-Type -TypeDefinition $code -Language CSharp

$icons = [ResDump]::DumpIcons($src)
Write-Host "icon resources: $($icons.Count)"
Write-Host ""
$idx = 0
foreach ($b in $icons) {
    if ($b.Length -lt 24) { Write-Host "[$idx] too small: $($b.Length)"; $idx++; continue }
    $isPng = ($b[0] -eq 0x89) -and ($b[1] -eq 0x50) -and ($b[2] -eq 0x4E) -and ($b[3] -eq 0x47)
    $len = $b.Length
    if ($isPng) {
        $w = ([int]$b[16] -shl 24) -bor ([int]$b[17] -shl 16) -bor ([int]$b[18] -shl 8) -bor [int]$b[19]
        $h = ([int]$b[20] -shl 24) -bor ([int]$b[21] -shl 16) -bor ([int]$b[22] -shl 8) -bor [int]$b[23]
        $f = Join-Path $outDir ("exe-{0}x{1}.png" -f $w, $h)
        [System.IO.File]::WriteAllBytes($f, $b)
        Write-Host ("[{0}] PNG {1}x{2}  {3} bytes  -> {4}" -f $idx, $w, $h, $len, $f)
    } else {
        $w = [BitConverter]::ToInt32($b, 4)
        $h = [BitConverter]::ToInt32($b, 8) / 2
        $f = Join-Path $outDir ("exe-bmp-{0}x{1}.png" -f $w, $h)
        $ms = New-Object System.IO.MemoryStream(, $b)
        try {
            $ic = New-Object System.Drawing.Icon($ms)
            $bm = $ic.ToBitmap()
            $bm.Save($f, [System.Drawing.Imaging.ImageFormat]::Png)
            $ic.Dispose()
            $bm.Dispose()
            Write-Host ("[{0}] BMP {1}x{2}  {3} bytes  -> {4}" -f $idx, $w, $h, $len, $f)
        } catch {
            Write-Host ("[{0}] BMP convert failed: {1}" -f $idx, $_.Exception.Message)
        }
    }
    $idx++
}
