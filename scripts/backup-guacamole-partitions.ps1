<#
.SYNOPSIS
    OnePlus 7 Pro (guacamole) Phase 0 (T0.3) critical partition backup.

.DESCRIPTION
    Backs up the unregenerable / safety-critical partitions
        persist  modemst1  modemst2  fsg  param  op2  boot_a  dtbo_a  vbmeta_a
    from the device into backups/ (gitignored - NEVER commit these images)
    and generates a sha256sum-compatible backups/SHA256SUMS.txt (LF endings).

    Safety redlines (docs/01, docs/09):
      * ro.product.device MUST be exactly 'guacamole'. The script hard-refuses
        guacamoles (OnePlus 7 Pro 5G), guacamoleb (OnePlus 7) and hotdog (7T Pro).
      * A root shell is required (LineageOS Rooted Debugging + 'adb root',
        or a TWRP recovery shell via 'fastboot boot twrp-guacamole.img').
      * Partitions are addressed ONLY through /dev/block/bootdevice/by-name/
        (never hardcoded /dev/block/sdXX - UFS LUN numbering varies).

.PARAMETER DryRun
    Print every planned action without touching the device or the disk.

.PARAMETER Force
    Allow overwriting existing .img files inside backups/.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\backup-guacamole-partitions.ps1 -DryRun
    powershell -ExecutionPolicy Bypass -File scripts\backup-guacamole-partitions.ps1
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$TargetDevice    = 'guacamole'
$RejectedDevices = @('guacamoles', 'guacamoleb', 'hotdog')
$Partitions      = @('persist', 'modemst1', 'modemst2', 'fsg', 'param', 'op2',
                     'boot_a', 'dtbo_a', 'vbmeta_a')
$DeviceBlockBase = '/dev/block/bootdevice/by-name'

$RepoRoot  = Split-Path -Parent $PSScriptRoot
$BackupDir = Join-Path $RepoRoot 'backups'
$SumsFile  = Join-Path $BackupDir 'SHA256SUMS.txt'

function Write-Info { param([string]$Message) Write-Host "[*] $Message" }
function Write-Ok   { param([string]$Message) Write-Host "[+] $Message" -ForegroundColor Green }

function Fail {
    param([string]$Message)
    Write-Host "[X] $Message" -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Invoke-AdbShell {
    param([Parameter(Mandatory = $true)][string]$Command)
    $output = & adb shell $Command 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail ("adb shell '$Command' failed (exit code $LASTEXITCODE). " +
              "Output: $(($output -join ' '))")
    }
    return (($output -join "`n").Trim())
}

Write-Host '=== OnePlus 7 Pro (guacamole) critical partition backup (Phase 0 / T0.3) ==='
if ($DryRun) { Write-Host '--- DRY RUN: no device writes, no disk writes ---' }
Write-Host ''

# --- 1. adb available + one device in 'device' state ---------------------------
if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
    Fail 'adb was not found in PATH. Install Android platform-tools and retry.'
}

$adbState = (& adb get-state 2>$null | Out-String).Trim()
if ($adbState -ne 'device') {
    Fail ("No adb device in 'device' state (adb get-state returned '$adbState'). " +
          'Enable USB debugging and connect the phone, or boot TWRP first.')
}

# --- 2. STRICT device model check (anti-brick redline, docs/01 T0.1) -----------
$product = Invoke-AdbShell 'getprop ro.product.device'
if ($RejectedDevices -contains $product) {
    $reason = switch ($product) {
        'guacamoles' { 'OnePlus 7 Pro 5G' }
        'guacamoleb' { 'OnePlus 7' }
        'hotdog'     { 'OnePlus 7T Pro' }
    }
    Fail ("REDLINE VIOLATION: ro.product.device is '$product' ($reason). " +
          'ABORT ALL porting operations immediately - guacamole images WILL brick this device.')
}
if ($product -ne $TargetDevice) {
    Fail "ro.product.device is '$product', expected exactly 'guacamole'. Refusing to continue."
}
Write-Ok "device check passed: ro.product.device = $product"

# --- 3. active A/B slot ---------------------------------------------------------
$activeSlot = Invoke-AdbShell 'getprop ro.boot.slot_suffix'
if ([string]::IsNullOrWhiteSpace($activeSlot)) { $activeSlot = '(unknown)' }
Write-Info "active slot: $activeSlot"
if ($activeSlot -eq '_b') {
    Write-Info 'active slot is _b - boot_a/dtbo_a/vbmeta_a are still backed up from Slot A (the flash target per docs/05 T6.4).'
}

# --- 4. root / recovery shell check ---------------------------------------------
$uid = Invoke-AdbShell 'id -u'
if ($uid -ne '0') {
    Write-Info 'adbd is not root - trying adb root (needs LineageOS Rooted Debugging)...'
    $null = & adb root 2>&1
    Start-Sleep -Seconds 3
    $uid = Invoke-AdbShell 'id -u'
}
if ($uid -ne '0') {
    Fail ("No root shell available (id -u = '$uid'). Either enable Rooted Debugging in " +
          "developer options and run 'adb root', or boot TWRP with " +
          "'fastboot boot twrp-guacamole.img' and rerun this script from the recovery shell.")
}
Write-Ok 'root/recovery shell confirmed (uid 0)'

# --- 4.5 locate the by-name base (docs/01: never hardcode /dev/block/sdXX) -----
# UFS LUN device nodes vary; only the by-name symlinks are stable.
$BynameBase = ''
foreach ($base in @('/dev/block/bootdevice/by-name',
                    '/dev/block/platform/soc/1d84000.ufshc/by-name')) {
    $probe = (& adb shell "[ -e $base/persist ] && echo FOUND" 2>$null) -join ''
    if ($LASTEXITCODE -eq 0 -and $probe -match 'FOUND') { $BynameBase = $base; break }
}
if (-not $BynameBase) {
    Fail ('Could not find a by-name partition directory on the device. Checked: ' +
          '/dev/block/bootdevice/by-name, /dev/block/platform/soc/1d84000.ufshc/by-name. ' +
          'Refusing to guess - hardcoding /dev/block/sdXX is forbidden (docs/01 T0.2).')
}
Write-Ok "by-name base: $BynameBase"

# --- 5. destination checks --------------------------------------------------------
if ($DryRun) {
    Write-Info "[dryrun] would use backup directory: $BackupDir"
}
else {
    New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
    Write-Info "backup directory: $BackupDir"

    foreach ($part in $Partitions) {
        $dest = Join-Path $BackupDir "$part.img"
        if ((Test-Path -LiteralPath $dest) -and -not $Force) {
            Fail ("'$dest' already exists. Move it away first, or pass -Force to overwrite " +
                  '(a clobbered backup of an unregenerable partition is not recoverable).')
        }
    }
}
Write-Host ''

# --- 6. backup loop ------------------------------------------------------------------
foreach ($part in $Partitions) {
    $src    = "$BynameBase/$part"
    $tmp    = "/tmp/$part.img"
    $dest   = Join-Path $BackupDir "$part.img"
    $ddCmd  = "dd if=$src of=$tmp bs=4M"

    Write-Host ''
    Write-Info "backing up $part  ($src)"
    if ($DryRun) {
        Write-Host "    [dryrun] adb shell $ddCmd"
        Write-Host "    [dryrun] adb shell sha256sum $tmp   (best-effort integrity)"
        Write-Host "    [dryrun] adb pull $tmp -> $dest"
        Write-Host "    [dryrun] adb shell rm -f $tmp"
        continue
    }

    $ddOut = & adb shell $ddCmd 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail ("dd failed for $part (exit code $LASTEXITCODE): " + ($ddOut -join ' '))
    }

    # Best-effort device-side integrity data (sha256sum/stat may be absent on some recoveries).
    $remoteHashLine = ((& adb shell "sha256sum $tmp" 2>$null) -join '')
    $remoteHash     = ($remoteHashLine.Trim() -split '\s+' | Select-Object -First 1)
    $remoteSizeLine = ((& adb shell "stat -c %s $tmp" 2>$null) -join '')
    $remoteSize     = ($remoteSizeLine.Trim() -split '\s+' | Select-Object -First 1)

    & adb pull $tmp $dest 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $dest)) {
        $null = & adb shell "rm -f $tmp" 2>$null
        Fail "adb pull failed for $part (exit code $LASTEXITCODE)."
    }

    $localSize = (Get-Item -LiteralPath $dest).Length
    if ($localSize -le 0) {
        Fail "$part.img is 0 bytes - the source partition read failed. Do NOT proceed without this backup."
    }
    if ($remoteSize -match '^[0-9]+$' -and [long]$remoteSize -ne $localSize) {
        Fail "size mismatch for ${part}: device reports $remoteSize bytes, local file is $localSize bytes."
    }

    $localHash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($remoteHash -match '^[0-9a-f]{64}$') {
        if ($remoteHash -ne $localHash) {
            Fail "sha256 mismatch for ${part}: device $remoteHash vs local $localHash."
        }
        Write-Ok "$part.img  ok  ($localSize bytes, sha256 verified against device)"
    }
    else {
        Write-Ok "$part.img  ok  ($localSize bytes, device-side sha256 unavailable - size check only)"
    }

    $null = & adb shell "rm -f $tmp" 2>&1
}

# --- 7. SHA256SUMS.txt (sha256sum -c compatible, LF endings) -------------------------
Write-Host ''
if ($DryRun) {
    Write-Info "[dryrun] would generate: $SumsFile"
    $dryImgs = Get-ChildItem -Path $BackupDir -Filter '*.img' -ErrorAction SilentlyContinue | Sort-Object Name
    foreach ($img in $dryImgs) {
        Write-Host "    [dryrun] <sha256>  $($img.Name)"
    }
}
else {
    $hashLines = @()
    Get-ChildItem -Path $BackupDir -Filter '*.img' | Sort-Object Name | ForEach-Object {
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $hashLines += "$hash  $($_.Name)"
    }
    [System.IO.File]::WriteAllText($SumsFile, ($hashLines -join "`n") + "`n")
    Write-Ok "wrote $SumsFile ($($hashLines.Count) entries, LF line endings)"
}

Write-Host ''
Write-Host '=== backup run complete ==='
Write-Host 'Verify integrity on Linux / WSL / Git-Bash:  cd backups; sha256sum -c SHA256SUMS.txt'
Write-Host 'PRIVACY REDLINE: backups/ holds IMEI / Wi-Fi+BT MAC / fingerprint calibration data.'
Write-Host 'It is gitignored on purpose - NEVER copy these images into the repository.'
