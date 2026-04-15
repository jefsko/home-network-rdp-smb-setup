# Home Network Discovery + SMB + RDP — One‑Page Cheat Sheet

## What This Does (TL;DR)
Configures a Windows machine for **safe home‑network access**:
- Hostname resolution (ping / RDP by name)
- Network discovery visibility
- SMB file sharing (TCP 445) **Private only**
- Remote Desktop enabled **Private only**
- SMB1 explicitly disabled
- Verification built in

---

## Recommended Usage

### First run (setup + verify)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Configure -Verify
```

### Subsequent checks (no changes)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -VerifyOnly
```

### Rollback (undo exposures)
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -Rollback -Verify
```

---

## What Gets Configured

- Network profile → **Private**
- Firewall groups:
  - Network Discovery
  - File and Printer Sharing
  - Remote Desktop (Private only)
- SMB TCP 445 inbound → **Private only**
- SMB1 → **Disabled**
- Required services:
  - FDResPub
  - LanmanServer
  - LanmanWorkstation
  - TermService (RDP)

---

## Quick Manual Checks

```powershell
# Network profile
Get-NetConnectionProfile

# SMB1 state
Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol

# SMB firewall rule
Get-NetFirewallRule -DisplayName "Allow SMB TCP 445"

# RDP service
Get-Service TermService

# RDP firewall rules
Get-NetFirewallRule -DisplayGroup "Remote Desktop"

# Test listening ports
netstat -an | findstr 445
netstat -an | findstr 3389
```

---

## Expected Result
- Machine appears under **Network** in File Explorer
- `ping hostname` works
- `mstsc hostname` works
- No SMB or RDP exposure on Public networks

---

## Safe to Re‑run?
✔ Yes — script is **idempotent**

---

## Rollback Notes
- Rollback disables discovery/sharing firewall groups, disables the custom SMB 445 rule (if present), and disables Remote Desktop.
- Rollback does **not** re-enable SMB1.
- Rollback does **not** force the network profile back to Public.
