@echo off
rem Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
rem Claude Desktop Backup Manager
rem Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
rem Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
rem Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
rem SPDX-License-Identifier: Apache-2.0
rem Modified 2026-12 for the Codex Desktop launcher.
setlocal
set "PS=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not exist "%PS%" (
    echo PowerShell 7.5 or later required in Program Files\PowerShell\7.
    exit /b 1
)
"%PS%" -NoLogo -NoProfile -File "%~dp0scripts\CodexManager.ps1" %*
set "result=%errorlevel%"
if not "%result%"=="0" if "%~1"=="" pause
exit /b %result%
