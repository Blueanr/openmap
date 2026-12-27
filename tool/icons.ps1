# Rebuild the launcher icons from the same Z-shaped route used by BrandIcon.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
function Write-ZetuIcon([string] $Path, [int] $Size) {
    $file = [System.IO.Path]::GetFullPath($Path)
    $image = [System.Drawing.Bitmap]::new($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($image)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.ScaleTransform($Size / 100.0, $Size / 100.0)
    $gradient = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
        [System.Drawing.Point]::new(0,0), [System.Drawing.Point]::new(100,100),
        [System.Drawing.ColorTranslator]::FromHtml('#008970'), [System.Drawing.ColorTranslator]::FromHtml('#004438'))
    $g.FillRectangle($gradient, -1, -1, 102, 102)
    $pathShape = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $pathShape.AddLine(27,26,68,26)
    $pathShape.AddBezier(68,26,77,26,78,29,71,36)
    $pathShape.AddLine(71,36,29,64)
    $pathShape.AddBezier(29,64,22,71,23,74,32,74)
    $pathShape.AddLine(32,74,72,74)
    $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::White, 11)
    $g.DrawPath($pen, $pathShape)
    $green = [System.Drawing.SolidBrush]::new([System.Drawing.ColorTranslator]::FromHtml('#B9F68B'))
    $g.FillEllipse($green,16,16,20,20)
    $g.FillPolygon($green,[System.Drawing.Point[]]@(
        [System.Drawing.Point]::new(85,74),[System.Drawing.Point]::new(60,59),
        [System.Drawing.Point]::new(64,74),[System.Drawing.Point]::new(60,89)))
    $image.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    foreach ($item in @($image,$g,$pen,$gradient,$green,$pathShape)) { $item.Dispose() }
}

$icons = Join-Path $PSScriptRoot '../ios/Runner/Assets.xcassets/AppIcon.appiconset'
foreach ($icon in (Get-Content -Raw (Join-Path $icons 'Contents.json') | ConvertFrom-Json).images) {
    $side = [double]($icon.size.Split('x')[0]) * [int]($icon.scale.TrimEnd('x'))
    Write-ZetuIcon (Join-Path $icons $icon.filename) $side
}
foreach ($entry in @{ mdpi=48; hdpi=72; xhdpi=96; xxhdpi=144; xxxhdpi=192 }.GetEnumerator()) {
    Write-ZetuIcon (Join-Path $PSScriptRoot "../android/app/src/main/res/mipmap-$($entry.Key)/ic_launcher.png") $entry.Value
}
$launch = Join-Path $PSScriptRoot '../ios/Runner/Assets.xcassets/LaunchImage.imageset'
Write-ZetuIcon (Join-Path $launch 'LaunchImage.png') 84
Write-ZetuIcon (Join-Path $launch 'LaunchImage@2x.png') 168
Write-ZetuIcon (Join-Path $launch 'LaunchImage@3x.png') 252
