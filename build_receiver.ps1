$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$javaSrc = Join-Path $projectRoot "android\Cm01H264Receiver.java"
$buildDir = Join-Path $projectRoot "android\build"
$binDir = Join-Path $projectRoot "bin"
$outJar = Join-Path $binDir "cm01_h264.jar"

$sdkRoot = if ($env:ANDROID_HOME) {
    $env:ANDROID_HOME
} elseif ($env:ANDROID_SDK_ROOT) {
    $env:ANDROID_SDK_ROOT
} else {
    Join-Path $env:LOCALAPPDATA "Android\Sdk"
}

$androidJar = Get-ChildItem -Path (Join-Path $sdkRoot "platforms\android-*\android.jar") -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
$d8 = Get-ChildItem -Path (Join-Path $sdkRoot "build-tools\*\d8.bat") -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName

if (-not $androidJar -or -not (Test-Path $androidJar)) {
    throw "android.jar not found under $sdkRoot\platforms (set ANDROID_HOME or install Android SDK platform)"
}
if (-not $d8 -or -not (Test-Path $d8)) {
    throw "d8.bat not found under $sdkRoot\build-tools (set ANDROID_HOME or install Android SDK build-tools)"
}

New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
New-Item -ItemType Directory -Force -Path $binDir | Out-Null

Get-ChildItem $buildDir -Filter "*.class" -ErrorAction SilentlyContinue | Remove-Item -Force

Write-Host "Compiling Cm01H264Receiver.java..."
& javac -source 8 -target 8 -cp $androidJar -d $buildDir $javaSrc
if ($LASTEXITCODE -ne 0) {
    throw "javac failed with exit code $LASTEXITCODE"
}

$classFiles = @(Get-ChildItem $buildDir -Filter "*.class" | Select-Object -ExpandProperty Name)
Write-Host "Dexing to $outJar..."
Push-Location $buildDir
try {
    & $d8 --min-api 30 --output $outJar @classFiles
    if ($LASTEXITCODE -ne 0) {
        throw "d8 failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Get-Item $outJar | Select-Object FullName,Length,LastWriteTime
Write-Host "Build complete."
