# Codex Desktop Backup Manager

Created by **[Mark Jommer](https://portfolio.jopy.dev)** · [Original repository](https://github.com/Jopy-Dev/codex-desktop-backup) · [Apache License 2.0](LICENSE)

Windows utility for local Codex user data, selective restore, soft and hard reset, and optional private GitHub Releases. Unofficial. Based on Claude Desktop Backup Manager by [Mark Jommer](https://github.com/Jopy-Dev/claude-desktop-backup), licensed under Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

## Quick start

1. Extract the project ZIP into a trusted local NTFS folder outside your Codex profile. Use Windows with standalone PowerShell 7.5 or later in `%ProgramFiles%\PowerShell\7`.
2. Save your work. Quit Codex Desktop and close Codex CLI sessions and IDE agents. Leave your account signed in.
3. Double-click **Codex-Backup-Manager.cmd** as your usual Windows user.
4. Choose **1**. Press Enter for the default label. Wait for verification and review any warnings about protected files.

```text
[1] Backup       [2] Restore      [3] Soft Reset   [4] Hard Reset
[5] Upload       [6] Online setup [Q] Quit
```

| Choice | What happens |
|---|---|
| 1 · Backup | Creates a dated ZIP in `Backups\` and verifies every included file. |
| 2 · Restore | Select a local or online archive, then restore all eligible files or specific categories. |
| 3 · Soft Reset | Moves custom settings aside and leaves sign-in storage alone. Keep sessions and memories by pressing Enter. |
| 4 · Hard Reset | Also clears managed logs and caches and requests sign-out through the bundled CLI. Expect to sign in again. |
| 5 · Upload | Copies selected backups to a private GitHub repository after confirmation. |
| 6 · Online setup | Checks GitHub CLI access and offers to create the private repository. |

**To reset settings while keeping your account**, choose **3**. Leave both prompts at their defaults, review the plan, then type `RESET`. Wait for completion before opening Codex. Check your account in a fresh chat. Some preferences remain when you keep sessions.

## Safety and recovery

- Before moving managed files, the manager verifies a safety ZIP. To undo those changes, choose **2**, select Replace and pick the corresponding pre-reset ZIP.
- Both resets move recognized leftovers and empty folders into private local recovery. If only cleanup remains, the manager saves a recovery plan instead of an empty backup. Codex can recreate default settings and plugin files when you reopen it.
- Sign in directly on a new PC. The manager excludes known login stores. It cannot guarantee continued sign-in or detect every secret embedded in user files.
- ZIPs are unencrypted and can contain conversations, code and personal files. Keep them private. Shared `.agents` files can affect other tools.

## Optional online backups

Install GitHub CLI and sign in with `gh auth login`. Choose **6** to set up `<your-login>/codex-desktop-backup-files`. Choose **5** to upload. Online archives appear alongside local ones during restore.

For local-only use, open PowerShell in the project folder and run `.\Codex-Backup-Manager.cmd -NoOnline`.

## More details

[Technical guide](docs/DETAILS.md) covers file locations, filters, restore categories, reset defaults, recovery, cloud transfers and the Verify, History and Extract commands.

## Credit and redistribution

Copyright 2026 Mark Jommer. When distributing copies or derivative works, include the [license](LICENSE), retain applicable source notices, mark modified files, and preserve relevant attribution from [NOTICE](NOTICE) as described in Section 4. This applies to covered forks, ports, and AI-assisted adaptations. Please include the following credit in your README or About screen.

> Based on [Codex Desktop Backup Manager](https://github.com/Jopy-Dev/codex-desktop-backup) by [Mark Jommer](https://portfolio.jopy.dev), licensed under Apache-2.0.

See [AGENTS.md](AGENTS.md) for instructions for AI coding assistants.
