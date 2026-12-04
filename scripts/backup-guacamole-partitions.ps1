<#
.SYNOPSIS
    OnePlus 7 Pro (guacamole) critical UFS partition backup over ADB
    (Windows PowerShell 5.1 / 7+ compatible).

.DESCRIPTION
    Implements T0.3 of docs/01-phase0-1-env-backup-and-sdk.md.

    Safety rules enforced by this script:
      * Device MUST be strictly "guacamole" (ro.product.device, and
        ro.build.product when reported). Aborts on guacamoles (7 Pro 5G),
        guacamoleb (OnePlus 7), hotdog (7T Pro) or ANY other device.
      * Requires root shell access (TWRP recovery or LineageOS
        "Rooted debugging" via `adb root`).
      * READ-ONLY towards the phone: only `dd if=` is ever issued against
        /dev/block/platform/soc/1d84000.ufshc/by-name (fallback
        /dev/block/bootdevice/by-name). Never writes, never erases,
        never touches fastboot flash.
      * Verifies every pulled image is non-zero bytes.
      * Writes a sha256sum-compatible SHA256SUMS.txt (LF endings, no BOM).

    Output: backups/<timestamp>/ under the repository root (already
    gitignored - contains IMEI / Wi-Fi-BT MAC / fingerprint calibration
    data, NEVER commit or upload it).

.PARAMETER DryRun
    Verify connectivity, device model, root access and by-name nodes,
    print the full plan, but do not read/pull any partition.

.PARAMETER Serial
    adb serial number to operate on (needed when several devices are
    attached).

.EXAMPLE
    .\scripts\backup-guacamole-partitions.ps1
    .\scripts\backup-guacamole-partitions.ps1 -DryRun
    .\scripts\backup-guacamole-partitions.ps1 -Serial ABC123
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$Serial
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Continue'

$ExpectedDevice   = 'guacamole'
$ForbiddenDevices = @('guacamoles', 'guacamoleb', 'hotdog')

# T0.3 partition set (both slots for A/B boot chain images)
$Partitions = @(
    'persist', 'modemst1', 'modemst2', 'fsg', 'param', 'op2',
    'boot_a', 'boot_b', 'dtbo_a', 'dtbo_b', 'vbmeta_a', 'vbmeta_b'
)

# UFS 3.0 controller on Snapdragon 855: must use by-name symlinks only
$BynameCandidates = @(
    '/dev/block/platform/soc/1d84000.ufshc/by-name',
    '/dev/block/bootdevice/by-name'
)

function LogInfo { param([string]$Message) Write-Host "[*] $Message" }
function LogOk   { param([string]$Message) Write-Host "[+] $Message" -ForegroundColor Green }
function LogWarn { param([string]$Message) Write-Host "[!] $Message" -ForegroundColor Yellow }
function LogFail { param([string]$Message) Write-Host "[X] $Message" -ForegroundColor Red }
function Die     { param([string]$Message) LogFail $Message; exit 1 }

if ($Serial) { $adbArgs = @('-s', $Serial) } else { $adbArgs = @() }

function Invoke-AdbShell {
    param([Parameter(Mandatory = $true)][string]$Command)
    $raw = & adb @adbArgs shell $Command
    return ((@($raw) -join "`n") -replace "`r", '').Trim()
}

# ---------------------------------------------------------------------------
# 1. Tool check
# ---------------------------------------------------------------------------
if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
    Die 'adb not found in PATH. Install Android platform-tools and retry.'
}

# ---------------------------------------------------------------------------
# 2. Device connectivity
# ---------------------------------------------------------------------------
$attached = @()
foreach ($line in @(& adb devices)) {
    if ($line -match '^(\S+)\s+device\s*$') { $attached += $Matches[1] }
}
if ($attached.Count -eq 0) {
    Die 'No adb device in "device" state. Connect the phone with USB debugging on, or boot TWRP.'
}
if (-not $Serial -and $attached.Count -gt 1) {
    Die "Multiple devices attached ($($attached -join ', ')). Re-run with -Serial <serial>."
}
if ($Serial -and $attached -notcontains $Serial) {
    Die "Device '$Serial' is not in adb 'device' state. Found: $($attached -join ', ')."
}
$activeSerial = if ($Serial) { $Serial } else { $attached[0] }
LogOk "adb device connected: $activeSerial"

# ---------------------------------------------------------------------------
# 3. Strict device model check (T0.1 redline - abort on ANY other device)
# ---------------------------------------------------------------------------
$propDevice = Invoke-AdbShell 'getprop ro.product.device'
$propBuild  = Invoke-AdbShell 'getprop ro.build.product'

if ([string]::IsNullOrWhiteSpace($propDevice)) {
    Die 'Could not read ro.product.device (is the shell responsive?). Aborting.'
}
if ($ForbiddenDevices -contains $propDevice) {
    Die "FORBIDDEN device variant '$propDevice' detected. This tool only supports '$ExpectedDevice' (OnePlus 7 Pro 4G). Aborting to prevent bricking."
}
if ($propDevice -ne $ExpectedDevice) {
    Die "ro.product.device='$propDevice' but expected strictly '$ExpectedDevice'. Aborting to prevent wrong-device operations."
}
if (-not [string]::IsNullOrWhiteSpace($propBuild) -and $propBuild -ne $ExpectedDevice) {
    Die "ro.build.product='$propBuild' but expected '$ExpectedDevice'. Aborting to prevent wrong-device operations."
}
LogOk "device model verified: ro.product.device='$propDevice'"

# ---------------------------------------------------------------------------
# 4. Root / recovery shell access
# ---------------------------------------------------------------------------
$uid = Invoke-AdbShell 'id -u'
if ($uid -ne '0') {
    LogInfo 'adbd is not root, trying "adb root" (needs LineageOS "Rooted debugging") ...'
    $rootReply = (& adb @adbArgs root 2>&1) -join ' '
    LogInfo "adb root: $rootReply"
    Start-Sleep -Seconds 3
    $uid = Invoke-AdbShell 'id -u'
}
if ($uid -ne '0') {
    Die "No root access (id -u='$uid'). Boot TWRP via 'fastboot boot twrp-guacamole.img' or enable LineageOS Rooted debugging, then retry."
}
LogOk 'root shell access confirmed (uid=0)'

# ---------------------------------------------------------------------------
# 5. Locate by-name directory and verify all partition nodes
# ---------------------------------------------------------------------------
$byNameDir = $null
foreach ($candidate in $BynameCandidates) {
    $listing = Invoke-AdbShell "ls $candidate 2>/dev/null"
    if (-not [string]::IsNullOrWhiteSpace($listing)) { $byNameDir = $candidate; break }
}
if (-not $byNameDir) {
    Die ('Neither {0} nor /dev/block/bootdevice/by-name is readable. Aborting.' -f $BynameCandidates[0])
}
LogOk "by-name directory: $byNameDir"

$nodes = @((Invoke-AdbShell "ls $byNameDir") -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($p in $Partitions) {
    if ($nodes -notcontains $p) {
        Die "Partition node '$p' not found under $byNameDir. Aborting."
    }
}
LogOk "all $($Partitions.Count) partition nodes present"

# ---------------------------------------------------------------------------
# 6. Backup target directory
# ---------------------------------------------------------------------------
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$repoRoot  = Split-Path -Parent $PSScriptRoot
$backupDir = Join-Path (Join-Path $repoRoot 'backups') $timestamp

# ---------------------------------------------------------------------------
# 7. Dry run
# ---------------------------------------------------------------------------
if ($DryRun) {
    LogInfo '=== DRY RUN - nothing will be read, pulled or deleted ==='
    LogInfo "device        : $propDevice (uid=0)"
    LogInfo "by-name dir   : $byNameDir"
    LogInfo "backup target : $backupDir"
    LogInfo "partitions    : $($Partitions -join ', ')"
    LogInfo 'per partition : adb shell dd (device /tmp) -> adb pull -> adb shell rm'
    LogOk 'dry run complete. Re-run without -DryRun to perform the backup.'
    exit 0
}

# ---------------------------------------------------------------------------
# 8. Backup loop: dd to device /tmp, pull, clean up, verify size
# ---------------------------------------------------------------------------
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
$failed = @()
foreach ($p in $Partitions) {
    $destFile  = Join-Path $backupDir "$p.img"
    $remoteTmp = "/tmp/$p.img"
    LogInfo "backing up $p ..."
    $null = Invoke-AdbShell "dd if=$byNameDir/$p of=$remoteTmp bs=4M"
    if ($LASTEXITCODE -ne 0) {
        $failed += $p
        LogFail "dd failed for '$p' (exit $LASTEXITCODE)"
        continue
    }
    & adb @adbArgs pull $remoteTmp $destFile | Out-Null
    if ($LASTEXITCODE -ne 0) {
        $failed += $p
        LogFail "adb pull failed for '$p'"
        & adb @adbArgs shell "rm -f $remoteTmp" | Out-Null
        continue
    }
    & adb @adbArgs shell "rm -f $remoteTmp" | Out-Null
    if (-not (Test-Path $destFile)) {
        $failed += $p
        LogFail "local file missing after pull: $destFile"
        continue
    }
    $sizeBytes = (Get-Item $destFile).Length
    if ($sizeBytes -le 0) {
        $failed += $p
        LogFail "'$p' backup is ZERO bytes - treating as failure"
        continue
    }
    LogOk ('{0,-10} -> {1}.img  ({2:N1} MB)' -f $p, $p, ($sizeBytes / 1MB))
}

# ---------------------------------------------------------------------------
# 9. SHA256SUMS.txt (sha256sum-compatible: "<hash>  <name>", LF, no BOM)
# ---------------------------------------------------------------------------
$sumLines = @()
foreach ($p in $Partitions) {
    $f = Join-Path $backupDir "$p.img"
    if (Test-Path $f) {
        $hash = (Get-FileHash -Path $f -Algorithm SHA256).Hash.ToLowerInvariant()
        $sumLines += ('{0}  {1}.img' -f $hash, $p)
    }
}
if ($sumLines.Count -gt 0) {
    $sumsPath  = Join-Path $backupDir 'SHA256SUMS.txt'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($sumsPath, ($sumLines -join "`n") + "`n", $utf8NoBom)
    LogOk "wrote $sumsPath (LF, sha256sum -c compatible)"
}

# ---------------------------------------------------------------------------
# 10. Summary
# ---------------------------------------------------------------------------
if ($failed.Count -gt 0) {
    LogFail "FAILED partitions: $($failed -join ', ')"
    LogFail 'DO NOT proceed to any flashing until a complete clean backup exists.'
    exit 1
}
LogOk "all $($Partitions.Count) partitions backed up to: $backupDir"
LogInfo 'verify later with (WSL / Git Bash): cd backups/<timestamp> && sha256sum -c SHA256SUMS.txt'
LogWarn 'backups/ contains radio calibration data (IMEI, Wi-Fi/BT MAC, fingerprint). It is gitignored - NEVER commit or upload it.'
exit 0
