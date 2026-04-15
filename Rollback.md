# Rollback / Undo Guide

This section explains how to **undo** changes made by the script.

> ⚠️ Only undo what you explicitly want reversed.

---

## Set Network Profile Back to Public

```powershell
Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Public
```

---

## Disable Network Discovery & File Sharing

```powershell
Disable-NetFirewallRule -DisplayGroup "Network Discovery"
Disable-NetFirewallRule -DisplayGroup "File and Printer Sharing"
```

---

## Disable SMB Firewall Rule

```powershell
Disable-NetFirewallRule -DisplayName "Allow SMB TCP 445"
```

---

## Re‑Enable SMB1 (NOT RECOMMENDED)

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol
```

⚠️ **Strongly discouraged unless required for legacy devices**

---

## Disable Remote Desktop

```powershell
Set-ItemProperty `
  -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" `
  -Name "fDenyTSConnections" `
  -Value 1
```

```powershell
Disable-NetFirewallRule -DisplayGroup "Remote Desktop"
```

---

## Stop RDP Service (Optional)

```powershell
Stop-Service TermService
Set-Service TermService -StartupType Disabled
```

---

## Verify Current State

```powershell
Get-NetConnectionProfile
Get-NetFirewallRule -DisplayGroup "Remote Desktop"
Get-Service TermService
```

---

## Recommendation

Instead of manual rollback, prefer:
```powershell
.\HomeNetwork_RDP_SMB_Setup.ps1 -VerifyOnly
```

This confirms current state **without changing anything**.
