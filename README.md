# Codex Desktop Backup Manager

Created by **[Mark Jommer](https://portfolio.jopy.dev)** · [Original repository](https://github.com/Jopy-Dev/codex-desktop-backup) · [Apache License 2.0](LICENSE)

Windows utility for local Codex user data, selective restore, soft and hard reset, and optional private GitHub Releases. Unofficial. Based on Claude Desktop Backup Manager by [Mark Jommer](https://github.com/Jopy-Dev/claude-desktop-backup), licensed under Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

## Credit and redistribution

Copyright 2026 Mark Jommer. When distributing copies or derivative works, include the [license](LICENSE), retain applicable source notices, mark modified files, and preserve relevant attribution from [NOTICE](NOTICE) as described in Section 4. This applies to covered forks, ports, and AI-assisted adaptations. Please include the following credit in your README or About screen.

> Based on [Codex Desktop Backup Manager](https://github.com/Jopy-Dev/codex-desktop-backup) by [Mark Jommer](https://portfolio.jopy.dev), licensed under Apache-2.0.

See [AGENTS.md](AGENTS.md) for instructions for AI coding assistants.

## Start

Open [START-HERE.txt](START-HERE.txt) before closing Codex. Launch Codex-Backup-Manager.cmd or Codex.cmd. The launcher uses the standalone PowerShell 7 installation under Program Files. Use a trusted local NTFS folder and your usual Windows account. Extract a distribution ZIP before use.

**Menu change** — 2 restores, 3 resets settings, 4 resets and requests sign-out. Legacy raw backups are disabled because they can contain sign-in data.

| Menu | Action | Behavior |
|---|---|---|
| 1 | Backup | Named, dated ZIP. Optional upload |
| 2 | Restore | Select PC or online archive, Merge or Replace, then categories |
| 3 | Soft Reset | Moves managed customizations aside. Leaves account storage alone |
| 4 | Hard Reset | Also moves managed caches and logs aside and calls the bundled CLI logout command |
| 5 | Upload | Select unpublished local ZIPs for a private GitHub repository |
| 6 | Online setup | Check gh and offer to create a private repository |
| 7 | Verify | Recheck manifest membership, size and SHA-256 |
| 8 | History | Last 100 local events, including errors |
| 9 | Extract | Verify and unpack into a new private folder for inspection |

## Command line

~~~powershell
.\Codex-Backup-Manager.cmd -Action Status -NoOnline
.\Codex-Backup-Manager.cmd -Action Backup -Label before-update -NoOnline
.\Codex-Backup-Manager.cmd -Action Backup -SettingsOnly -Label settings
.\Codex-Backup-Manager.cmd -Action Backup -Full -Keep 5
.\Codex-Backup-Manager.cmd -Action List
.\Codex-Backup-Manager.cmd -Action Verify -Latest -NoOnline
.\Codex-Backup-Manager.cmd -Action Extract -Latest -NoOnline
.\Codex-Backup-Manager.cmd -Action Restore -Latest -Parts Instructions,Skills -Mode Merge -DryRun
.\Codex-Backup-Manager.cmd -Action SoftReset -KeepSessions -DryRun
.\Codex-Backup-Manager.cmd -Action HardReset -DropSessions -DryRun
.\Codex-Backup-Manager.cmd -Action History
~~~

- Backup accepts Label, Full, Keep, Upload and AllowRunning. Live snapshots are for inspection only. Full adds managed caches and logs. Keep prunes older ordinary local archives only after PRUNE confirmation. Safety archives are retained. Default retention is unlimited.
- SettingsOnly backs up Instructions, Settings and Skills while Codex is open. It rechecks each source hash. Even an All restore from this format can only affect those three categories. Use version 2.1 or later for these archives. Restoring still requires Codex to be closed.
- Restore accepts BackupFile, Latest, Parts, Mode, NoOnline and DryRun. Replace removes extra managed files in each chosen category even when that category has zero archived files. Merge overwrites matching files and retains extras. Avoid mixing database generations. Use Replace for sessions. ExtractTo requires a new folder with the Extract action.
- Reset accepts KeepSessions or DropSessions and ClearCaches (alias PurgeRuntime). Caches are optional for soft reset and included in hard reset. Installed Windows packages, updater staging, bundled runtimes and browser profiles are outside the reset policy. Hard reset delegates sign-out to the packaged Codex CLI. Check the Desktop account separately. It does not revoke other devices or guarantee browser logout.
- DryRun restricts planning to local data. Every actual reset or restore needs typed confirmation and an offline safety ZIP. No Force or NoSafetyBackup override. Exit codes for direct actions are 0 success, 1 failure and 2 cancelled.
- Use the full launcher filename in terminals. In this directory the Codex.cmd shortcut can shadow the CLI.

## Managed scope

The current file policy is in [CodexBackup.Common.ps1](scripts/CodexBackup.Common.ps1). Only recognized regular files are managed. Shared .agents data may affect other tools. The default Windows profile is required. Custom CODEX_HOME paths are refused.

| Category | Examples |
|---|---|
| Instructions | Global AGENTS.md and AGENTS.override.md |
| Settings | config.toml, rules, hooks, prompts, automations, keybindings |
| Skills | User skills under .codex and .agents, shared skill lock |
| Plugins | User plugins, selected plugin caches, agents, commands, extensions |
| Sessions | Active and archived transcripts, attachments, memories, indexes and known local databases |
| Desktop | Global state, pets, package Preferences, sidebar configuration, overlay state |
| Other | Generated images, visualizations, dictation history, suggestions, and caches for Full archives |

Both resets keep generated work. Keeping sessions also preserves the global state files, so some UI settings can remain. Project-specific files, Windows application installations, system skills, browser storage, recognized credential files, configuration outside the allowlist, empty directories, file permissions and alternate data streams are outside the archive contract. Links in managed scope and access failures stop normal operation. Existing permissions on source folders are never relaxed.

## Safety and recovery

### Account privacy in 2.2.0

Sign in directly through Codex on each new PC. Restore leaves the destination account alone. Backup never queries the OS credential store. Known auth files, browser storage, browser caches and cookies are excluded, including in Full and automatic safety copies. Legacy raw profile backup and restore are disabled.

The manager scans for recognizable login material before writing entries, then checks archives before upload, extraction and restore. A match excludes that file and related SQLite sidecars. Reset and Replace preserve these groups. Filtered archives require 2.2.0 or newer. Warnings identify counts, not credential values. A successful backup can therefore omit conversations, databases or settings.

Detection is heuristic. Arbitrary pasted secrets, encoded data and nested archives can escape detection. Do not share a ZIP or use it as a way to grant access to Codex. Older copies of the utility and earlier archives are unchanged.

- An archive contains _manifest.json and relative file paths. ZIP verification checks the recorded bytes. It cannot establish who created an archive. Restore only trusted archives. Configuration, hooks and skills may run code when Codex starts.
- Keep Backups private. New archives and recovery directories are restricted to the current user. ZIPs are unencrypted. Settings, databases, attachments, logs and conversations can contain private data or embedded secrets despite file exclusions. Review before sharing. Never commit backups or cloud.json.
- A process check and source inventory comparison protect offline backups. No atomic filesystem snapshot is taken. Keep Codex and other writers closed. A partial ZIP is unfinished. Leave free space for the uncompressed source plus 512 MiB on the backup drive and the extracted selection on the profile drive.
- Changes move original files into %USERPROFILE%\CodexRecovery-<id>\original. The utility records plan.json and attempts reverse moves after a file operation failure. After interruption, keep Codex closed and inspect the recovery directory and corresponding pre-operation ZIP. Use Restore with that ZIP for managed data. A hard logout cannot be undone from a backup. Recovery folders remain until manually reviewed and removed.
- See [LEGACY.txt](LEGACY.txt) for older raw archives. Keep them offline and private.

## Optional online storage

The menu checks gh status unless NoOnline is selected. OnlineSetup checks the current gh identity and requires CREATE before creating a private repository named codex-desktop-backup-files. An optional cloud.json next to the launcher can specify {"repo":"owner/name"}. Each upload needs UPLOAD confirmation. Transfers use one GitHub Release per backup, split at 1900 MiB, with a maximum of 999 parts. The manager compares published metadata and requires the release checksum on download. Drafts are ignored. Inspect interrupted releases on GitHub before retrying. No automatic remote deletion or scheduled upload.

## Validation and sources

Verified 2026-12 against the observed Windows package 26.1209.5187.0, bundled CLI 0.177.4, standalone PowerShell 7.5.5 / .NET 9 and gh 2.89.0. File layout is an installation observation. Recheck after updates. Run tests\Test-Manager.ps1 using PowerShell 7.5+ for isolated profiles, fault injection and mocked cloud and logout actions. Tests retain synthetic files in a private temporary directory. Live login persistence, real hard reset and real private GitHub transfers require separate owner-controlled validation.

- [OpenAI authentication](https://developers.openai.com/codex/auth) and [CLI logout](https://developers.openai.com/codex/cli/reference)
- [Codex home and configuration](https://developers.openai.com/codex/config-advanced)
- [.NET ZIP archives](https://learn.microsoft.com/dotnet/api/system.io.compression.ziparchive?view=net-9.0) and [private directory creation](https://learn.microsoft.com/dotnet/api/system.io.filesystemaclextensions.createdirectory?view=net-9.0)
- GitHub CLI [repo create](https://cli.github.com/manual/gh_repo_create), [release create](https://cli.github.com/manual/gh_release_create), [release download](https://cli.github.com/manual/gh_release_download), [API](https://cli.github.com/manual/gh_api)
