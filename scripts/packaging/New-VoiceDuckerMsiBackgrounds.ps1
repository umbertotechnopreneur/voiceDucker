# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$directory = Get-Item -LiteralPath $OutputDirectory -Force
if (!$directory.PSIsContainer -or $directory.LinkType) { throw 'Expected a local MSI staging directory.' }
$banner = [Drawing.Bitmap]::FromFile((Join-Path $PSScriptRoot 'VoiceDuckerMsiBanner.bmp'))
try {
    foreach ($page in @('Ready', 'Missing', 'Progress', 'Installed', 'Maintenance', 'Confirm')) {
        $path = Join-Path $directory.FullName "VoiceDucker$page.bmp"
        if (Test-Path -LiteralPath $path) { throw "Background already exists: $path" }
        $image = [Drawing.Bitmap]::new(1480, 920, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
        try {
            $graphics = [Drawing.Graphics]::FromImage($image)
            try {
                $graphics.Clear([Drawing.Color]::White)
                $graphics.DrawImageUnscaled($banner, 0, 0)
                if ($page -eq 'Missing') {
                    $brush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(222, 239, 255))
                    try { $graphics.FillRectangle($brush, 72, 352, 1336, 260) } finally { $brush.Dispose() }
                }
                if ($page -eq 'Maintenance') {
                    $repair = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(223, 240, 255))
                    $remove = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255, 232, 231))
                    try {
                        $graphics.FillRectangle($repair, 72, 352, 640, 325)
                        $graphics.FillRectangle($remove, 768, 352, 640, 325)
                        $iconFont = [Drawing.Font]::new('Segoe MDL2 Assets', 64, [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)
                        $repairInk = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(20, 47, 80))
                        $removeInk = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(132, 35, 34))
                        try {
                            $graphics.DrawString([string][char]0xE90F, $iconFont, $repairInk, 90, 385)
                            $graphics.DrawString([string][char]0xE74D, $iconFont, $removeInk, 786, 385)
                        } finally { $iconFont.Dispose(); $repairInk.Dispose(); $removeInk.Dispose() }
                    } finally { $repair.Dispose(); $remove.Dispose() }
                }
                # Native MSI hyperlinks use the standard button-face background.
                # A full footer avoids an isolated gray rectangle behind the link.
                $footer = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(240, 240, 240))
                $divider = [Drawing.Pen]::new([Drawing.Color]::FromArgb(208, 208, 208), 2)
                try {
                    $graphics.FillRectangle($footer, 0, 760, 1480, 160)
                    $graphics.DrawLine($divider, 0, 760, 1480, 760)
                } finally { $footer.Dispose(); $divider.Dispose() }
            } finally { $graphics.Dispose() }
            $image.Save($path, [Drawing.Imaging.ImageFormat]::Bmp)
        } finally { $image.Dispose() }
    }
} finally { $banner.Dispose() }
