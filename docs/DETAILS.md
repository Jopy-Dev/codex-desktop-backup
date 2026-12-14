# Codex Desktop Backup Manager technical guide

Start with the [quick start](../README.md). This reference covers version 2.4.0 for Windows.

## 1. Menu and command line

The menu shows the last recorded operation, the local archive count, the latest filename and size, whether Codex is running, and optional GitHub status. The sign-in indicator checks for a local file. It cannot validate a session with OpenAI. A missing file can also mean credentials are stored elsewhere.

Run commands from PowerShell in the extracted project directory. Use `-?` for command syntax. The six menu actions are Backup, Restore, SoftReset, HardReset, Upload and OnlineSetup. Status, List, History, Verify and Extract are also available directly.

```powershell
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
```

Direct commands return 0 on success, 1 on failure and 2 on cancellation. The interactive menu stays open after an action. History shows up to 100 recent event records. List shows only local manager ZIPs. DryRun is local-only and available for restore and both resets.

## 2. Project files

| File | Responsibility |
|---|---|
| [Codex-Backup-Manager.cmd](../Codex-Backup-Manager.cmd) | Single Windows launcher. Starts PowerShell without loading user profiles. |
| [CodexManager.ps1](../scripts/CodexManager.ps1) | Status, menu, direct actions, confirmations and operation lock. |
| [CodexBackup.Common.ps1](../scripts/CodexBackup.Common.ps1) | Profile discovery, file rules, private folders, process checks and event log. Loads the other engines. |
| [Backup-Codex.ps1](../scripts/Backup-Codex.ps1) | Screening, archive creation, verification, extraction and retention. |
| [Restore-Codex.ps1](../scripts/Restore-Codex.ps1) | Local and online selection, planning, staging and reversal of file moves. |
| [Reset-Codex.ps1](../scripts/Reset-Codex.ps1) | Reset scope, session choices and hard-reset logout. |
| [CodexCloud.ps1](../scripts/CodexCloud.ps1) | Private repository checks, GitHub Releases, transfers and reassembly. |

On upgrade, extract the new version into a fresh folder. Copy only your trusted manager ZIPs and history into the private `Backups` folder after opening the menu once. Keep old archives and scripts separate.

The launcher and scripts run directly. There is no build step. Keep the scripts together. The manager creates `Backups\` locally. Archive data, `history.jsonl`, `utility.lock`, optional `cloud.json` and the maintainer's tests are outside the public distribution.

## 3. File locations and categories

| Archive root | Windows path |
|---|---|
| Codex | `%USERPROFILE%\.codex` |
| Agents | `%USERPROFILE%\.agents` |
| Desktop | `%LOCALAPPDATA%\Packages\OpenAI.Codex_2p2nqsd0c76g0\LocalCache\Roaming\Codex` |
| Logs | `%LOCALAPPDATA%\Packages\OpenAI.Codex_2p2nqsd0c76g0\LocalCache\Local\Codex\Logs` |
| Overlay | `%LOCALAPPDATA%\CodexContextOverlay` |

The current file policy is in [CodexBackup.Common.ps1](../scripts/CodexBackup.Common.ps1). Only recognized regular files are managed. Shared .agents data may affect other tools. The default Windows profile is required. Custom CODEX_HOME paths are refused.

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

## 4. Backup and verification

1. The manager checks the profile, running processes and eligible files. It screens for recognizable login material and groups related database files.
2. It checks free space, writes a temporary ZIP and calculates a SHA-256 hash for each included file.
3. It writes `_manifest.json`, reopens the archive, and checks file membership, size, content screening and hashes. Normal backups compare the source inventory again.
4. After verification it finalizes the ZIP and writes a history event. Read the protected and skipped counts before relying on the archive.

Files are named `codex-backup_YYYYMMDD-HHmmss_label_suffix.zip`. Labels accept 1–57 letters, digits, periods, underscores or hyphens. The suffix limits filename collisions.

- Backup accepts Label, Full, Keep, Upload and AllowRunning. Live snapshots are for inspection only. Full adds managed caches and logs. Keep prunes older ordinary local archives only after PRUNE confirmation. Safety archives are retained. Default retention is unlimited.
- SettingsOnly backs up Instructions, Settings and Skills while Codex is open. It rechecks each source hash. Even an All restore from this format can only affect those three categories. Use version 2.2 or later to read filtered settings archives. Restoring still requires Codex to be closed.

Use `-Action Verify -Latest -NoOnline` to recheck the newest local ZIP. To inspect the contents, use `-Action Extract -Latest -NoOnline`. Supply `-ExtractTo` for a new directory outside managed roots. The default is a new private folder under Backups. Extraction does not change the active profile.

## 5. Restore

1. Quit Codex. Choose **2**. Press Enter for Replace or type M for Merge.
2. Select an archive by number. The list combines local and available private releases. The manager uses the local copy when both exist. An online-only selection downloads first.
3. Select A for everything in scope or enter category numbers. For example, `1,3` selects Instructions and Skills.
4. Check the write and removal counts. Enter `RESTORE` to make the pre-restore safety copy and proceed. Restart Codex after completion.

- Restore accepts BackupFile, Latest, Parts, Mode, NoOnline and DryRun. Replace removes extra managed files in each chosen category even when that category has zero archived files. Merge overwrites matching files and retains extras. Avoid mixing database generations. Use Replace for sessions. ExtractTo requires a new folder with the Extract action.

A settings-only archive restricts All to Instructions, Settings and Skills. Protected groups on the source or destination remain untouched. A live archive supports verification and inspection only. Archive hashes check integrity but do not establish who created the ZIP. Restore only trusted backups.

## 6. Soft Reset and Hard Reset

| Item | Soft Reset | Hard Reset |
|---|---|---|
| Confirmation | `RESET` | `HARD RESET` |
| Safety archive label | `pre-soft-reset` | `pre-hard-reset` |
| Managed customizations and desktop preferences | Move aside | Move aside |
| Sessions, memories, attachments, databases and global state | Keep by default | Keep by default |
| Managed caches and logs | Optional, default keep | Move aside |
| Recognized sign-in stores | Leave in place | Request logout through Codex CLI |
| Generated work, installed packages and browser profile | Keep | Keep |

- Reset accepts KeepSessions or DropSessions and ClearCaches (alias PurgeRuntime). Caches are optional for soft reset and included in hard reset. Installed Windows packages, updater staging, bundled runtimes and browser profiles are outside the reset policy. Hard reset delegates sign-out to the packaged Codex CLI. Check the Desktop account separately. It does not revoke other devices or guarantee browser logout.
- Every actual reset or restore needs typed confirmation. Managed file changes require a verified offline safety ZIP. There is no Force or NoSafetyBackup override.

A reset displays affected categories and top-level paths. Check the shared skills before confirming. If account or provider overrides prevent changing config.toml, stop and review the configuration. Never bypass the block by copying a login file.

### Leftover files and folders

Soft and hard reset clean up eligible folders from the deepest level upward. This includes folders left empty by older versions. A folder containing a protected, excluded or retained item stays in place. Profile roots, built-in skills and bundled runtimes remain. Use `-DryRun` to list planned folder moves. A changed leftover or an unexpected file in a folder stops cleanup and triggers an attempt to reverse earlier moves.

Recognized leftovers include temporary global-state snapshots, named settings backup files and cached starter-template `.npmrc` files limited to audit, funding and update-notifier switches. They move to `local-only` under the printed recovery folder, outside normal ZIPs. The manager saves empty directories as `empty-0`, `empty-1` and so on, in the order recorded under `cleanup.dirs` in `plan.json`.

If no managed files need moving, the manager verifies a local ZIP containing only the recovery plan. It never offers that ZIP for Replace. Keep the recovery folder if you need the original leftovers. Restoring a normal ZIP recovers managed files only.

The final check covers planned paths before reopening Codex. Default configuration and plugin metadata can reappear at startup. Soft reset leaves sign-in storage alone. Hard reset requests logout separately after cleanup succeeds.

## 7. Private GitHub storage

The menu checks gh status unless NoOnline is selected. OnlineSetup checks the current gh identity and requires CREATE before creating a private repository named codex-desktop-backup-files. An optional cloud.json next to the launcher can specify {"repo":"owner/name"}. Each upload needs UPLOAD confirmation. Transfers use one GitHub Release per backup, split at 1900 MiB, with a maximum of 999 parts. The manager compares published metadata and requires the release checksum on download. Drafts are ignored. Inspect interrupted releases on GitHub before retrying. No automatic remote deletion or scheduled upload.

Choose **6** to check the destination. Choose **5**, select specific numbers or A, then check the repository name before confirming. To restore, choose **2** and select an Online archive. An upload failure leaves the local ZIP available. Browser and CLI sign-in are separate from GitHub CLI authentication.

## 8. Account privacy and recovery

Sign in directly through Codex on each new PC. Restore leaves the destination account alone. Backup never queries the OS credential store. Known auth files, browser storage, browser caches and cookies are excluded, including in Full and automatic safety copies. Legacy raw profile backup and restore are disabled.

The manager scans for recognizable login material before writing entries, then checks archives before upload, extraction and restore. A match excludes that file and related SQLite sidecars. Reset and Replace preserve these groups. Filtered archives require 2.2.0 or newer. Warnings identify counts, not credential values. A successful backup can therefore omit conversations, databases or settings.

Detection is heuristic. Arbitrary pasted secrets, encoded data and nested archives can escape detection. Do not share a ZIP or use it as a way to grant access to Codex. Older copies of the utility and earlier archives are unchanged.

- An archive contains _manifest.json and relative file paths. ZIP verification checks the recorded bytes. It cannot establish who created an archive. Restore only trusted archives. Configuration, hooks and skills may run code when Codex starts.
- Keep Backups private. New archives and recovery directories are restricted to the current user. ZIPs are unencrypted. Settings, databases, attachments, logs and conversations can contain private data or embedded secrets despite file exclusions. Review before sharing. Never commit backups or cloud.json.
- A process check and source inventory comparison protect offline backups. No atomic filesystem snapshot is taken. Keep Codex and other writers closed. A partial ZIP is unfinished. Leave free space for the uncompressed source plus 512 MiB on the backup drive and the extracted selection on the profile drive.
- Changes move original files into `%USERPROFILE%\CodexRecovery-<id>\original`. The utility records plan.json and attempts reverse moves after a file operation failure. After interruption, keep Codex closed and inspect the recovery directory and corresponding pre-operation ZIP. Use Restore with that ZIP for managed data. A hard logout cannot be undone from a backup. Recovery folders remain until manually reviewed and removed.
- Raw legacy archives are unsupported. Older utilities could save account data. Keep these backups offline and private.

If interrupted, leave Codex closed. Inspect the printed recovery folder and plan, then identify the pre-operation ZIP in History. Restore that specific archive rather than assuming the newest file is the correct recovery point. Afterward check the expected files, sign-in and a fresh conversation.

## 9. Validation and sources

Verified 2026-12 against the observed Windows package 26.1209.5187.0, bundled CLI 0.177.4, standalone PowerShell 7.5.5 / .NET 9 and gh 2.89.0. File layout is an installation observation. Recheck after updates. The local test suite uses synthetic profiles, fault injection and mock transfers. It is excluded from the public project. A real settings-only upload and download was verified on the maintainer’s installation. Live sign-in retention after reset and real hard logout remain unverified.

- [OpenAI authentication](https://developers.openai.com/codex/auth) and [CLI logout](https://developers.openai.com/codex/cli/reference)
- [Codex home and configuration](https://developers.openai.com/codex/config-advanced)
- [.NET ZIP archives](https://learn.microsoft.com/dotnet/api/system.io.compression.ziparchive?view=net-9.0) and [private directory creation](https://learn.microsoft.com/dotnet/api/system.io.filesystemaclextensions.createdirectory?view=net-9.0)
- GitHub CLI [repo create](https://cli.github.com/manual/gh_repo_create), [release create](https://cli.github.com/manual/gh_release_create), [release download](https://cli.github.com/manual/gh_release_download), [API](https://cli.github.com/manual/gh_api)

## 10. Attribution

Created by [Mark Jommer](https://portfolio.jopy.dev). See the [license](../LICENSE), [attribution notice](../NOTICE) and [contributor instructions](../AGENTS.md) before redistributing the project or a derivative.
