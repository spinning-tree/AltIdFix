# AltIdFix

A lightweight, read-only IdFix alternative for Microsoft 365 directory synchronization. It scans Active Directory for the values that break a sync to Microsoft 365 (duplicate or invalid `mail`, `proxyAddresses`, `sAMAccountName` and UPN values) and lists them in a single window.

> **Not affiliated with or endorsed by Microsoft.** IdFix is a Microsoft tool. AltIdFix is an independent project with no relation to it.
>
> Microsoft deprecated IdFix as of June 30, 2026 and archived its repository ([microsoft/idfix](https://github.com/microsoft/idfix)). It receives no further fixes or support.

## Why

Before syncing an on-premises domain with Microsoft 365 (Entra Connect), some attribute values have to be clean. Duplicates, characters such as `ñ`, spaces or a non-routable UPN suffix make individual objects fail to sync. AltIdFix answers one question quickly: "what do I have to fix before I start the sync?"

- One window, one **Scan** button. No configuration files.
- Shows **only problems**. A clean directory shows "OK".
- **Read-only.** It never writes to AD.
- No install, no dependencies beyond the Active Directory PowerShell module.

## Features

- Pick an OU from a dropdown filled from your domain, or scan the entire domain.
- Optional filter to scan enabled accounts only (on by default).
- Progress bar while scanning.
- Warning for users that have no `mail` address.
- Export the errors to CSV.

## AltIdFix vs IdFix

|  | IdFix | AltIdFix |
|---|---|---|
| Status | Deprecated (June 30, 2026), repository archived | Maintained |
| Edits AD from the tool | Yes, edit and apply in the grid | No, read-only |
| Duplicate `mail` and `proxyAddresses` checks | Yes | Yes |
| Missing `displayName` check | Yes | No |
| Interface | Grid with per-object edit | One window, errors only |

AltIdFix also checks non-routable UPN suffixes and lists users without a `mail` address. This table doesn't compare those two points with IdFix.

IdFix could apply fixes from the tool. AltIdFix is a smaller, maintained tool for a quick pre-sync check: it reports the problems and leaves the fixes to you.

## Requirements

- Windows 10/11 or Windows Server, with Windows PowerShell 5.1 (included in Windows).
- The Active Directory PowerShell module (RSAT).
- A machine joined to the domain (a domain controller works).
- A standard domain user is enough in most environments, since it only reads attributes.

Install RSAT if the module is missing:

```powershell
# Windows 10/11
Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
```

```powershell
# Windows Server
Install-WindowsFeature RSAT-AD-PowerShell
```

## Usage

1. Download the repository (**Code > Download ZIP**) and extract it.
2. Double-click `AltIdFix.cmd`.
3. Choose an OU, leave **Enabled only** checked if you want to skip disabled accounts, and click **Scan**.

To run it from a PowerShell console instead:

```powershell
.\src\Start-AltIdFix.ps1
```

If Windows SmartScreen warns about `AltIdFix.cmd` on first run, choose **More info > Run anyway**. The file is a plain text launcher: open it and read it before running it.

## What it checks

| Type | What it detects |
|---|---|
| Duplicate | The same `sAMAccountName`, `mail` or `proxyAddresses` value on more than one user. A `mail` that matches another user's `proxyAddresses` is also reported |
| Invalid char | Non-ASCII characters (`ñ`, accents) or spaces in `mail`, `proxyAddresses` and `userPrincipalName` |
| UPN suffix | Suffix that is not routable (`.local`, `.internal`, `.lan`, no dot...) |
| Length | `sAMAccountName` longer than 20 characters |
| Format | `mail` or UPN without exactly one `@`; `proxyAddresses` entries without a prefix such as `smtp:` |

Values are compared in lowercase and without the `smtp:` prefix. The same address repeated on one user is not a duplicate.

Not an error, but shown as a warning: users with an empty `mail` attribute.

## Limitations

- Scans one domain at a time. `sAMAccountName` duplicates can't exist inside a domain (AD prevents them), so this check only matters across domains and is not covered.
- Users only: no groups, contacts or computers.
- Does not check whether a UPN already exists in Microsoft 365 (see the roadmap).
- Reports problems but does not fix them.

## Roadmap

- Check against Microsoft 365 (Microsoft Graph) that the UPN does not already exist, comparing by `onPremisesImmutableId` so already-synced users are not flagged.
- Optionally fill an empty `mail` with `sAMAccountName@<your M365 domain>`, with dry-run, a CSV backup before writing and duplicate checks on the generated address.
- Optionally ship a signed `.exe` in GitHub Releases.

## Project structure

```
AltIdFix/
  AltIdFix.cmd            # double-click launcher
  src/
    Start-AltIdFix.ps1    # entry point
    Core.psm1             # reading, normalization and checks (no UI)
    Gui.ps1               # WPF window logic
    Gui.xaml              # window layout
```

## Contributing

Issues and pull requests are welcome. Please keep the tool simple: one window, errors only, read-only by default.

## Acknowledgments

Designed and tested by the repository owner. The code was written with [Claude](https://claude.com/claude-code), an AI assistant by Anthropic.

## License

MIT. See the `LICENSE` file.
