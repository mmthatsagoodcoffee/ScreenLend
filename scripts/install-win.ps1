#Requires -Version 5.1
<#
.SYNOPSIS
  Install ChromaBridge Windows receiver (chromabridge-win.exe + portable mpv) and optional Console Session Task.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\install-win.ps1 -MacHost 192.168.1.20
#>
param(
    [string]$InstallDir = 'C:\ProgramData\ChromaBridge',
    [string]$MacHost = '',
    [string]$Decoder = 'auto',
    [string]$ReleaseUrl = 'https://github.com/xx2689/chromabridge/releases/latest/download/ChromaBridge-windows-amd64.exe',
    [string]$LocalExe = '',
    [string]$TaskName = 'ChromaBridge Receiver',
    [string]$TaskUser = '',
    [switch]$SkipTask
)

$ErrorActionPreference = 'Stop'
$mpvDir = Join-Path $InstallDir 'mpv'
New-Item -ItemType Directory -Force -Path $mpvDir | Out-Null

# 1. Install chromabridge-win.exe
$destExe = Join-Path $InstallDir 'chromabridge-win.exe'
if ($LocalExe -and (Test-Path $LocalExe)) {
    Copy-Item -Path $LocalExe -Destination $destExe -Force
    Write-Host "[1/3] Copied local receiver binary -> $destExe"
} else {
    Write-Host "[1/3] Downloading chromabridge-win.exe from $ReleaseUrl ..."
    curl.exe -L -sS --fail -o $destExe $ReleaseUrl
}

# 2. Install portable mpv (D3D11 + libplacebo + Intel QSV / NVDEC 4:4:4 engine)
$mpvExe = Join-Path $mpvDir 'mpv.exe'
if (-not (Test-Path $mpvExe)) {
    Write-Host "[2/3] Fetching latest portable mpv-x86_64..."
    $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest' -Headers @{'User-Agent'='ChromaBridge-Installer'}
    $asset = $rel.assets | Where-Object { $_.name -match '^mpv-x86_64-\d+.*\.7z$' -and $_.name -notmatch 'v3' } | Select-Object -First 1
    if (-not $asset) {
        $asset = $rel.assets | Where-Object { $_.name -match '^mpv-x86_64-.*\.7z$' } | Select-Object -First 1
    }
    if (-not $asset) { throw "Could not locate mpv-x86_64 .7z asset from GitHub." }
    $archive = Join-Path $InstallDir 'mpv.7z'
    curl.exe -L -sS --fail -o $archive $asset.browser_download_url
    tar.exe -xf $archive -C $mpvDir
    Remove-Item -Force $archive -ErrorAction SilentlyContinue
    if (-not (Test-Path $mpvExe)) { throw "mpv.exe not found after extracting $($asset.name)." }
    Write-Host "      Installed portable mpv -> $mpvExe"
} else {
    Write-Host "[2/3] Portable mpv already present -> $mpvExe"
}

# 3. Persist host / decoder configuration
if ($MacHost) {
    Set-Content -Path (Join-Path $InstallDir 'host.txt') -Value $MacHost -NoNewline
}
if ($Decoder -and $Decoder -ne 'auto') {
    Set-Content -Path (Join-Path $InstallDir 'decoder.txt') -Value $Decoder -NoNewline
}

# 4. Register interactive Session 1 Scheduled Task (allows headless SSH remote start from Mac)
if (-not $SkipTask) {
    $user = if ($TaskUser) { $TaskUser } else { $env:USERNAME }
    Write-Host "[3/3] Registering interactive Scheduled Task '$TaskName' for user '$user'..."
    $action = New-ScheduledTaskAction -Execute $destExe -WorkingDirectory $InstallDir
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 365) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null
} else {
    Write-Host "[3/3] Skipped Scheduled Task registration."
}

Write-Host ""
Write-Host "ChromaBridge Windows receiver installed successfully at $InstallDir"
Write-Host "Manual start: $destExe --host <MAC_LAN_IP>"
