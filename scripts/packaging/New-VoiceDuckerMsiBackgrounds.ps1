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
        # The footer remains native so the hyperlink and buttons use system colors.
        $height = if ($page -eq 'Missing') { 580 } else { 676 }
        $image = [Drawing.Bitmap]::new(1480, $height, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
        try {
            $graphics = [Drawing.Graphics]::FromImage($image)
            try {
                $graphics.Clear([Drawing.Color]::White)
                # Crop equal vertical margins to keep the original logo proportions.
                $graphics.DrawImageUnscaled($banner, 0, -14)
                if ($page -eq 'Missing') {
                    $brush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(222, 239, 255))
                    try { $graphics.FillRectangle($brush, 72, 312, 1336, 260) } finally { $brush.Dispose() }
                }
                if ($page -eq 'Maintenance') {
                    $repair = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(223, 240, 255))
                    $remove = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255, 232, 231))
                    try {
                        $graphics.FillRectangle($repair, 72, 328, 640, 300)
                        $graphics.FillRectangle($remove, 768, 328, 640, 300)
                        $iconFont = [Drawing.Font]::new('Segoe MDL2 Assets', 64, [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)
                        $repairInk = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(20, 47, 80))
                        $removeInk = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(132, 35, 34))
                        try {
                            $graphics.DrawString([string][char]0xE90F, $iconFont, $repairInk, 90, 348)
                            $graphics.DrawString([string][char]0xE74D, $iconFont, $removeInk, 786, 348)
                        } finally { $iconFont.Dispose(); $repairInk.Dispose(); $removeInk.Dispose() }
                    } finally { $repair.Dispose(); $remove.Dispose() }
                }
                # Separate the white artwork from the native footer below.
                $divider = [Drawing.Pen]::new([Drawing.Color]::FromArgb(208, 208, 208), 2)
                try {
                    $graphics.DrawLine($divider, 0, ($height - 2), 1480, ($height - 2))
                } finally { $divider.Dispose() }
            } finally { $graphics.Dispose() }
            $image.Save($path, [Drawing.Imaging.ImageFormat]::Bmp)
        } finally { $image.Dispose() }
    }
} finally { $banner.Dispose() }
