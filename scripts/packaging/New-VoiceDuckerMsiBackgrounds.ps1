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
                    } finally { $repair.Dispose(); $remove.Dispose() }
                }
            } finally { $graphics.Dispose() }
            $image.Save($path, [Drawing.Imaging.ImageFormat]::Bmp)
        } finally { $image.Dispose() }
    }
} finally { $banner.Dispose() }
