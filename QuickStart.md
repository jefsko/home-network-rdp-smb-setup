# Quick Start Guide — HomeNetwork_RDP_SMB_Setup.ps1

## 1) What this script does (summary)
When run as **Admin**, it configures a Windows machine to behave nicely on a **private/home LAN** by:

- Setting the active network profile to **Private** (where applicable)
- Enabling **Network Discovery** + **File and Printer Sharing**
- Ensuring **SMB file sharing (TCP 445 inbound)** is allowed **only on Private**
- Ensuring **SMB1 is disabled**
- Ensuring core discovery/SMB services are running
- Enabling **RDP** (unless you tell it not to), enabling the built-in **Remote Desktop** firewall group, and enforcing those RDP firewall rules to **Private only**
- Optionally creating a **test SMB share** (share name `Public` by default) so you can immediately browse `\\HOSTNAME\Public`
- Verifying everything and printing a “ready” summary (including RDP readiness)

This directly supports your goals:
- **See PCs under Network in File Explorer**
- **Ping/RDP by hostname**
- **Access SMB shares by hostname** (ex: `\\alderaan\Public`)

---

## 2) Parameters (required/optional)

### Action parameters (you must choose one of these)
- **`-Configure`** *(required for making changes)*  
  Applies the configuration steps.

- **`-VerifyOnly`** *(no changes)*  
  Only checks the current state and prints PASS/WARN/FAIL.

- **`-Rollback`** *(undo exposures)*  
  Disables discovery/sharing firewall groups, disables the custom SMB rule (if present), and disables RDP (registry + firewall). Rollback does **not** re-enable SMB1 and does **not** force the network profile back to Public.

### Optional behavior parameters
- **`-Verify`** *(only meaningful with `-Configure`)*  
  After configuring, immediately runs verification and exits non-zero if something fails.

- **`-SkipRdp`** *(optional)*  
  Skips enabling/configuring Remote Desktop (RDP). The rest still runs.

- **`-CreateTestShare`** *(optional; only runs with `-Configure`)*  
  Creates a local folder and shares it over SMB for quick testing.

- **`-TestSharePath <string>`** *(optional; with `-CreateTestShare`)*  
  Default: `C:\Public` (script will create it if missing).

- **`-TestShareName <string>`** *(optional; with `-CreateTestShare`)*  
  Default: `Public` (the SMB share name you browse to as `\\HOST\Public`).

---

## 3) Sample command lines (recommended runs)

### First run on a new machine (most common)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -Verify
```

### First run + create an SMB test share
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -CreateTestShare -Verify
```

### Configure without touching RDP (SMB + discovery only)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -SkipRdp -Verify
```

### Later / repeat runs (health check)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -VerifyOnly
```

### Rollback (undo exposures)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Rollback -Verify
```

---

## 4) Do you need to run it once or multiple times?
- **Once is usually enough** to set the machine up.
- Running it again is **optional**, but useful for:
  - confirming nothing drifted (updates, policy changes, network profile flips)
  - quickly diagnosing why Network discovery or RDP “suddenly stopped working”

So: **run once to configure**, then **run anytime to verify**.

---

## 5) Manual “do what the script does” checklist (PowerShell commands)

> Run these in **elevated PowerShell** (“Run as administrator”).

### A) Set network profile to Private
```powershell
Get-NetConnectionProfile
Set-NetConnectionProfile -InterfaceIndex <INDEX> -NetworkCategory Private
```

### B) Enable discovery + sharing firewall groups
```powershell
Enable-NetFirewallRule -DisplayGroup "Network Discovery"
Enable-NetFirewallRule -DisplayGroup "File and Printer Sharing"
```

### C) SMB: allow TCP 445 inbound on Private only
**Option 1 (preferred): modify existing SMB rules** (safer than creating new ones)
```powershell
Get-NetFirewallRule -DisplayGroup "File and Printer Sharing" | `
  Where-Object { $_.Enabled -eq 'True' } | `
  Set-NetFirewallRule -Profile Private
```

**Option 2 (custom rule approach): create your own** (what your script can do for SMB)
```powershell
New-NetFirewallRule -DisplayName "Allow SMB TCP 445" -Direction Inbound -Action Allow -Protocol TCP -LocalPort 445 -Profile Private
```

### D) Ensure SMB1 is disabled
```powershell
Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart
```

### E) Ensure core services are running
```powershell
Set-Service FDResPub -StartupType Automatic
Start-Service FDResPub

Set-Service LanmanServer -StartupType Automatic
Start-Service LanmanServer

Set-Service LanmanWorkstation -StartupType Automatic
Start-Service LanmanWorkstation
```
*(Some editions won’t have FDHost — that’s why the script warns/continues.)*

### F) Enable RDP + firewall rules (Private profile)
```powershell
Set-ItemProperty -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -Value 0
Enable-NetFirewallRule -DisplayGroup "Remote Desktop"
Get-NetFirewallRule -DisplayGroup "Remote Desktop" | Set-NetFirewallRule -Profile Private
```

### G) Verification commands (quick checks)
```powershell
# Network profile:
Get-NetConnectionProfile | Select-Object Name,InterfaceAlias,NetworkCategory

# SMB1 state:
Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol | Select-Object FeatureName,State

# Your custom SMB rule (if you used one):
Get-NetFirewallRule -DisplayName "Allow SMB TCP 445" | Select-Object DisplayName,Enabled,Profile,Direction,Action

# RDP service:
Get-Service TermService

# RDP firewall rules:
Get-NetFirewallRule -DisplayGroup "Remote Desktop" | Select-Object DisplayName,Enabled,Profile

# Is RDP port listening:
Get-NetTCPConnection -LocalPort 3389 -State Listen
```

---

## One common “first run” gotcha: script execution policy
If you see *“running scripts is disabled on this system”*, the usual fix (per-user) is:

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

(Then re-run the script. This does **not** lower policy for the whole machine.)
