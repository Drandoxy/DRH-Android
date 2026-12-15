# Starts the DRH test emulator safely and ready to play:
#  - only on WHPX (the AEHD driver crashed this PC), refuses otherwise
#  - landscape, window filling the monitor it opens on
#  - the PC's Xbox/XInput controller bridged in as a real controller (emu-pad)
# Usage: powershell -ExecutionPolicy Bypass -File Start-Emulator.ps1 [-NoPad]
param([switch]$NoPad)
$ErrorActionPreference = 'Stop'
$sdk = 'C:\Android\Sdk'
$adb = "$sdk\platform-tools\adb.exe"
$emu = "$sdk\emulator\emulator.exe"
$here = $PSScriptRoot
$avd = 'drh-apk-test'

# 1. Safety: WHPX only
$aehd = Get-Service aehd -ErrorAction SilentlyContinue
if ($aehd -and $aehd.Status -ne 'Stopped') { throw 'The AEHD driver is running; it crashed this PC before. Not starting.' }
$accel = (& $emu -accel-check 2>&1) -join "`n"
if ($accel -notmatch 'WHPX') { throw "WHPX is not usable, not starting:`n$accel" }

# 2. Landscape at boot
$config = "$env:USERPROFILE\.android\avd\$avd.avd\config.ini"
$lines = Get-Content $config
if (-not ($lines -match '^hw.initialOrientation=landscape')) {
	$lines = ($lines | Where-Object { $_ -notmatch '^hw.initialOrientation=' }) + 'hw.initialOrientation=landscape'
	Set-Content -Path $config -Value $lines -Encoding ascii
}

# 3. Boot (unless already running)
$running = (& $adb devices) -match 'emulator-\d+\s+device'
if (-not $running) {
	Start-Process -FilePath $emu -ArgumentList @('-avd', $avd, '-feature', 'WindowsHypervisorPlatform') -WindowStyle Minimized
	& $adb wait-for-device
	do { Start-Sleep 2; $booted = (& $adb shell getprop sys.boot_completed 2>$null) } while ("$booted".Trim() -ne '1')
}
& $adb shell settings put system accelerometer_rotation 0 | Out-Null
& $adb shell settings put system user_rotation 1 | Out-Null

# 4. Window: fill the monitor, keeping the phone's shape
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class EmuWin {
	[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
	[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hgt, uint flags);
	[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
'@
$window = [IntPtr]::Zero
for ($i = 0; $i -lt 30 -and $window -eq [IntPtr]::Zero; $i++) {
	$p = Get-Process | Where-Object { $_.MainWindowTitle -like "Android Emulator - $avd*" } | Select-Object -First 1
	if ($p) { $window = $p.MainWindowHandle } else { Start-Sleep 1 }
}
if ($window -ne [IntPtr]::Zero) {
	[EmuWin]::ShowWindow($window, 9) | Out-Null # restore
	$area = [System.Windows.Forms.Screen]::FromHandle($window).WorkingArea
	$w = $area.Width
	$h = [int]($w * 1080 / 2400)
	if ($h -gt $area.Height) { $h = $area.Height; $w = [int]($h * 2400 / 1080) }
	$x = $area.X + [int](($area.Width - $w) / 2)
	$y = $area.Y + [int](($area.Height - $h) / 2)
	[EmuWin]::SetWindowPos($window, [IntPtr]::Zero, $x, $y, $w, $h, 0x0040) | Out-Null
	[EmuWin]::SetForegroundWindow($window) | Out-Null
}

# 5. Controller bridge
if (-not $NoPad) {
	# adb writes progress to stderr, which PowerShell 5.1 turns into a terminating error under 'Stop'.
	$ErrorActionPreference = 'Continue'
	& $adb root 2>&1 | Out-Null
	Start-Sleep 2
	& $adb wait-for-device
	$abi = (& $adb shell getprop ro.product.cpu.abi).Trim()
	$bin = if ($abi -like 'arm64*') { 'padbridge-arm64' } else { 'padbridge-x86_64' }
	& $adb push "$here\emu-pad\$bin" /data/local/tmp/padbridge 2>&1 | Out-Null
	& $adb shell 'chmod 755 /data/local/tmp/padbridge; pkill padbridge; nohup /data/local/tmp/padbridge 5599 > /data/local/tmp/padbridge.log 2>&1 &' | Out-Null
	& $adb forward tcp:5599 tcp:5599 | Out-Null
	Get-CimInstance Win32_Process -Filter "Name='python.exe' or Name='pythonw.exe'" |
		Where-Object { $_.CommandLine -like '*emu-pad*pad.py*' } |
		ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
	Start-Process -FilePath 'pythonw' -ArgumentList @("`"$here\emu-pad\pad.py`"") -WindowStyle Hidden
	Write-Output 'Controller bridge running.'
}
Write-Output 'Emulator ready.'
