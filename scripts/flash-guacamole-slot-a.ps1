<#
.SYNOPSIS
    Anti-brick A/B slot flasher for OnePlus 7 Pro (guacamole) hybris
    boot images (Windows PowerShell 5.1 / 7+ compatible).

.DESCRIPTION
    Implements T6.4 / T6.7 of docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md.

    Safety rules enforced by this script:
      * fastboot getvar product MUST be strictly "guacamole" before anything
        else happens; any other device aborts immediately.
      * HARDCODED REDLINE BLOCKLIST - this script refuses to write
        (and statically self-checks its own plan against):
            xbl  xbl_config  abl  tz  hyp  modem  modemst1  modemst2
            fsg  persist  param  op2
        These are the bootloader chain / radio calibration partitions.
        Writing them without a full factory image = hard brick (EDL 9008).
      * TestBoot uses "fastboot boot" which loads the image into RAM only -
        a plain reboot restores the previously installed system.
      * AVB (--disable-verity --disable-verification) is used ONLY in the
        explicitly selected DisableAvb mode.
      * FlashBoot (writes boot_a / dtbo_a / vbmeta_a) additionally requires
        the explicit -ConfirmFlash switch.

    Recommended order (docs/05):
        1. -Mode DisableAvb  (once, before first hybris test boot)
        2. -Mode TestBoot    (RAM boot, zero risk, repeat 2x)
        3. -Mode FlashBoot -ConfirmFlash  (only after 2 stable test boots)

.PARAMETER Mode
    DryRun     Print the exact fastboot commands for the given images
               without executing anything (no -ConfirmFlash needed).
    TestBoot   RAM-only boot of -BootImg via "fastboot boot".
    FlashBoot  Flash -BootImg to boot_a (+ optional dtbo_a / vbmeta_a).
               Requires -ConfirmFlash.
    DisableAvb Flash -VbmetaImg to vbmeta_a (and vbmeta_b with
               -IncludeSlotB) using --disable-verity --disable-verification.

.PARAMETER BootImg
    hybris-boot.img to boot (TestBoot) or flash to boot_a (DryRun/FlashBoot).

.PARAMETER DtboImg
    Optional dtbo.img to flash to dtbo_a (DryRun/FlashBoot).

.PARAMETER VbmetaImg
    vbmeta.img to flash to vbmeta_a (DisableAvb) or vbmeta_a (FlashBoot,
    optional).

.PARAMETER IncludeSlotB
    DisableAvb only: also flash vbmeta_b in addition to vbmeta_a.

.PARAMETER ConfirmFlash
    Mandatory acknowledgement for FlashBoot mode.

.EXAMPLE
    .\scripts\flash-guacamole-slot-a.ps1 -Mode DryRun -BootImg hybris-boot.img
    .\scripts\flash-guacamole-slot-a.ps1 -Mode TestBoot -BootImg hybris-boot.img
    .\scripts\flash-guacamole-slot-a.ps1 -Mode DisableAvb -VbmetaImg backups\20260101-120000\vbmeta_a.img
    .\scripts\flash-guacamole-slot-a.ps1 -Mode FlashBoot -BootImg hybris-boot.img -ConfirmFlash
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('DryRun', 'TestBoot', 'FlashBoot', 'DisableAvb')]
    [string]$Mode,

    [string]$BootImg,
    [string]$DtboImg,
    [string]$VbmetaImg,

    [switch]$IncludeSlotB,
    [switch]$ConfirmFlash
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Continue'

$ExpectedProduct = 'guacamole'

# HARDCODED REDLINE BLOCKLIST - never write to any of these (base name or
# _a/_b slot variant). Do not remove entries from this list.
$RedlinePartitions = @(
    'xbl', 'xbl_config', 'abl', 'tz', 'hyp',
    'modem', 'modemst1', 'modemst2', 'fsg',
    'persist', 'param', 'op2'
)

function LogInfo { param([string]$Message) Write-Host "[*] $Message" }
function LogOk   { param([string]$Message) Write-Host "[+] $Message" -ForegroundColor Green }
function LogWarn { param([string]$Message) Write-Host "[!] $Message" -ForegroundColor Yellow }
function LogFail { param([string]$Message) Write-Host "[X] $Message" -ForegroundColor Red }
function Die     { param([string]$Message) LogFail $Message; exit 1 }

function Test-IsRedlinePartition {
    param([Parameter(Mandatory = $true)][string]$Partition)
    $p    = $Partition.ToLowerInvariant()
    $base = $p -replace '_(a|b)$', ''
    return (($RedlinePartitions -contains $p) -or ($RedlinePartitions -contains $base))
}

function Resolve-ImageOrDie {
    param([string]$Path, [string]$OptionName)
    if (-not $Path) { return $null }
    if (-not (Test-Path $Path)) { Die "$OptionName not found: $Path" }
    return (Resolve-Path $Path).Path
}

# ---------------------------------------------------------------------------
# 1. Tool check
# ---------------------------------------------------------------------------
if (-not (Get-Command fastboot -ErrorAction SilentlyContinue)) {
    Die 'fastboot not found in PATH. Install Android platform-tools and retry.'
}

# ---------------------------------------------------------------------------
# 2. Mode-specific parameter validation
# ---------------------------------------------------------------------------
$needsBootImg = ($Mode -eq 'DryRun' -or $Mode -eq 'TestBoot' -or $Mode -eq 'FlashBoot')
if ($needsBootImg -and -not $BootImg) {
    Die "$Mode requires -BootImg <hybris-boot.img>."
}
if ($Mode -eq 'DisableAvb' -and -not $VbmetaImg) {
    Die 'DisableAvb requires -VbmetaImg <vbmeta.img> (use the backup from Phase 0).'
}
if ($Mode -eq 'FlashBoot' -and -not $ConfirmFlash) {
    Die 'FlashBoot writes to boot_a - add -ConfirmFlash, and only after two successful RAM test boots (-Mode TestBoot).'
}
if ($Mode -ne 'DisableAvb' -and $IncludeSlotB) {
    LogWarn '-IncludeSlotB only applies to DisableAvb mode; ignoring.'
}

$BootImg   = Resolve-ImageOrDie $BootImg   '-BootImg'
$DtboImg   = Resolve-ImageOrDie $DtboImg   '-DtboImg'
$VbmetaImg = Resolve-ImageOrDie $VbmetaImg '-VbmetaImg'

# ---------------------------------------------------------------------------
# 3. Device product check (T0.1 redline - abort on ANY other device)
# ---------------------------------------------------------------------------
$getvarOut = (& fastboot getvar product 2>&1) -join "`n"
if ($getvarOut -match 'product:\s*(\S+)') {
    $product = $Matches[1]
} else {
    Die "Could not read 'fastboot getvar product'. Is the phone in Bootloader/Fastboot mode? Output was: $getvarOut"
}
if ($product -ne $ExpectedProduct) {
    Die "fastboot product='$product' but expected strictly '$ExpectedProduct'. REFUSING to continue (guacamoles / guacamoleb / hotdog are different phones)."
}
LogOk "fastboot product verified: $product"

$slotOut = (& fastboot getvar current-slot 2>&1) -join "`n"
if ($slotOut -match 'current-slot:\s*(\S+)') { LogInfo "current active slot: $($Matches[1])" }
$unlockedOut = (& fastboot getvar unlocked 2>&1) -join "`n"
if ($unlockedOut -match 'unlocked:\s*(\S+)') { LogInfo "bootloader unlocked: $($Matches[1])" }

# ---------------------------------------------------------------------------
# 4. Build the plan
# ---------------------------------------------------------------------------
$plan = New-Object System.Collections.Generic.List[string]
if ($Mode -eq 'TestBoot') {
    $plan.Add(('fastboot boot "{0}"' -f $BootImg))
}
elseif ($Mode -eq 'DisableAvb') {
    $plan.Add(('fastboot --disable-verity --disable-verification flash vbmeta_a "{0}"' -f $VbmetaImg))
    if ($IncludeSlotB) {
        $plan.Add(('fastboot --disable-verity --disable-verification flash vbmeta_b "{0}"' -f $VbmetaImg))
    }
}
else {
    # DryRun previews the exact FlashBoot plan
    $plan.Add(('fastboot flash boot_a "{0}"' -f $BootImg))
    if ($DtboImg)   { $plan.Add(('fastboot flash dtbo_a "{0}"' -f $DtboImg)) }
    if ($VbmetaImg) { $plan.Add(('fastboot flash vbmeta_a "{0}"' -f $VbmetaImg)) }
}

# Static self-check: the plan must never target a redline partition.
# This guards against future edits to this script.
foreach ($cmd in $plan) {
    if ($cmd -match 'flash\s+([A-Za-z0-9_]+)') {
        $target = $Matches[1]
        if (Test-IsRedlinePartition $target) {
            Die "REDLINE VIOLATION: plan targets '$target' which is in the anti-brick blocklist ($($RedlinePartitions -join ', ')). Aborting."
        }
    }
}

# ---------------------------------------------------------------------------
# 5. Show plan / execute
# ---------------------------------------------------------------------------
LogInfo "mode: $Mode"
LogInfo 'planned commands:'
foreach ($cmd in $plan) { Write-Host "    $cmd" }

if ($Mode -eq 'DryRun') {
    LogOk 'dry run complete - nothing was executed.'
    LogInfo 'safe order: -Mode TestBoot (RAM boot, zero risk) -> two stable boots -> -Mode FlashBoot -ConfirmFlash.'
    exit 0
}

foreach ($cmd in $plan) {
    LogInfo "executing: $cmd"
    Invoke-Expression -Command $cmd
    if ($LASTEXITCODE -ne 0) {
        Die "fastboot command failed (exit $LASTEXITCODE): $cmd"
    }
}

if ($Mode -eq 'TestBoot') {
    LogOk 'RAM test boot issued - NOTHING was written to flash.'
    LogInfo 'the phone should now boot hybris; watch for RNDIS at 192.168.2.15 (telnet 2323 early shell, or ssh once up).'
    LogInfo 'a plain reboot returns to the previously installed system.'
}
elseif ($Mode -eq 'DisableAvb') {
    LogOk 'AVB 2.0 verity/verification disabled on vbmeta.'
    LogInfo 'next step: -Mode TestBoot -BootImg <hybris-boot.img> for a zero-risk RAM boot.'
}
else {
    LogOk 'flash complete. Reboot with: fastboot reboot'
    LogInfo 'if the phone does not boot: fastboot set_active b && fastboot reboot (slot B rescue), or see docs/09-human-operator-and-edl-unbrick.md.'
}
exit 0
