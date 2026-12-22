<#
.SYNOPSIS
    Draws MKV Track Trimmer's icon: a white film strip with three tracks, one cut out, on a solid moss tile.

.DESCRIPTION
    Writes assets\MKV-Track-Trimmer.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size so
    small ones stay sharp) and assets\MKV-Track-Trimmer.png (256 pixels, for the README and About box). The tile
    fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are plain 32-bit
    bitmaps (the taskbar can show small PNG entries blank or faint); 256 px is PNG.
    The colour is read from $script:AccentColour in src\MKV-Track-Trimmer.ps1 unless -Colour is given.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $text = [IO.File]::ReadAllText((Join-Path $root 'src\MKV-Track-Trimmer.ps1'))
    if ($text -match "AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'") { $Colour = $Matches[1] } else { $Colour = '#6B8E23' }
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 34), [Math]::Min(255, $base.G + 30), [Math]::Min(255, $base.B + 18))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.66), [int]($base.G * 0.66), [int]($base.B * 0.66))
    $dark = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.40), [int]($base.G * 0.40), [int]($base.B * 0.40))

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $s * 0.14 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # A white film strip across the middle, with sprocket holes along its top and bottom edges.
    $m = $s * $(if ($Size -le 24) { 0.08 } else { 0.12 })
    $sy = $s * 0.16; $sh = $s * 0.68
    $white = [Drawing.Brushes]::White
    $g.FillPath($white, (New-RoundRect $m $sy ($s - 2 * $m) $sh ([Math]::Max(1, $s * 0.05))))
    $holeBrush = New-Object Drawing.SolidBrush $dark
    $holes = if ($Size -le 20) { 3 } elseif ($Size -le 40) { 4 } else { 6 }
    $hw = ($s - 2 * $m) / ($holes * 2); $hh = $sh * 0.11
    for ($i = 0; $i -lt $holes; $i++) {
        $hx = $m + $hw * (2 * $i + 0.5)
        $g.FillRectangle($holeBrush, $hx, $sy + $sh * 0.06, $hw, $hh)
        $g.FillRectangle($holeBrush, $hx, $sy + $sh * 0.83, $hw, $hh)
    }
    # Inside the strip: three tracks. Two kept (moss), one being cut out (dashed and crossed).
    $tx = $m + $s * 0.06; $tw = $s - 2 * $m - $s * 0.12
    $th = [Math]::Max(1.6, $sh * 0.13)
    $rows = @(($sy + $sh * 0.27), ($sy + $sh * 0.45), ($sy + $sh * 0.63))
    $keep = New-Object Drawing.SolidBrush $base
    $g.FillPath($keep, (New-RoundRect $tx $rows[0] $tw $th ($th / 2)))
    $g.FillPath($keep, (New-RoundRect $tx $rows[1] ($tw * 0.78) $th ($th / 2)))
    $cut = [Drawing.Color]::FromArgb(255, 200, 62, 48)
    if ($Size -ge 32) {
        $pen = New-Object Drawing.Pen $cut, ([single]$th)
        $pen.DashPattern = [single[]]@(1.6, 1.0)
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        $g.DrawLine($pen, $tx + $th / 2, $rows[2] + $th / 2, $tx + $tw * 0.62, $rows[2] + $th / 2)
        # Scissors-like cross where the track is cut.
        $cx = $tx + $tw * 0.82; $cy = $rows[2] + $th / 2; $cr = $th * 1.15
        $xp = New-Object Drawing.Pen $cut, ([single]([Math]::Max(1.5, $th * 0.55)))
        $xp.StartCap = 'Round'; $xp.EndCap = 'Round'
        $g.DrawLine($xp, $cx - $cr, $cy - $cr, $cx + $cr, $cy + $cr)
        $g.DrawLine($xp, $cx - $cr, $cy + $cr, $cx + $cr, $cy - $cr)
    } else {
        $g.FillRectangle((New-Object Drawing.SolidBrush $cut), $tx, $rows[2], $tw * 0.5, $th)
    }
    $g.Dispose()
    return $bmp
}
function ConvertTo-IconDib([Drawing.Bitmap]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.Width
    $rect = New-Object Drawing.Rectangle 0, 0, $size, $size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    for ($y = 0; $y -lt $size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([Math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $img.Save((Join-Path $OutDir 'MKV-Track-Trimmer.png'), [Drawing.Imaging.ImageFormat]::Png)
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
    } else { $bytes = ConvertTo-IconDib $img }
    $img.Dispose()
    , $bytes
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write($e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'MKV-Track-Trimmer.ico'), $out.ToArray())
Write-Output "MKV-Track-Trimmer.ico ($($sizes -join ', ') px) and MKV-Track-Trimmer.png in $OutDir, colour $Colour"
