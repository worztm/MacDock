# build.ps1 - compiles src\*.cs into MacDock.exe using the C# compiler built into Windows (.NET Framework 4).
#
#   powershell -ExecutionPolicy Bypass -File "C:\Users\masud\Documents\MacDock\build.ps1"
#
# If MacDock.exe is running it is closed first, so it can be replaced.

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$fw   = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
if (-not (Test-Path (Join-Path $fw 'csc.exe'))) { $fw = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319' }
$csc  = Join-Path $fw 'csc.exe'
$exe  = Join-Path $root 'MacDock.exe'
$icon = Join-Path $root 'src\MacDock.ico'

# App icon: a small dock with a magnified tile, drawn with WPF and saved as a multi-size .ico
function New-DockIcon([string]$Path) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $C = [System.Windows.Media.Color]
    function New-IconRect($x, $y, $w, $h) { New-Object System.Windows.Rect ($x * $s), ($y * $s), ($w * $s), ($h * $s) }
    $images = foreach ($px in 256, 48, 32, 16) {
        $s  = $px / 256.0
        $dv = New-Object System.Windows.Media.DrawingVisual
        $dc = $dv.RenderOpen()
        $bg = New-Object System.Windows.Media.LinearGradientBrush ($C::FromRgb(0x2F, 0x6B, 0xFF)), ($C::FromRgb(0x0B, 0x16, 0x4A)), 90
        $dc.DrawRoundedRectangle($bg, $null, (New-IconRect 8 8 240 240), (56 * $s), (56 * $s))
        $glass = New-Object System.Windows.Media.SolidColorBrush ($C::FromArgb(0x70, 0x10, 0x12, 0x20))
        $edge  = New-Object System.Windows.Media.Pen ((New-Object System.Windows.Media.SolidColorBrush ($C::FromArgb(0x60, 0xFF, 0xFF, 0xFF)))), ([Math]::Max(1, 3 * $s))
        $dc.DrawRoundedRectangle($glass, $edge, (New-IconRect 26 150 204 70), (24 * $s), (24 * $s))
        $tile = New-Object System.Windows.Media.SolidColorBrush ($C::FromRgb(0xF4, 0xF4, 0xF7))
        $dc.DrawRoundedRectangle($tile, $null, (New-IconRect 40 162 46 46), (11 * $s), (11 * $s))
        $dc.DrawRoundedRectangle($tile, $null, (New-IconRect 98 116 64 64), (15 * $s), (15 * $s))
        $dc.DrawRoundedRectangle($tile, $null, (New-IconRect 172 162 46 46), (11 * $s), (11 * $s))
        $dc.DrawEllipse((New-Object System.Windows.Media.SolidColorBrush ($C::FromRgb(0xFF, 0x9F, 0x0A))), $null, (New-Object System.Windows.Point (63 * $s), (185 * $s)), (11 * $s), (11 * $s))
        $dc.DrawEllipse((New-Object System.Windows.Media.SolidColorBrush ($C::FromRgb(0x0A, 0x84, 0xFF))), $null, (New-Object System.Windows.Point (130 * $s), (148 * $s)), (16 * $s), (16 * $s))
        $dc.DrawEllipse((New-Object System.Windows.Media.SolidColorBrush ($C::FromRgb(0x30, 0xD1, 0x58))), $null, (New-Object System.Windows.Point (195 * $s), (185 * $s)), (11 * $s), (11 * $s))
        $dc.DrawRoundedRectangle((New-Object System.Windows.Media.SolidColorBrush ($C::FromRgb(0x4C, 0xC2, 0xFF))), $null, (New-IconRect 118 206 24 6), (3 * $s), (3 * $s))
        $dc.Close()
        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $px, $px, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($dv)
        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $ms = New-Object System.IO.MemoryStream
        $enc.Save($ms)
        [pscustomobject]@{ Size = $px; Bytes = $ms.ToArray() }
    }
    $out = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter $out
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$images.Count)
    $offset = 6 + 16 * $images.Count
    foreach ($img in $images) {
        $dim = if ($img.Size -ge 256) { 0 } else { $img.Size }
        $w.Write([byte]$dim); $w.Write([byte]$dim); $w.Write([byte]0); $w.Write([byte]0)
        $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$img.Bytes.Length); $w.Write([uint32]$offset)
        $offset += $img.Bytes.Length
    }
    foreach ($img in $images) { $w.Write($img.Bytes) }
    $w.Flush()
    [System.IO.File]::WriteAllBytes($Path, $out.ToArray())
}

if (-not (Test-Path $icon)) { New-DockIcon $icon; "Created $icon" }

# Close a running copy so the exe can be replaced
$running = Get-Process -Name MacDock -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }
if ($running) {
    Start-Process -FilePath $exe -ArgumentList '--quit' -Wait
    $running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
}

$cscArgs = @(
    '/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
    "/out:$exe", "/win32icon:$icon",
    "/r:$fw\WPF\PresentationFramework.dll", "/r:$fw\WPF\PresentationCore.dll",
    "/r:$fw\WPF\WindowsBase.dll", "/r:$fw\System.Xaml.dll",
    (Join-Path $root 'src\*.cs')
)
$output = & $csc @cscArgs 2>&1
if ($LASTEXITCODE -ne 0) {
    $output | Where-Object { $_ -match 'error' } | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    throw "Build failed."
}
"Built $exe"
