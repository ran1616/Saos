<#
.SYNOPSIS
    OnePlus 7 Pro (guacamole) Phase 6 (T6.4) safe Slot A flasher / test-booter.

.DESCRIPTION
    Guards against the Qualcomm CrashDump bricks described in docs/05 and docs/09:
      * fastboot getvar product must be exactly 'guacamole' (hard-refuses
        guacamoles / guacamoleb / hotdog);
      * a hardcoded REDLINE denylist (xbl*, abl*, tz*, hyp*, modem*, modemst*,
        fsg, persist, param, op2) plus a whitelist (boot_a, dtbo_a, vbmeta_a,
        vbmeta_b) - this script can physically never flash anything else;
      * -TestBoot only boots hybris-boot.img in RAM (power-loss safe);
      * -FlashBoot is PERSISTENT and additionally requires -ConfirmFlash.

    AVB: -DisableVbmeta flashes the ORIGINAL backups/vbmeta_a.img to vbmeta_a
    AND vbmeta_b with --disable-verity --disable-verification (docs/05 T6.4).

.PARAMETER BootImage
    Path to hybris-boot.img. Default: <repo>\hybris-boot.img, falling back to
    <repo>\downloads\hybris-boot.img.
.PARAMETER DtboImage
    Optional path to dtbo.img; flashed to dtbo_a only together with -FlashBoot.
.PARAMETER VbmetaImage
    Source vbmeta image for -DisableVbmeta. Default: <repo>\backups\vbmeta_a.img.
.PARAMETER DisableVbmeta
    Disable AVB 2.0 verification on vbmeta_a + vbmeta_b.
.PARAMETER TestBoot
    RAM-only test boot of hybris-boot.img (nothing is flashed).
.PARAMETER FlashBoot
    PERSISTENTLY flash hybris-boot.img to boot_a (plus dtbo.img to dtbo_a when
    -DtboImage is given). Requires the explicit -ConfirmFlash switch.
.PARAMETER ConfirmFlash
    Explicit confirmation switch required by -FlashBoot.
.PARAMETER DryRun
    Print every planned fastboot command without executing it.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\flash-guacamole-slot-a.ps1 -DisableVbmeta -TestBoot -DryRun
    powershell -ExecutionPolicy Bypass -File scripts\flash-guacamole-slot-a.ps1 -DisableVbmeta
    powershell -ExecutionPolicy Bypass -File scripts\flash-guacamole-slot-a.ps1 -TestBoot
    powershell -ExecutionPolicy Bypass -File scripts\flash-guacamole-slot-a.ps1 -FlashBoot -ConfirmFlash
#>
[CmdletBinding()]
param(
    [string]$BootImage,
    [string]$DtboImage,
    [string]$VbmetaImage,
    [switch]$DisableVbmeta,
    [switch]$TestBoot,
    [switch]$FlashBoot,
    [switch]$ConfirmFlash,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$TargetDevice    = 'guacamole'
$RejectedDevices  = @('guacamoles', 'guacamoleb', 'hotdog')

# ---------------------------------------------------------------------------
# REDLINE partition denylist (docs/09): flashing any of these can hard-brick
# the phone (Qualcomm CrashDump; only EDL 9008 / MSMDownloadTool recovers).
# Keep this list EXPLICIT and NEVER loosen it.
# ---------------------------------------------------------------------------
$script:RedlineDenylist = @(
    '^xbl',      # xbl / xbl_config / xbl_config_a ... (bootchain)
    '^abl',      # abl / abl_a / abl_b                (Android bootloader)
    '^tz',       # tz / tz_a / tz_b                   (TrustZone)
    '^hyp',      # hyp / hyp_a / hyp_b                (Hypervisor)
    '^modem',    # modem / modem_a / modem_b / modemst1 / modemst2 (RF + NV)
    '^fsg',      # fsg                                (RF)
    '^persist',  # persist                            (fingerprint / factory calibration)
    '^param',    # param                              (OnePlus factory data)
    '^op2'       # op2                                (OnePlus factory data)
)

# Whitelist: the ONLY partitions this script may ever flash.
$script:AllowedPartitions = @('boot_a', 'dtbo_a', 'vbmeta_a', 'vbmeta_b')

$RepoRoot = Split-Path -Parent $PSScriptRoot

function Write-Info { param([string]$Message) Write-Host "[*] $Message" }
function Write-Ok   { param([string]$Message) Write-Host "[+] $Message" -ForegroundColor Green }

function Fail {
    param([string]$Message)
    Write-Host "[X] $Message" -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Show-Usage {
    Write-Host @'
Usage:
    flash-guacamole-slot-a.ps1 -DisableVbmeta [-DryRun]
    flash-guacamole-slot-a.ps1 -TestBoot [-BootImage <path>] [-DryRun]
    flash-guacamole-slot-a.ps1 -FlashBoot -ConfirmFlash [-BootImage <path>] [-DtboImage <path>] [-DryRun]

Actions may be combined EXCEPT -TestBoot with -FlashBoot (mutually exclusive).
Typical bring-up order (docs/05 T6.4):
    1. -DisableVbmeta        (flash original vbmeta with AVB flags off)
    2. -TestBoot             (RAM boot; repeat until 2 consecutive successes)
    3. -FlashBoot -ConfirmFlash  (persistent boot_a flash, only after step 2)
'@
}

function Assert-PartitionSafe {
    param([Parameter(Mandatory = $true)][string]$Partition)
    foreach ($pattern in $script:RedlineDenylist) {
        if ($Partition -match $pattern) {
            Fail ("REDLINE partition '$Partition' matches denylist rule '$pattern' - REFUSING. " +
                  'Flashing it can hard-brick the phone (EDL 9008-only recovery, docs/09).')
        }
    }
    if ($script:AllowedPartitions -notcontains $Partition) {
        Fail ("partition '$Partition' is not in the whitelist ($($script:AllowedPartitions -join ', ')). " +
              'This script intentionally refuses to flash anything else.')
    }
}

function Get-FastbootVar {
    param([Parameter(Mandatory = $true)][string]$Name)
    $output = & fastboot getvar $Name 2>&1 | Out-String
    if ($output -match "$($Name):\s*(\S+)") { return $Matches[1] }
    return $null
}

function Invoke-Fastboot {
    param([Parameter(Mandatory = $true)][string[]]$FastArgs)
    $cmdLine = 'fastboot ' + ($FastArgs -join ' ')
    if ($DryRun) {
        Write-Host "    [dryrun] $cmdLine"
        return
    }
    Write-Host "    > $cmdLine"
    $output = & fastboot @FastArgs 2>&1 | Out-String
    $text = $output.TrimEnd()
    if ($text) { Write-Host "      $text" }
    if ($LASTEXITCODE -ne 0 -or $output -match 'FAILED') {
        Fail "$cmdLine failed (exit code $LASTEXITCODE)."
    }
}

function Invoke-FastbootFlash {
    param(
        [Parameter(Mandatory = $true)][string]$Partition,
        [Parameter(Mandatory = $true)][string]$Image,
        [string[]]$ExtraArgs = @()
    )
    Assert-PartitionSafe -Partition $Partition
    $fastArgs = @()
    if ($ExtraArgs.Count -gt 0) { $fastArgs += $ExtraArgs }
    $fastArgs += @('flash', $Partition, $Image)
    Invoke-Fastboot -FastArgs $fastArgs
}

function Resolve-RequiredFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$What
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        if ($DryRun) {
            Write-Host "[!] $What not found at '$Path' (continuing in dry-run mode)" -ForegroundColor Yellow
            return $Path
        }
        Fail "$What not found: '$Path'"
    }
    return (Resolve-Path -LiteralPath $Path).Path
}

Write-Host '=== OnePlus 7 Pro (guacamole) Slot A safe flasher (Phase 6 / T6.4) ==='
if ($DryRun) { Write-Host '--- DRY RUN: no fastboot command will be executed ---' }
Write-Host ''

# --- 1. argument semantics ----------------------------------------------------
if (-not ($DisableVbmeta -or $TestBoot -or $FlashBoot)) {
    Show-Usage
    Fail 'Pick at least one action: -DisableVbmeta, -TestBoot or -FlashBoot.'
}
if ($TestBoot -and $FlashBoot) {
    Fail '-TestBoot and -FlashBoot are mutually exclusive. Test-boot from RAM first; flash boot_a only after it is proven.'
}
if ($FlashBoot -and -not $ConfirmFlash) {
    Fail ('-FlashBoot PERSISTENTLY overwrites boot_a. Per docs/05 T6.4 it is only allowed after 2 consecutive ' +
          "successful 'fastboot boot' test boots. Re-run with -FlashBoot -ConfirmFlash if you really mean it.")
}

# --- 2. fastboot available ------------------------------------------------------
if (-not (Get-Command fastboot -ErrorAction SilentlyContinue)) {
    Fail 'fastboot was not found in PATH. Install Android platform-tools and retry.'
}

$fbDevices = @(& fastboot devices 2>$null | Where-Object { $_ -match '\S' })
$deviceOnline = $true
if ($fbDevices.Count -eq 0) {
    if ($DryRun) {
        Write-Host '[!] no fastboot device connected - continuing in dry-run mode' -ForegroundColor Yellow
        $deviceOnline = $false
    }
    else {
        Fail 'No fastboot device detected. Reboot to bootloader first: adb reboot bootloader (or Vol- + Power from power-off).'
    }
}
elseif ($fbDevices.Count -gt 1) {
    Fail "Multiple fastboot devices detected: $($fbDevices -join ' | '). Disconnect all but the guacamole."
}
else {
    Write-Info "fastboot device: $($fbDevices[0])"
}

# --- 3. STRICT product check (anti-brick redline) --------------------------------
if ($deviceOnline) {
    $product = Get-FastbootVar -Name 'product'
    if (-not $product) {
        Fail "Could not read 'fastboot getvar product'. Make sure the device is in bootloader mode."
    }
    if ($RejectedDevices -contains $product) {
        $reason = switch ($product) {
            'guacamoles' { 'OnePlus 7 Pro 5G' }
            'guacamoleb' { 'OnePlus 7' }
            'hotdog'     { 'OnePlus 7T Pro' }
        }
        Fail ("REDLINE VIOLATION: fastboot product is '$product' ($reason). " +
              'ABORT ALL porting operations immediately - guacamole images WILL brick this device.')
    }
    if ($product -ne $TargetDevice) {
        Fail "fastboot product is '$product', expected exactly 'guacamole'. Refusing to continue."
    }
    Write-Ok "product check passed: $product"
}
else {
    Write-Host '[!] skipping product check (no device online, dry-run only)' -ForegroundColor Yellow
}

# --- 4. image path resolution ------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($BootImage)) {
    $candidates = @(
        (Join-Path $RepoRoot 'hybris-boot.img'),
        (Join-Path $RepoRoot 'downloads\hybris-boot.img')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { $BootImage = $candidate; break }
    }
    if ([string]::IsNullOrWhiteSpace($BootImage)) {
        $BootImage = $candidates[0]
        Write-Host "[!] hybris-boot.img not found at any default location " -ForegroundColor Yellow
        Write-Host ("    looked for: " + ($candidates -join ' ; ') + " - pass -BootImage explicitly") -ForegroundColor Yellow
    }
}
if ([string]::IsNullOrWhiteSpace($VbmetaImage)) {
    $VbmetaImage = Join-Path $RepoRoot 'backups\vbmeta_a.img'
}

if ($DisableVbmeta) {
    $VbmetaImage = Resolve-RequiredFile -Path $VbmetaImage -What 'vbmeta image (from Phase 0 backup)'
}
if ($TestBoot -or $FlashBoot) {
    $BootImage = Resolve-RequiredFile -Path $BootImage -What 'hybris-boot.img'
}
if ($FlashBoot -and -not [string]::IsNullOrWhiteSpace($DtboImage)) {
    $DtboImage = Resolve-RequiredFile -Path $DtboImage -What 'dtbo.img'
}
Write-Host ''

# --- 5. execute actions (order fixed by docs/05 T6.4) --------------------------------
if ($DisableVbmeta) {
    Write-Info 'disabling AVB 2.0 on vbmeta_a + vbmeta_b (original vbmeta + --disable-verity --disable-verification)'
    Invoke-FastbootFlash -Partition 'vbmeta_a' -Image $VbmetaImage -ExtraArgs @('--disable-verity', '--disable-verification')
    Invoke-FastbootFlash -Partition 'vbmeta_b' -Image $VbmetaImage -ExtraArgs @('--disable-verity', '--disable-verification')
    Write-Ok 'AVB 2.0 verification disabled on both slots'
}

if ($TestBoot) {
    Write-Info 'RAM-only test boot of hybris-boot.img (nothing is flashed; a crash reverts on reboot)'
    Invoke-Fastboot -FastArgs @('boot', $BootImage)
    Write-Ok 'test boot issued - device is booting hybris-boot.img from RAM'
    Write-Info 'watch for the USB RNDIS adapter; phone side expects 192.168.2.15 (telnet 2323 / ssh defaultuser@192.168.2.15)'
    Write-Info 'if it hangs at the logo: hold Vol+ + Power 10-15s to force reboot, then Vol- + Power for Fastboot'
    Write-Info 'flash with -FlashBoot -ConfirmFlash only after 2 consecutive successful test boots (docs/05 T6.4)'
}

if ($FlashBoot) {
    Write-Host 'WARNING: persistently overwriting boot_a (bootloader slot A)' -ForegroundColor Yellow
    Invoke-FastbootFlash -Partition 'boot_a' -Image $BootImage
    if (-not [string]::IsNullOrWhiteSpace($DtboImage)) {
        Invoke-FastbootFlash -Partition 'dtbo_a' -Image $DtboImage
    }
    Write-Ok ('boot_a flashed' + $(if ($DtboImage) { ' (+ dtbo_a)' } else { '' }) + ' - reboot with: fastboot reboot')
    Write-Info 'rollback path if it does not boot (docs/09 level 2):'
    Write-Host '    fastboot flash boot_a  backups\boot_a.img'
    Write-Host '    fastboot flash dtbo_a  backups\dtbo_a.img'
    Write-Host '    fastboot flash vbmeta_a backups\vbmeta_a.img'
}

Write-Host ''
Write-Host '=== done ==='
