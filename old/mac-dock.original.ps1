# mac-dock.ps1 - Mac-style dock for your pinned taskbar apps.
# Hover over icons to magnify them, click to bounce and launch. Press Esc to close.
# Run: powershell -STA -ExecutionPolicy Bypass -File "C:\Users\masud\Documents\mac-dock.ps1"

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

$pinDir   = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
$slotW    = 64      # width of each app slot (DIPs)
$slotH    = 72      # height of the dock bar
$iconSize = 48      # resting icon size
$maxScale = 1.75    # magnification of the hovered icon
$bounceH  = -18     # how high a clicked icon jumps

# ---- Load pinned apps and their icons ----
$apps = @()
foreach ($lnk in Get-ChildItem -Path $pinDir -Filter *.lnk -ErrorAction SilentlyContinue) {
    try {
        $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($lnk.FullName)
        $ms = New-Object System.IO.MemoryStream
        $icon.ToBitmap().Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $ms.Position = 0
        $src = New-Object System.Windows.Media.Imaging.BitmapImage
        $src.BeginInit()
        $src.StreamSource = $ms
        $src.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $src.EndInit()
        $src.Freeze()
        $apps += [pscustomobject]@{ Name = $lnk.BaseName; Path = $lnk.FullName; Source = $src }
    } catch {
        Write-Warning "Skipped $($lnk.Name): $_"
    }
}
if ($apps.Count -eq 0) { Write-Warning "No pinned apps found in $pinDir"; return }

# One entry per icon: its scale transform, bounce transform and launch path
$tiles = New-Object System.Collections.ArrayList

# Magnify the hovered icon most, its neighbours less. -1 resets all icons.
function Set-Magnify([int]$hovered) {
    for ($j = 0; $j -lt $tiles.Count; $j++) {
        $s = 1.0
        if ($hovered -ge 0) {
            $d = [math]::Abs($j - $hovered)
            $s = 1 + ($maxScale - 1) * [math]::Max(0, 1 - $d / 2.0)
        }
        $tiles[$j].Scale.ScaleX = $s
        $tiles[$j].Scale.ScaleY = $s
    }
}

# Bounce the icon a few times, then start the app
function Start-Launch($tile) {
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
    $anim.From = 0
    $anim.To = $bounceH
    $anim.Duration = New-Object System.Windows.Duration -ArgumentList ([TimeSpan]::FromMilliseconds(250))
    $anim.AutoReverse = $true
    $anim.RepeatBehavior = New-Object System.Windows.Media.Animation.RepeatBehavior -ArgumentList 2
    $anim.Add_Completed({ Start-Process -FilePath $tile.Path }.GetNewClosure())
    $tile.Bounce.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $anim)
}

# ---- Window ----
$win = New-Object System.Windows.Window
$win.WindowStyle = 'None'
$win.AllowsTransparency = $true
$win.Background = [System.Windows.Media.Brushes]::Transparent
$win.Topmost = $true
$win.ShowInTaskbar = $false
$win.ResizeMode = 'NoResize'
$win.Width  = $apps.Count * $slotW + 24
$win.Height = $slotH + 40

$outer = New-Object System.Windows.Controls.Grid
$dock = New-Object System.Windows.Controls.Border
$dock.CornerRadius = New-Object System.Windows.CornerRadius -ArgumentList 18
$dock.Background = New-Object System.Windows.Media.SolidColorBrush -ArgumentList ([System.Windows.Media.Color]::FromArgb(120, 30, 30, 30))
$dock.BorderBrush = New-Object System.Windows.Media.SolidColorBrush -ArgumentList ([System.Windows.Media.Color]::FromArgb(70, 255, 255, 255))
$dock.BorderThickness = New-Object System.Windows.Thickness -ArgumentList 1
$dock.Padding = New-Object System.Windows.Thickness -ArgumentList 8, 0, 8, 4
$dock.VerticalAlignment = 'Bottom'
$dock.HorizontalAlignment = 'Center'
$panel = New-Object System.Windows.Controls.StackPanel
$panel.Orientation = 'Horizontal'
$dock.Child = $panel
$outer.Children.Add($dock) | Out-Null
$win.Content = $outer

$panel.Add_MouseLeave({ Set-Magnify (-1) })

for ($i = 0; $i -lt $apps.Count; $i++) {
    $app = $apps[$i]

    $slot = New-Object System.Windows.Controls.Border
    $slot.Width = $slotW
    $slot.Height = $slotH
    $slot.Background = [System.Windows.Media.Brushes]::Transparent   # makes the whole slot clickable
    $slot.ToolTip = $app.Name

    $img = New-Object System.Windows.Controls.Image
    $img.Source = $app.Source
    $img.Width = $iconSize
    $img.Height = $iconSize
    $img.VerticalAlignment = 'Bottom'
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)

    $scale  = New-Object System.Windows.Media.ScaleTransform -ArgumentList 1, 1
    $bounce = New-Object System.Windows.Media.TranslateTransform -ArgumentList 0, 0
    $group  = New-Object System.Windows.Media.TransformGroup
    $group.Children.Add($scale) | Out-Null
    $group.Children.Add($bounce) | Out-Null
    $img.RenderTransformOrigin = New-Object System.Windows.Point -ArgumentList 0.5, 1
    $img.RenderTransform = $group

    $slot.Child = $img
    $panel.Children.Add($slot) | Out-Null
    [void]$tiles.Add([pscustomobject]@{ Scale = $scale; Bounce = $bounce; Path = $app.Path })

    $idx = $i
    $slot.Add_MouseEnter({ Set-Magnify $idx }.GetNewClosure())
    $slot.Add_MouseLeftButtonUp({ Start-Launch $tiles[$idx] }.GetNewClosure())
}

$win.Add_KeyDown({ if ($_.Key -eq 'Escape') { $win.Close() } })

# Sit centred just above the taskbar
$area = [System.Windows.SystemParameters]::WorkArea
$win.Left = $area.Left + ($area.Width - $win.Width) / 2
$win.Top  = $area.Bottom - $win.Height - 2

$wpfApp = New-Object System.Windows.Application
$wpfApp.Run($win) | Out-Null
