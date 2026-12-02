$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Drawing

$root = Split-Path $PSScriptRoot -Parent
$srcPath = "$PSScriptRoot\icon\exe\exe-256x256.png"
$resDir = "$root\apk\res"

if (-not (Test-Path $srcPath)) { throw "source icon missing: $srcPath" }
$src = [System.Drawing.Image]::FromFile($srcPath)
Write-Host "source: $srcPath  $($src.Width)x$($src.Height)"

if (Test-Path $resDir) { Remove-Item $resDir -Recurse -Force }

function Resize-Image {
    param([System.Drawing.Image]$img, [int]$w, [int]$h)
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($img, 0, 0, $w, $h)
    $g.Dispose()
    return $bmp
}

# legacy 图标尺寸 (dp -> px at 1x..4x)
$densities = @(
    @{ name = "mdpi";    scale = 1.0 },
    @{ name = "hdpi";    scale = 1.5 },
    @{ name = "xhdpi";   scale = 2.0 },
    @{ name = "xxhdpi";  scale = 3.0 },
    @{ name = "xxxhdpi"; scale = 4.0 }
)

foreach ($d in $densities) {
    $dir = "$resDir\mipmap-$($d.name)"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null

    # legacy launcher icon: 48dp
    $lw = [int][math]::Round(48 * $d.scale)
    $bmp = Resize-Image $src $lw $lw
    $bmp.Save("$dir\ic_launcher.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()

    # adaptive foreground: canvas 108dp, artwork at 80%
    $cw = [int][math]::Round(108 * $d.scale)
    $iw = [int][math]::Round($cw * 0.66)
    $off = [int][math]::Round(($cw - $iw) / 2)
    $canvas = New-Object System.Drawing.Bitmap($cw, $cw)
    $g = [System.Drawing.Graphics]::FromImage($canvas)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($src, $off, $off, $iw, $iw)
    $g.Dispose()
    $canvas.Save("$dir\ic_launcher_foreground.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $canvas.Dispose()

    Write-Host ("  {0,-8} launcher {1}x{1}  foreground {2}x{2} (art {3})" -f $d.name, $lw, $cw, $iw)
}

# adaptive icon xml
$anydpi = "$resDir\mipmap-anydpi-v26"
New-Item -ItemType Directory -Force -Path $anydpi | Out-Null
$xml = @'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@android:color/white" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
'@
[System.IO.File]::WriteAllText("$anydpi\ic_launcher.xml", $xml, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  anydpi-v26 ic_launcher.xml"

$src.Dispose()
Write-Host ""
Get-ChildItem $resDir -Recurse -File | Sort-Object FullName | ForEach-Object {
    Write-Host ("  {0}  {1} bytes" -f $_.FullName.Substring($resDir.Length + 1), $_.Length)
}
