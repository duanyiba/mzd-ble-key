# Regenerates AppIcon PNGs from the original SVG using Windows System.Drawing.
# No external package, network access, font or pre-existing brand artwork needed.
param([string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
[xml]$iconSvg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'AppIcon.svg') -Raw
$assetRoot = Join-Path $ProjectRoot 'VehicleBLE/Assets.xcassets'
$iconDirectory = Join-Path $assetRoot 'AppIcon.appiconset'
New-Item -ItemType Directory -Path $iconDirectory -Force | Out-Null

function Convert-IconNumber([string]$Value) {
    return [float]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture)
}

function Draw-Icon([int]$Pixels, [string]$Destination) {
    # Render at four times the destination resolution, then downsample.
    $renderSize = [Math]::Min(4096, $Pixels * 4)
    $canvas = New-Object System.Drawing.Bitmap($renderSize, $renderSize, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [System.Drawing.Graphics]::FromImage($canvas)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.Clear([System.Drawing.ColorTranslator]::FromHtml('#102A3A'))
    $graphics.ScaleTransform($renderSize / 1024.0, $renderSize / 1024.0)
    foreach ($element in $iconSvg.DocumentElement.ChildNodes) {
        if ($element.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        $brush = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml($element.GetAttribute('fill')))
        try {
            switch ($element.LocalName) {
                'rect' {
                    $graphics.FillRectangle($brush, (Convert-IconNumber $element.x), (Convert-IconNumber $element.y), (Convert-IconNumber $element.width), (Convert-IconNumber $element.height))
                }
                'circle' {
                    $radius = Convert-IconNumber $element.r
                    $graphics.FillEllipse($brush, ((Convert-IconNumber $element.cx) - $radius), ((Convert-IconNumber $element.cy) - $radius), (2 * $radius), (2 * $radius))
                }
                'path' {
                    # This source uses absolute M/L/C/Z commands only.
                    $tokens = [regex]::Matches($element.d, '[MLCZ]|-?\d+(?:\.\d+)?') | ForEach-Object { $_.Value }
                    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
                    $index = 0
                    [float]$currentX = 0
                    [float]$currentY = 0
                    try {
                        while ($index -lt $tokens.Count) {
                            $command = $tokens[$index++]
                            switch ($command) {
                                'M' {
                                    $currentX = Convert-IconNumber $tokens[$index++]
                                    $currentY = Convert-IconNumber $tokens[$index++]
                                    $path.StartFigure()
                                }
                                'L' {
                                    $nextX = Convert-IconNumber $tokens[$index++]
                                    $nextY = Convert-IconNumber $tokens[$index++]
                                    $path.AddLine($currentX, $currentY, $nextX, $nextY)
                                    $currentX = $nextX; $currentY = $nextY
                                }
                                'C' {
                                    $firstX = Convert-IconNumber $tokens[$index++]
                                    $firstY = Convert-IconNumber $tokens[$index++]
                                    $secondX = Convert-IconNumber $tokens[$index++]
                                    $secondY = Convert-IconNumber $tokens[$index++]
                                    $nextX = Convert-IconNumber $tokens[$index++]
                                    $nextY = Convert-IconNumber $tokens[$index++]
                                    $path.AddBezier($currentX, $currentY, $firstX, $firstY, $secondX, $secondY, $nextX, $nextY)
                                    $currentX = $nextX; $currentY = $nextY
                                }
                                'Z' { $path.CloseFigure() }
                                default { throw "Unsupported SVG path command: $command" }
                            }
                        }
                        $graphics.FillPath($brush, $path)
                    } finally { $path.Dispose() }
                }
                default { throw "Unsupported SVG element: $($element.LocalName)" }
            }
        } finally { $brush.Dispose() }
    }
    $graphics.Dispose()
    $output = New-Object System.Drawing.Bitmap($Pixels, $Pixels, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $outputGraphics = [System.Drawing.Graphics]::FromImage($output)
    try {
        $outputGraphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $outputGraphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $outputGraphics.DrawImage($canvas, 0, 0, $Pixels, $Pixels)
        $output.Save($Destination, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $outputGraphics.Dispose(); $output.Dispose(); $canvas.Dispose()
    }
}

$images = @()
foreach ($pointSize in @(20, 29, 40, 60)) {
    foreach ($scale in @(2, 3)) {
        $pixels = $pointSize * $scale
        $file = "Icon-$pointSize`x$pointSize@$($scale)x.png"
        Draw-Icon $pixels (Join-Path $iconDirectory $file)
        $images += @{ idiom = 'iphone'; size = "$pointSize`x$pointSize"; scale = "$($scale)x"; filename = $file }
    }
}
Draw-Icon 1024 (Join-Path $iconDirectory 'Icon-1024.png')
$images += @{ idiom = 'ios-marketing'; size = '1024x1024'; scale = '1x'; filename = 'Icon-1024.png' }
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $iconDirectory 'Contents.json'), ((@{ images = $images; info = @{ version = 1; author = 'xcode' } } | ConvertTo-Json -Depth 5) + "`n"), $utf8)
[IO.File]::WriteAllText((Join-Path $assetRoot 'Contents.json'), ((@{ info = @{ version = 1; author = 'xcode' } } | ConvertTo-Json -Depth 3) + "`n"), $utf8)
Write-Output "Generated 9 opaque RGB AppIcon PNGs from scripts/AppIcon.svg."
