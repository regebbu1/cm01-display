$ErrorActionPreference = "Continue"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Single-instance mutex
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Global\CM01DisplayTrayMutex", [ref]$createdNew)
if (-not $createdNew) {
    exit 0
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
$configPath = Join-Path $projectRoot "config.json"
$jarPath = Join-Path $projectRoot "bin\cm01_h264.jar"
$senderPath = Join-Path $projectRoot "src\stream_h264.py"
$vbsLauncher = Join-Path $projectRoot "Start-CM01-Display.vbs"
$logDir = Join-Path $projectRoot "logs"
$logPath = Join-Path $logDir "cm01_display.log"
$startupLink = Join-Path ([Environment]::GetFolderPath("Startup")) "CM01 Display.lnk"

New-Item -ItemType Directory -Force -Path $logDir | Out-Null

# DPI-independent Win32 display query (C# 5 compatible for PowerShell 5.1)
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class Cm01TrayDisplayEntry {
    public string DeviceName;
    public string DeviceString;
    public int X;
    public int Y;
    public int Width;
    public int Height;
    public int Frequency;
}

public class Cm01TrayDisplayQuery {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields;
        public int dmPositionX, dmPositionY;
        public int dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

    public static Cm01TrayDisplayEntry[] GetActiveDisplays() {
        List<Cm01TrayDisplayEntry> list = new List<Cm01TrayDisplayEntry>();
        DISPLAY_DEVICE d = new DISPLAY_DEVICE();
        d.cb = Marshal.SizeOf(d);
        for (uint i = 0; EnumDisplayDevices(null, i, ref d, 0); i++) {
            if ((d.StateFlags & 1) != 0) {
                DEVMODE dm = new DEVMODE();
                dm.dmSize = (short)Marshal.SizeOf(dm);
                if (EnumDisplaySettings(d.DeviceName, -1, ref dm)) {
                    Cm01TrayDisplayEntry e = new Cm01TrayDisplayEntry();
                    e.DeviceName = d.DeviceName;
                    e.DeviceString = d.DeviceString;
                    e.X = dm.dmPositionX;
                    e.Y = dm.dmPositionY;
                    e.Width = dm.dmPelsWidth;
                    e.Height = dm.dmPelsHeight;
                    e.Frequency = dm.dmDisplayFrequency;
                    list.Add(e);
                }
            }
            d.cb = Marshal.SizeOf(d);
        }
        return list.ToArray();
    }
}
"@

function Write-Log([string]$msg) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $line = "[$ts] $msg"
    try {
        if ((Test-Path $logPath) -and ((Get-Item $logPath).Length -gt 2MB)) {
            Move-Item $logPath "$logPath.old" -Force
        }
        Add-Content -Path $logPath -Value $line -Encoding UTF8
    } catch {}
}

function Load-Config {
    $defaults = [ordered]@{
        fps = 60
        bitrate = "8M"
        bufsize = "500k"
        port = 27189
        capture = "auto"
        adb_path = "adb"
        python_path = "python"
    }
    if (Test-Path $configPath) {
        try {
            $loaded = Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($loaded.fps) { $defaults.fps = [int]$loaded.fps }
            if ($loaded.bitrate) { $defaults.bitrate = [string]$loaded.bitrate }
            if ($loaded.bufsize) { $defaults.bufsize = [string]$loaded.bufsize }
            if ($loaded.port) { $defaults.port = [int]$loaded.port }
            if ($loaded.capture) { $defaults.capture = [string]$loaded.capture }
            if ($loaded.adb_path) { $defaults.adb_path = [string]$loaded.adb_path }
            if ($loaded.python_path) { $defaults.python_path = [string]$loaded.python_path }
        } catch {
            Write-Log "Config load error: $($_.Exception.Message)"
        }
    }
    return $defaults
}

function Save-Config($cfg) {
    try {
        $json = $cfg | ConvertTo-Json -Depth 4
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($configPath, $json + "`r`n", $utf8NoBom)
    } catch {
        Write-Log "Config save error: $($_.Exception.Message)"
    }
}

function New-BadgeIcon([System.Drawing.Color]$accent) {
    $bmp = New-Object System.Drawing.Bitmap(16, 16)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 28, 32, 38))
    $accentBrush = New-Object System.Drawing.SolidBrush($accent)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 210, 215, 220), 1)

    $g.FillRectangle($bgBrush, 1, 2, 14, 10)
    $g.FillRectangle($accentBrush, 3, 4, 10, 6)
    $g.DrawRectangle($pen, 1, 2, 13, 9)
    $g.FillRectangle($accentBrush, 6, 12, 4, 2)
    $g.FillRectangle($accentBrush, 4, 14, 8, 1)

    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon)

    $bgBrush.Dispose()
    $accentBrush.Dispose()
    $pen.Dispose()
    $g.Dispose()
    return $icon
}

function Resolve-AdbPath([string]$adbPath) {
    if (-not $adbPath) { return $null }
    if (Test-Path $adbPath) { return (Resolve-Path $adbPath).Path }
    $cmd = Get-Command $adbPath -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Find-Cm01Serial([string]$adbPath) {
    $out = & $adbPath devices -l 2>&1
    foreach ($line in $out) {
        if ($line -match "^(\S+)\s+device\s+.*product:cm01\b") {
            return $Matches[1]
        }
    }
    return $null
}

function Find-VirtualDisplay {
    $displays = [Cm01TrayDisplayQuery]::GetActiveDisplays()
    for ($i = 0; $i -lt $displays.Length; $i++) {
        $d = $displays[$i]
        if ($d.DeviceString -like "*Virtual Display Driver*") {
            return [PSCustomObject]@{
                DeviceName = $d.DeviceName
                DeviceString = $d.DeviceString
                Index = $i
                X = $d.X
                Y = $d.Y
                Width = $d.Width
                Height = $d.Height
                Frequency = $d.Frequency
            }
        }
    }
    return $null
}

function Start-HiddenProcess([string]$filePath, [string]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $filePath
    $psi.Arguments = $arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.Start() | Out-Null
    return $proc
}

function Attach-LogDrain($proc, [string]$tag) {
    $logFile = $logPath
    Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -MessageData @{ Tag = $tag; Log = $logFile } -Action {
        if ($EventArgs.Data) {
            $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            $line = "[$ts] [$($Event.MessageData.Tag)] $($EventArgs.Data)"
            try { Add-Content -Path $Event.MessageData.Log -Value $line -Encoding UTF8 } catch {}
        }
    } | Out-Null
    Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -MessageData @{ Tag = "$tag-ERR"; Log = $logFile } -Action {
        if ($EventArgs.Data) {
            $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            $line = "[$ts] [$($Event.MessageData.Tag)] $($EventArgs.Data)"
            try { Add-Content -Path $Event.MessageData.Log -Value $line -Encoding UTF8 } catch {}
        }
    } | Out-Null
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()
}

function Unregister-ProcEvents($proc) {
    if (-not $proc) { return }
    Get-EventSubscriber | Where-Object { $_.SourceObject -eq $proc } | Unregister-Event -ErrorAction SilentlyContinue
}

# Global state
$script:cfg = Load-Config
$script:enabled = $true
$script:suspended = $false
$script:rxProc = $null
$script:txProc = $null
$script:activeSerial = $null
$script:currentState = "starting"
$script:resumeAfter = [DateTime]::MinValue

$iconActive = New-BadgeIcon ([System.Drawing.Color]::FromArgb(255, 46, 204, 113))
$iconIdle = New-BadgeIcon ([System.Drawing.Color]::FromArgb(255, 140, 148, 158))
$iconWarn = New-BadgeIcon ([System.Drawing.Color]::FromArgb(255, 241, 196, 15))

$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$notifyIcon.Icon = $iconIdle
$notifyIcon.Text = "CM01 Display"
$notifyIcon.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$itemStatus = New-Object System.Windows.Forms.ToolStripMenuItem("상태: 초기화 중...")
$itemStatus.Enabled = $false
$menu.Items.Add($itemStatus) | Out-Null
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$itemToggle = New-Object System.Windows.Forms.ToolStripMenuItem("일시정지 (TRYX 기본 화면)")
$menu.Items.Add($itemToggle) | Out-Null

$menuFps = New-Object System.Windows.Forms.ToolStripMenuItem("프레임률 (FPS)")
$itemFps60 = New-Object System.Windows.Forms.ToolStripMenuItem("60 fps (부드러움)")
$itemFps30 = New-Object System.Windows.Forms.ToolStripMenuItem("30 fps (전력 절감)")
$menuFps.DropDownItems.Add($itemFps60) | Out-Null
$menuFps.DropDownItems.Add($itemFps30) | Out-Null
$menu.Items.Add($menuFps) | Out-Null

$menuBr = New-Object System.Windows.Forms.ToolStripMenuItem("비트레이트")
$itemBr5 = New-Object System.Windows.Forms.ToolStripMenuItem("5M (저대역)")
$itemBr8 = New-Object System.Windows.Forms.ToolStripMenuItem("8M (권장)")
$itemBr12 = New-Object System.Windows.Forms.ToolStripMenuItem("12M (고화질)")
$menuBr.DropDownItems.Add($itemBr5) | Out-Null
$menuBr.DropDownItems.Add($itemBr8) | Out-Null
$menuBr.DropDownItems.Add($itemBr12) | Out-Null
$menu.Items.Add($menuBr) | Out-Null

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$itemStartup = New-Object System.Windows.Forms.ToolStripMenuItem("Windows 시작 시 자동 실행")
$itemStartup.Checked = (Test-Path $startupLink)
$menu.Items.Add($itemStartup) | Out-Null

$itemLog = New-Object System.Windows.Forms.ToolStripMenuItem("로그 열기")
$menu.Items.Add($itemLog) | Out-Null

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$itemExit = New-Object System.Windows.Forms.ToolStripMenuItem("종료")
$menu.Items.Add($itemExit) | Out-Null

$notifyIcon.ContextMenuStrip = $menu

function Update-MenuUI([string]$statusText, [string]$mode) {
    $itemStatus.Text = "상태: $statusText"
    $itemToggle.Text = if ($script:enabled) { "일시정지 (TRYX 기본 화면)" } else { "스트리밍 시작" }
    $itemFps60.Checked = ($script:cfg.fps -eq 60)
    $itemFps30.Checked = ($script:cfg.fps -eq 30)
    $itemBr5.Checked = ($script:cfg.bitrate -eq "5M")
    $itemBr8.Checked = ($script:cfg.bitrate -eq "8M")
    $itemBr12.Checked = ($script:cfg.bitrate -eq "12M")
    $itemStartup.Checked = (Test-Path $startupLink)

    if ($mode -eq "active") {
        $notifyIcon.Icon = $iconActive
    } elseif ($mode -eq "warn") {
        $notifyIcon.Icon = $iconWarn
    } else {
        $notifyIcon.Icon = $iconIdle
    }
    $tip = "CM01 Display - $statusText"
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $notifyIcon.Text = $tip
}

function Stop-Pipeline([bool]$removeForward = $false) {
    if ($script:txProc) {
        try {
            if (-not $script:txProc.HasExited) {
                $script:txProc.Kill()
                $script:txProc.WaitForExit(1500) | Out-Null
            }
        } catch {}
        Unregister-ProcEvents $script:txProc
        $script:txProc.Dispose()
        $script:txProc = $null
    }
    if ($script:rxProc) {
        try {
            if (-not $script:rxProc.HasExited) {
                $script:rxProc.Kill()
                $script:rxProc.WaitForExit(1500) | Out-Null
            }
        } catch {}
        Unregister-ProcEvents $script:rxProc
        $script:rxProc.Dispose()
        $script:rxProc = $null
    }

    $adbPath = Resolve-AdbPath $script:cfg.adb_path
    $serial = $script:activeSerial
    if ($serial -and $adbPath) {
        try { & $adbPath -s $serial shell "pkill -f Cm01H264Receiver 2>/dev/null || true" | Out-Null } catch {}
        if ($removeForward) {
            try { & $adbPath -s $serial forward --remove "tcp:$($script:cfg.port)" | Out-Null } catch {}
        }
    }
}

function Ensure-RemoteJar([string]$adbPath, [string]$serial) {
    if (-not (Test-Path $jarPath)) {
        Write-Log "ERROR: Missing receiver jar at $jarPath"
        return $false
    }
    $localSize = (Get-Item $jarPath).Length
    $remoteInfo = (& $adbPath -s $serial shell "stat -c %s /data/local/tmp/cm01_h264.jar 2>/dev/null" 2>$null).Trim()
    if ($remoteInfo -ne "$localSize") {
        Write-Log "Pushing cm01_h264.jar ($localSize bytes) to $serial..."
        & $adbPath -s $serial push $jarPath /data/local/tmp/cm01_h264.jar 2>&1 | ForEach-Object { Write-Log $_ }
        if ($LASTEXITCODE -ne 0) {
            return $false
        }
    }
    return $true
}

function Start-Pipeline {
    Stop-Pipeline $false
    $adbPath = Resolve-AdbPath $script:cfg.adb_path
    if (-not $adbPath) {
        Write-Log "ERROR: adb not found: $($script:cfg.adb_path)"
        Update-MenuUI "ADB 경로 오류" "warn"
        return
    }

    $serial = Find-Cm01Serial $adbPath
    if (-not $serial) {
        Update-MenuUI "cm01 기기 대기 중" "warn"
        return
    }

    $disp = Find-VirtualDisplay
    if (-not $disp) {
        Update-MenuUI "가상 모니터 대기 중" "warn"
        return
    }

    $script:activeSerial = $serial
    if (-not (Ensure-RemoteJar $adbPath $serial)) {
        Update-MenuUI "수신기 전송 실패" "warn"
        return
    }

    $port = [int]$script:cfg.port
    & $adbPath -s $serial forward "tcp:$port" "tcp:$port" | Out-Null
    Write-Log ("Starting stream: serial={0} disp={1} idx={2} pos=({3},{4}) size={5}x{6} fps={7} br={8} cap={9}" -f `
        $serial, $disp.DeviceName, $disp.Index, $disp.X, $disp.Y, $disp.Width, $disp.Height, $script:cfg.fps, $script:cfg.bitrate, $script:cfg.capture)

    $rxArgs = "-s $serial shell `"CLASSPATH=/data/local/tmp/cm01_h264.jar app_process / Cm01H264Receiver $port`""
    $script:rxProc = Start-HiddenProcess $adbPath $rxArgs
    Attach-LogDrain $script:rxProc "RX"

    Start-Sleep -Milliseconds 700
    if ($script:rxProc.HasExited) {
        Write-Log "ERROR: Receiver exited immediately (code $($script:rxProc.ExitCode))"
        Update-MenuUI "수신기 시작 실패" "warn"
        Stop-Pipeline $false
        return
    }

    $txArgs = "`"$senderPath`" --port $port --fps $($script:cfg.fps) --bitrate $($script:cfg.bitrate) --bufsize $($script:cfg.bufsize) --capture $($script:cfg.capture) --monitor-idx $($disp.Index) --offset-x $($disp.X) --offset-y $($disp.Y) --capture-w $($disp.Width) --capture-h $($disp.Height)"
    $script:txProc = Start-HiddenProcess $script:cfg.python_path $txArgs
    Attach-LogDrain $script:txProc "TX"

    Update-MenuUI "스트리밍 중 ($($script:cfg.fps)fps / $($script:cfg.bitrate))" "active"
}

function Set-StreamPreset([int]$fps, [string]$bitrate) {
    $script:cfg.fps = $fps
    $script:cfg.bitrate = $bitrate
    Save-Config $script:cfg
    Write-Log "Preset changed: fps=$fps bitrate=$bitrate"
    if ($script:enabled -and -not $script:suspended) {
        Start-Pipeline
    } else {
        Update-MenuUI "일시정지됨 (TRYX 기본 화면)" "idle"
    }
}

function Toggle-Startup {
    if (Test-Path $startupLink) {
        Remove-Item $startupLink -Force -ErrorAction SilentlyContinue
        Write-Log "Removed startup shortcut"
    } else {
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($startupLink)
        $sc.TargetPath = "wscript.exe"
        $sc.Arguments = "`"$vbsLauncher`""
        $sc.WorkingDirectory = $projectRoot
        $sc.Description = "CM01 Display Tray"
        $sc.Save()
        Write-Log "Created startup shortcut: $startupLink"
    }
    $itemStartup.Checked = (Test-Path $startupLink)
}

# Menu event handlers
$itemToggle.Add_Click({
    $script:enabled = -not $script:enabled
    if ($script:enabled) {
        Write-Log "User resumed streaming"
        Start-Pipeline
    } else {
        Write-Log "User paused streaming"
        Stop-Pipeline $false
        Update-MenuUI "일시정지됨 (TRYX 기본 화면)" "idle"
    }
})

$itemFps60.Add_Click({ Set-StreamPreset 60 $script:cfg.bitrate })
$itemFps30.Add_Click({ Set-StreamPreset 30 $script:cfg.bitrate })
$itemBr5.Add_Click({ Set-StreamPreset $script:cfg.fps "5M" })
$itemBr8.Add_Click({ Set-StreamPreset $script:cfg.fps "8M" })
$itemBr12.Add_Click({ Set-StreamPreset $script:cfg.fps "12M" })
$itemStartup.Add_Click({ Toggle-Startup })
$itemLog.Add_Click({
    if (Test-Path $logPath) {
        Start-Process notepad.exe $logPath
    }
})

$itemExit.Add_Click({
    Write-Log "Exiting CM01 Display tray"
    $timer.Stop()
    Stop-Pipeline $true
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    [System.Windows.Forms.Application]::Exit()
})

# Power suspend/resume handling
$powerHandler = [Microsoft.Win32.PowerModeChangedEventHandler]{
    param($sender, $e)
    if ($e.Mode -eq [Microsoft.Win32.PowerModes]::Suspend) {
        Write-Log "System suspend detected - pausing pipeline"
        $script:suspended = $true
        Stop-Pipeline $false
        Update-MenuUI "절전 모드 대기" "idle"
    } elseif ($e.Mode -eq [Microsoft.Win32.PowerModes]::Resume) {
        Write-Log "System resume detected - scheduling restart"
        $script:suspended = $false
        $script:resumeAfter = (Get-Date).AddSeconds(3)
        Update-MenuUI "절전 복귀 중..." "warn"
    }
}
[Microsoft.Win32.SystemEvents]::add_PowerModeChanged($powerHandler)

# Auto-reconnect watchdog timer (3s)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({
    if (-not $script:enabled -or $script:suspended) { return }
    if ((Get-Date) -lt $script:resumeAfter) { return }

    $rxAlive = ($script:rxProc -and -not $script:rxProc.HasExited)
    $txAlive = ($script:txProc -and -not $script:txProc.HasExited)
    if (-not $rxAlive -or -not $txAlive) {
        Write-Log "Watchdog restarting pipeline (rxAlive=$rxAlive txAlive=$txAlive)"
        Start-Pipeline
    }
})

Write-Log "=== CM01 Display Tray started ==="
Start-Pipeline
$timer.Start()

try {
    [System.Windows.Forms.Application]::Run()
} finally {
    try { [Microsoft.Win32.SystemEvents]::remove_PowerModeChanged($powerHandler) } catch {}
    $timer.Stop()
    $timer.Dispose()
    Stop-Pipeline $true
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
}
