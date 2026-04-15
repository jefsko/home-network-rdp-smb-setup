<#
.SYNOPSIS
  Home / lab baseline networking script for Windows 11 + Windows Server (incl. 2025).

.DESCRIPTION
  This script configures (and/or verifies) the common settings needed to:
    1) Resolve hostnames reliably (ping + RDP to hostname)
    2) See computers under "Network" in File Explorer (Network Discovery)
    3) Access file shares via \\hostname (SMB over TCP 445)

  It is designed for a PRIVATE, trusted home/lab LAN.

  Key design goals:
    - Prefer modern protocols (SMB2/SMB3, WS-Discovery)
    - Keep SMB1 disabled
    - Scope inbound SMB to the Private firewall profile only
    - Provide deterministic PASS/WARN/FAIL verification output
    - Provide a VerifyOnly mode that makes NO changes

.PARAMETER Configure
  Apply configuration changes.

.PARAMETER Verify
  Run verification checks after Configure completes.

.PARAMETER VerifyOnly
  Run verification checks only (no changes are made).

.PARAMETER CreateTestShare
  OPTIONAL. Create a simple SMB share for testing (defaults to C:\Public as share name "Public").
  This is not required for Network Discovery or hostname resolution; it's purely a convenience.

.PARAMETER TestSharePath
  Folder path for the optional test share. Default: C:\Public

.PARAMETER TestShareName
  Share name for the optional test share. Default: Public

.PARAMETER SkipRdp
  OPTIONAL. If specified, Configure will NOT enable/adjust RDP settings.

.EXAMPLES
  # Configure everything and verify
  .\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -Verify

  # Verify only (no changes)
  .\HomeNetwork_RDP_SMB_Setup.ps1 -VerifyOnly

  # Configure + verify + create a test share
  .\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -Verify -CreateTestShare

.NOTES
  - Run PowerShell as Administrator.
  - If scripts are blocked, set execution policy for your user:
      Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
  - Disabling SMB1 is recommended; a reboot is rarely needed but may be required on some systems.

.CHANGELOG
  2025-12-14
    - Refactored structure + expanded documentation.
    - Restored optional CreateTestShare capability (present in earlier versions).
    - Added RDP verification header + readiness summary (registry + service + firewall + TCP 3389 listener).
#>

[CmdletBinding(DefaultParameterSetName = "None")]
param(
    # ----------------------------
    # Action switches (choose ONE)
    # ----------------------------
    [Parameter(ParameterSetName = "Configure", Mandatory = $true)]
    [switch]$Configure,

    [Parameter(ParameterSetName = "VerifyOnly", Mandatory = $true)]
    [switch]$VerifyOnly,

    [Parameter(ParameterSetName = "Rollback", Mandatory = $true)]
    [switch]$Rollback,

    # ----------------------------
    # Optional behavior
    # ----------------------------
    # Runs verification after -Configure or after -Rollback.
    [Parameter(ParameterSetName = "Configure")]
    [Parameter(ParameterSetName = "Rollback")]
    [switch]$Verify,

    # Skips configuring Remote Desktop (RDP) during -Configure.
    [Parameter(ParameterSetName = "Configure")]
    [switch]$SkipRdp,

    # Optional: create a simple SMB test share for quick validation.
    [Parameter(ParameterSetName = "Configure")]
    [switch]$CreateTestShare,

    # Optional: override test share folder (used only with -CreateTestShare).
    [Parameter(ParameterSetName = "Configure")]
    [string]$TestSharePath = "C:\Public",

    # Optional: override test share name (used only with -CreateTestShare).
    [Parameter(ParameterSetName = "Configure")]
    [string]$TestShareName = "Public"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ----------------------------
# Console output helpers
# ----------------------------
function Write-Section([string]$Title) {
    Write-Host ""
    Write-Host ("=== " + $Title + " ===") -ForegroundColor Cyan
}

function Write-Pass([string]$Message) { Write-Host "[PASS] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
function Write-Fail([string]$Message) { Write-Host "[FAIL] $Message" -ForegroundColor Red }
function Write-Info([string]$Message) { Write-Host "[INFO] $Message" -ForegroundColor Gray }

function Assert-Admin {
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    if (-not $isAdmin) {
        throw "This script must be run as Administrator."
    }
}

# ----------------------------
# Configure helpers
# ----------------------------

function Set-NetworkProfilePrivate {
    Write-Section "Network Profile"
    $profiles = Get-NetConnectionProfile
    if (-not $profiles) {
        Write-Warn "No network connection profiles found."
        return
    }

    foreach ($p in $profiles) {
        if ($p.NetworkCategory -ne "Private") {
            Write-Info "Setting '{0}' ({1}) -> Private" -f $p.InterfaceAlias, $p.NetworkCategory
            Set-NetConnectionProfile -InterfaceIndex $p.InterfaceIndex -NetworkCategory Private
        } else {
            Write-Info "Already Private: '{0}'" -f $p.InterfaceAlias
        }
    }

    Write-Pass "Network profile configured."
}

function Enable-FirewallGroups {
    Write-Section "Firewall Groups (Discovery + Sharing)"
    # These groups are the standard Windows firewall rule collections for discovery and SMB sharing.
    Enable-NetFirewallRule -DisplayGroup "Network Discovery" | Out-Null
    Enable-NetFirewallRule -DisplayGroup "File and Printer Sharing" | Out-Null
    Write-Pass "Enabled firewall groups: Network Discovery; File and Printer Sharing."
}

function Ensure-Smb445RulePrivateOnly {
    Write-Section "Firewall Rule (SMB TCP 445)"
    $ruleName = "Allow SMB TCP 445"
    $existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue

    if (-not $existing) {
        Write-Info "Creating firewall rule '{0}' (Inbound TCP 445, Private only)" -f $ruleName
        New-NetFirewallRule `
            -DisplayName $ruleName `
            -Direction Inbound `
            -Protocol TCP `
            -LocalPort 445 `
            -Action Allow `
            -Profile Private `
            -Enabled True | Out-Null
        Write-Pass "Created '{0}' scoped to Private." -f $ruleName
    } else {
        Write-Info "Rule exists; enforcing Enabled=True and Profile=Private"
        Set-NetFirewallRule -DisplayName $ruleName -Enabled True -Profile Private | Out-Null
        Write-Pass "Updated '{0}' to Private only." -f $ruleName
    }
}

function Disable-Smb1 {
    Write-Section "SMB1 (Disable)"
    $feat = Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol
    Write-Info "Current SMB{1}Protocol state: {0}" -f $feat.State

    if ($feat.State -ne "Disabled") {
        # We do not force a reboot here. If a reboot is needed, we'll warn.
        Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart | Out-Null
        Write-Warn "SMB1Protocol was enabled and is now disabled (a reboot may be required on some systems)."
    } else {
        Write-Pass "SMB1Protocol already disabled."
    }
}

function Ensure-ServiceAutoRunning([string]$Name) {
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) {
        Write-Warn "Service '{0}' not found on this edition/build; skipping." -f $Name
        return
    }

    if ($svc.StartType -ne "Automatic") {
        Set-Service -Name $Name -StartupType Automatic
    }
    if ($svc.Status -ne "Running") {
        Start-Service -Name $Name
    }

    Write-Pass "Service '{0}' running (StartupType=Automatic)." -f $Name
}

function Ensure-CoreServices {
    Write-Section "Core Services (Discovery + SMB)"
    # Discovery publishing (shows up under File Explorer -> Network)
    Ensure-ServiceAutoRunning -Name "FDResPub"

    # Function Discovery Provider Host exists on most client SKUs; may be absent on some server builds/roles.
    Ensure-ServiceAutoRunning -Name "FDHost"

    # SMB server/client services
    Ensure-ServiceAutoRunning -Name "LanmanServer"
    Ensure-ServiceAutoRunning -Name "LanmanWorkstation"
}

function Enable-Rdp {
    Write-Section "Remote Desktop (Enable)"
    # 1) Enable RDP connections (registry)
    Set-ItemProperty `
        -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" `
        -Name "fDenyTSConnections" `
        -Value 0
    Write-Pass "Registry updated: fDenyTSConnections=0 (RDP enabled)."

    # 2) Ensure RDP service is running
    Ensure-ServiceAutoRunning -Name "TermService"

    # 3) Enable firewall group rules for Remote Desktop
    Enable-NetFirewallRule -DisplayGroup "Remote Desktop" | Out-Null
    Write-Pass "Enabled firewall group: Remote Desktop."

    # Optional hardening: ensure enabled RDP rules are not exposed on Public
    # Many default rules are already profile-scoped; we enforce Private-only on any enabled rules to match your SMB approach.
    try {
        $rdpRules = Get-NetFirewallRule -DisplayGroup "Remote Desktop" -ErrorAction Stop
        $enabledRules = $rdpRules | Where-Object { $_.Enabled -eq "True" }
        foreach ($r in $enabledRules) {
            # Set to Private explicitly to avoid accidental exposure if a network flips to Public.
            Set-NetFirewallRule -Name $r.Name -Profile Private | Out-Null
        }
        Write-Pass "Remote Desktop firewall rules enforced to Private profile."
    } catch {
        Write-Warn "Could not enforce Remote Desktop rules to Private only: $($_.Exception.Message)"
    }
}

function Create-TestShare([string]$Path, [string]$Name) {
    Write-Section "Optional Test Share"
    # NOTE: This is optional and convenience-only. It is not required for discovery or hostname resolution.
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Info "Creating folder: {0}" -f $Path
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }

    $existingShare = Get-SmbShare -Name $Name -ErrorAction SilentlyContinue
    if ($existingShare) {
        Write-Info "Share '{0}' already exists; leaving as-is." -f $Name
        return
    }

    Write-Info "Creating SMB share '{0}' at '{1}'" -f $Name, $Path
    New-SmbShare -Name $Name -Path $Path -FullAccess "Administrators" | Out-Null
    Write-Pass "Share created: \\{0}\{1}" -f $env:COMPUTERNAME, $Name

    # Safe, locale-independent NTFS ACLs using SID for Authenticated Users.
    # Admins: Full control, Authenticated Users: Modify (typical for a simple lab share)
    Write-Info "Applying NTFS permissions to '{0}'" -f $Path
    cmd /c "icacls `"$Path`" /grant `"Administrators:(OI)(CI)F`" /T /C" | Out-Null
    cmd /c "icacls `"$Path`" /grant `"*S-1-5-11:(OI)(CI)M`" /T /C" | Out-Null
    Write-Pass "NTFS permissions applied (Admins=F, Authenticated Users=M)."
}

# ----------------------------
# Verification (read-only)
# ----------------------------

function Verify-NetworkProfile {
    Write-Section "Verify: Network Profile"
    $profiles = Get-NetConnectionProfile
    $nonPrivate = $profiles | Where-Object { $_.NetworkCategory -ne "Private" }
    if ($nonPrivate) {
        Write-Fail ("Some adapters are not Private: " + ($nonPrivate | ForEach-Object { "$($_.InterfaceAlias)=$($_.NetworkCategory)" } -join ", "))
        return $false
    }
    Write-Pass "All active network profiles are Private."
    return $true
}

function Verify-Smb1 {
    Write-Section "Verify: SMB1"
    $feat = Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol
    if ($feat.State -eq "Disabled") {
        Write-Pass "SMB1Protocol is Disabled."
        return $true
    }
    Write-Warn "SMB{1}Protocol is {0}. Recommended: Disabled." -f $feat.State
    return $false
}

function Verify-Smb445Rule {
    Write-Section "Verify: SMB TCP 445 Firewall Rule"
    $rule = Get-NetFirewallRule -DisplayName "Allow SMB TCP 445" -ErrorAction SilentlyContinue
    if (-not $rule) {
        Write-Fail "Firewall rule 'Allow SMB TCP 445' not found."
        return $false
    }

    if ($rule.Enabled -ne "True") {
        Write-Fail "Firewall rule 'Allow SMB TCP 445' exists but is not enabled."
        return $false
    }

    if ($rule.Profile -ne "Private") {
        Write-Warn "Firewall rule 'Allow SMB TCP 445' profile is '{0}'. Recommended: Private." -f $rule.Profile
        # still treat as failure because your goal is Private-only
        return $false
    }

    Write-Pass "SMB TCP 445 inbound allowed and scoped to Private."
    return $true
}

function Verify-Services {
    Write-Section "Verify: Core Services"
    $ok = $true

    foreach ($name in @("FDResPub","LanmanServer","LanmanWorkstation")) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $svc) {
            Write-Fail "Service '{0}' not found." -f $name
            $ok = $false
            continue
        }
        if ($svc.Status -ne "Running") {
            Write-Fail "Service '{0}' is not running (Status={1})." -f $name, $svc.Status
            $ok = $false
        } else {
            Write-Pass "Service '{0}' is running." -f $name
        }
    }

    # FDHost may not exist on all systems; warn only.
    $fdhost = Get-Service -Name "FDHost" -ErrorAction SilentlyContinue
    if (-not $fdhost) {
        Write-Warn "Service 'FDHost' not found (this is OK on some editions)."
    } elseif ($fdhost.Status -ne "Running") {
        Write-Warn "Service 'FDHost' exists but is not running (Status={0})." -f $fdhost.Status
    } else {
        Write-Pass "Service 'FDHost' is running."
    }

    return $ok
}

function Verify-Rdp {
    Write-Section "Verify: RDP"
    $ok = $true

    # Registry switch
    $deny = (Get-ItemProperty -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -ErrorAction SilentlyContinue).fDenyTSConnections
    if ($deny -eq 0) {
        Write-Pass "RDP enabled (fDenyTSConnections=0)."
    } else {
        Write-Fail "RDP appears disabled (fDenyTSConnections={0})." -f $deny
        $ok = $false
    }

    # TermService
    $term = Get-Service -Name "TermService" -ErrorAction SilentlyContinue
    if (-not $term) {
        Write-Fail "TermService not found."
        $ok = $false
    } elseif ($term.Status -ne "Running") {
        Write-Fail "TermService not running (Status={0})." -f $term.Status
        $ok = $false
    } else {
        Write-Pass "TermService is running."
    }

    # Firewall rules (Remote Desktop group)
    try {
        $rules = Get-NetFirewallRule -DisplayGroup "Remote Desktop" -ErrorAction Stop
        $enabled = $rules | Where-Object { $_.Enabled -eq "True" }
        if (-not $enabled) {
            Write-Fail "No enabled firewall rules found in group 'Remote Desktop'."
            $ok = $false
        } else {
            # Ensure none of the enabled rules are exposed to Public profile
            $publicEnabled = $enabled | Where-Object { $_.Profile -match "Public" }
            if ($publicEnabled) {
                Write-Fail "Some enabled Remote Desktop firewall rules are scoped to Public (not recommended)."
                $ok = $false
            } else {
                Write-Pass "Remote Desktop firewall rules enabled and not exposed to Public."
            }
        }
    } catch {
        Write-Fail "Could not query firewall group 'Remote Desktop': $($_.Exception.Message)"
        $ok = $false
    }

    # TCP 3389 listener (local)
    try {
        $tnc = Test-NetConnection -ComputerName $env:COMPUTERNAME -Port 3389 -WarningAction SilentlyContinue
        if ($tnc.TcpTestSucceeded) {
            Write-Pass "TCP 3389 is listening locally."
        } else {
            Write-Fail "TCP 3389 is NOT listening locally."
            $ok = $false
        }
    } catch {
        Write-Fail "Could not test TCP 3389 locally: $($_.Exception.Message)"
        $ok = $false
    }

    return $ok
}


function Rollback-State {
    Write-Section "Rollback"
    Write-Info "Rollback disables exposures enabled by this script. It does NOT re-enable SMB1 and does NOT force the network profile back to Public."

    # Do not change network profile automatically (unknown prior state)
    Write-Info "Network profile unchanged (prior state is unknown)."

    # Disable Network Discovery + File and Printer Sharing firewall groups
    try {
        Disable-NetFirewallRule -DisplayGroup "Network Discovery" -ErrorAction Stop | Out-Null
        Write-Pass "Disabled firewall group: Network Discovery"
    } catch {
        Write-Warn ("Could not disable firewall group 'Network Discovery': {0}" -f $_.Exception.Message)
    }

    try {
        Disable-NetFirewallRule -DisplayGroup "File and Printer Sharing" -ErrorAction Stop | Out-Null
        Write-Pass "Disabled firewall group: File and Printer Sharing"
    } catch {
        Write-Warn ("Could not disable firewall group 'File and Printer Sharing': {0}" -f $_.Exception.Message)
    }

    # Disable custom SMB rule if present (do not delete)
    try {
        $rule = Get-NetFirewallRule -DisplayName "Allow SMB TCP 445" -ErrorAction SilentlyContinue
        if ($rule) {
            Disable-NetFirewallRule -DisplayName "Allow SMB TCP 445" -ErrorAction Stop | Out-Null
            Write-Pass "Disabled firewall rule: Allow SMB TCP 445"
        } else {
            Write-Info "Custom SMB rule 'Allow SMB TCP 445' not found; nothing to disable"
        }
    } catch {
        Write-Warn ("Could not disable SMB rule 'Allow SMB TCP 445': {0}" -f $_.Exception.Message)
    }

    # SMB1 stays disabled (security)
    Write-Info "SMB1 remains disabled (intentional)."

    # Disable RDP (registry + firewall group). Do NOT disable services.
    try {
        Set-ItemProperty -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -Value 1 -ErrorAction Stop
        Write-Pass "Disabled RDP via registry (fDenyTSConnections=1)."
    } catch {
        Write-Warn ("Could not disable RDP via registry: {0}" -f $_.Exception.Message)
    }

    try {
        Disable-NetFirewallRule -DisplayGroup "Remote Desktop" -ErrorAction Stop | Out-Null
        Write-Pass "Disabled firewall group: Remote Desktop"
    } catch {
        Write-Warn ("Could not disable firewall group 'Remote Desktop': {0}" -f $_.Exception.Message)
    }

    # Shares are not removed automatically
    try {
        $share = Get-SmbShare -Name $TestShareName -ErrorAction SilentlyContinue
        if ($share) {
            Write-Warn ("Share '{0}' exists. Rollback does not delete SMB shares. Remove manually if desired." -f $TestShareName)
        }
    } catch {
        # ignore
    }

    Write-Pass "Rollback complete."
    return $true
}

function Verify-All {
    Write-Section "Verification Summary"
    $results = [ordered]@{}

    $results.NetworkProfile = Verify-NetworkProfile
    $results.SMB1          = Verify-Smb1
    $results.SMB445Rule    = Verify-Smb445Rule
    $results.Services      = Verify-Services

    # RDP verification is always shown because it helps diagnose hostname RDP readiness.
    $results.RDP           = Verify-Rdp

    Write-Section "Final RDP Readiness Summary"
    if ($results.RDP) {
        Write-Pass "RDP READY: enabled, TermService running, firewall ok, and TCP 3389 listening."
    } else {
        Write-Warn "RDP NOT fully ready. Review the failures above."
    }

    $allOk = ($results.Values | Where-Object { $_ -eq $false } | Measure-Object).Count -eq 0
    if ($allOk) {
        Write-Pass "Overall: system is in the desired state."
    } else {
        Write-Warn "Overall: one or more checks failed. See above."
    }

    return $allOk
}

# ----------------------------
# Main
# ----------------------------

try {
    Assert-Admin

    if ($VerifyOnly) {
        [void](Verify-All)
        exit 0
    }

    if ($Configure) {
        Set-NetworkProfilePrivate
        Enable-FirewallGroups
        Ensure-Smb445RulePrivateOnly
        Disable-Smb1
        Ensure-CoreServices

        if (-not $SkipRdp) {
            Enable-Rdp
        } else {
            Write-Section "Remote Desktop (Skipped)"
            Write-Warn "SkipRdp specified: RDP enablement not modified."
        }

        if ($CreateTestShare) {
            Create-TestShare -Path $TestSharePath -Name $TestShareName
        }

        if ($Verify) {
            $ok = Verify-All
            if (-not $ok) { exit 1 }
        }

        exit 0
    }

    
    if ($Rollback) {
        [void](Rollback-State)

        if ($Verify) {
            $ok = Verify-All
            if (-not $ok) { exit 1 }
        }

        exit 0
    }

throw "No action specified. Use -Configure (optionally -Verify), -VerifyOnly, or -Rollback (optionally -Verify)."
} catch {
    Write-Fail $_.Exception.Message
    exit 1
}