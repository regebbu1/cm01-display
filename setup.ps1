$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$binDir = Join-Path $root "bin"
$jarPath = Join-Path $binDir "cm01_h264.jar"
$jarUrl = "https://github.com/regebbu1/cm01-display/releases/download/v1.0.0/cm01_h264.jar"

function Refresh-Path {
    $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$machine;$user"
}

function Has-Cmd([string]$name) {
    return $null -ne (Get-Command $name -ErrorAction SilentlyContinue)
}

function Install-WithWinget([string]$label, [string]$cmdName, [string]$wingetId) {
    if (Has-Cmd $cmdName) {
        Write-Host "[OK] $label already installed ($cmdName)" -ForegroundColor Green
        return $true
    }
    if (-not (Has-Cmd "winget")) {
        Write-Host "[MISSING] $label not found. winget is unavailable, please install manually." -ForegroundColor Yellow
        return $false
    }
    Write-Host "[INSTALL] Installing $label ($wingetId)..." -ForegroundColor Cyan
    & winget install -e --id $wingetId --accept-package-agreements --accept-source-agreements
    Refresh-Path
    if (Has-Cmd $cmdName) {
        Write-Host "[OK] $label installed." -ForegroundColor Green
        return $true
    }
    Write-Host "[WARN] $label installed, but not found on PATH yet. Reopen this window or restart Windows." -ForegroundColor Yellow
    return $false
}

Write-Host "=== cm01-display Setup ===" -ForegroundColor Cyan
Write-Host ""

$okPy = Install-WithWinget "Python 3.12" "python" "Python.Python.3.12"
$okFf = Install-WithWinget "FFmpeg" "ffmpeg" "Gyan.FFmpeg"
$okAdb = Install-WithWinget "ADB (Platform-Tools)" "adb" "Google.PlatformTools"

# Ensure bin/cm01_h264.jar exists
if (Test-Path $jarPath) {
    Write-Host "[OK] bin\cm01_h264.jar found." -ForegroundColor Green
} else {
    Write-Host "[DOWNLOAD] Downloading cm01_h264.jar from GitHub Releases..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $binDir | Out-Null
    try {
        Invoke-WebRequest -Uri $jarUrl -OutFile $jarPath -UseBasicParsing
        Write-Host "[OK] Saved bin\cm01_h264.jar" -ForegroundColor Green
    } catch {
        Write-Host "[ERROR] Failed to download cm01_h264.jar: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "        Download manually from https://github.com/regebbu1/cm01-display/releases/tag/v1.0.0" -ForegroundColor Yellow
    }
}

Write-Host ""
$vdd = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like "*Virtual Display Driver*" }
$okVdd = $null -ne $vdd
if ($okVdd) {
    Write-Host "[OK] Virtual Display Driver found." -ForegroundColor Green
} else {
    Write-Host "[MISSING] Virtual Display Driver not found." -ForegroundColor Yellow
    Write-Host "          Install from https://github.com/VirtualDrivers/Virtual-Display-Driver (2240x1080 @ 60Hz)." -ForegroundColor Yellow
}

Write-Host ""
if ($okAdb) {
    Write-Host "Checking connected ADB devices..." -ForegroundColor Cyan
    & adb devices
}

Write-Host ""
if ($okPy -and $okFf -and $okAdb -and $okVdd -and (Test-Path $jarPath)) {
    Write-Host "Setup complete! Double-click Start-CM01-Display.vbs to start." -ForegroundColor Green
    Write-Host "설치 완료! Start-CM01-Display.vbs 를 더블클릭해 실행하세요." -ForegroundColor Green
} else {
    Write-Host "Setup finished with warnings. Restart Windows if a newly installed tool is not on PATH yet, then run setup.bat again." -ForegroundColor Yellow
    Write-Host "일부 항목이 아직 PATH에 반영되지 않았을 수 있습니다. PC 재부팅 후 setup.bat을 다시 실행하거나 수동으로 설치하세요." -ForegroundColor Yellow
}
