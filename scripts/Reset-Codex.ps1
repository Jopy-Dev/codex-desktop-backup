# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
# Claude Desktop Backup Manager
# Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
# Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12 for Codex Desktop. Different paths, archive policy and workflow.
#Requires -Version 7.5
if($MyInvocation.InvocationName -ne '.'){
    $action='SoftReset'
    $forward=@()
    for($i=0;$i -lt $args.Count;$i++){
        if($args[$i] -eq '-Type'){
            $i++
            if($args[$i] -notin 'Hard','Soft'){throw 'Use -Type Soft or Hard.'}
            $action=$args[$i]+'Reset'
        }else{$forward+=$args[$i]}
    }
    & "$PSHOME\pwsh.exe" -NoProfile -File "$PSScriptRoot\CodexManager.ps1" -Action $action @forward
    exit $LASTEXITCODE
}
function Assert-LogoutAvailable {
    $pkg=Get-AppxPackage -Name OpenAI.Codex | Select-Object -First 1
    if(!$pkg){throw 'Codex Windows package unavailable.'}
    $script:LogoutExe=Join-Path $pkg.InstallLocation 'app\resources\codex.exe'
    if(!(Test-Path -LiteralPath $script:LogoutExe -PathType Leaf)){throw 'Bundled Codex CLI not found.'}
}
function Invoke-CodexLogout {
    & $script:LogoutExe logout
    if($LASTEXITCODE -ne 0 -or (Test-Path -LiteralPath "$($script:Roots.Codex)\auth.json")){throw 'Check sign-in in the app.'}
}
function Invoke-Reset([bool]$hard){
    $kind=if($hard){'hard-reset'}else{'soft-reset'}
    $keep=if($DropSessions){$false}elseif($KeepSessions -or $DryRun){$true}else{(Read-Host 'Keep sessions, attachments, databases and memories? [Y/n]') -notin 'n','no'}
    $cache=$hard -or $ClearCaches
    if(!$cache -and !$DryRun){$cache=(Read-Host 'Also clear managed caches and logs? [y/N]') -in 'y','yes'}
    $items=Get-Inventory $cache
    Protect-Inventory $items @{}
    $plan=@{}
    foreach($key in $items.Keys){
        $part=Get-Part $key
        if($keep -and $part -eq 'Sessions'){continue}
        if($part -eq 'Other'){continue}
        if($keep -and $key -match '^Codex/\.codex-global-state'){continue}
        $plan[$key]='remove'
    }
    Write-Step "$kind | Keep sessions: $keep | Clear caches: $cache"
    Write-Info 'Keeps generated work, project folders, built-in skills and installed packages.'
    Write-Info 'Includes shared .agents skills. Login stores are excluded from archive and file operations.'
    if($hard){Write-Warn2 'Signs out via the bundled CLI. Browser data and installed runtimes remain.'}
    Show-Plan $plan
    if(!$DryRun){Invoke-Change $plan $kind '' @('All') $cache}
}
