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
function Test-ResetResidue([string]$key,[string]$path){
    # Reset-only files. Never add these paths to the ZIP or restore allowlist.
    if($key -match '^Codex/\.\.codex-global-state\.json(?:\.bak)?\.tmp-\d+-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$'){return $true}
    if($key -match '^Codex/(config\.toml|hooks\.json|keybindings\.json|AGENTS(?:\.override)?\.md)\.(bak|tmp|old)(?:-\d+)?$'){return $true}
    if($key -match '^Codex/plugins/cache/openai-curated-remote/[^/]+/[^/]+/skills/[^/]+/templates/[^/]+/\.npmrc$'){
        # Only inert switches from a cached starter template. Never handle arbitrary npm configuration.
        if([IO.FileInfo]::new($path).Length -gt 512){return $false}
        foreach($line in [IO.File]::ReadAllLines($path)){
            if($line.Trim() -and $line -notmatch '^(audit|fund|update-notifier)=(true|false)$'){return $false}
        }
        return $true
    }
    return $false
}

function Get-ResetCleanup($scan,$plan){
    Protect-Inventory $scan.extra @{}
    $moving=@{}
    $extras=@{}
    foreach($key in $plan.Keys){$moving[(Get-LocalPath $key)]=$true}
    foreach($key in $scan.extra.Keys){
        $path=$scan.extra[$key].FullName
        Assert-PlainPath $path
        $extras[$key]=@{path=$path;hash=(Get-FileHash -LiteralPath $path).Hash}
        $moving[$path]=$true
    }
    # A directory qualifies only if every immediate child will be removed.
    # Excluded, protected and unselected children keep their entire ancestor chain.
    $empty=[Collections.Generic.List[string]]::new()
    foreach($key in ($scan.dirs.Keys | Sort-Object Length -Descending)){
        $path=$scan.dirs[$key]
        Assert-PlainPath $path
        if($path -ne [IO.Path]::GetDirectoryName((Get-LocalPath "$key/__file"))){throw 'Reset directory mismatch.'}
        $eligible=$true
        foreach($child in [IO.Directory]::EnumerateFileSystemEntries($path)){
            if(!$moving.Contains($child)){$eligible=$false;break}
        }
        if($eligible){
            $empty.Add($path)
            $moving[$path]=$true
        }
    }
    return @{extra=$extras;dirs=$empty.ToArray()}
}

function Move-ResetResidue($cleanup,$work,$undo){
    foreach($key in $cleanup.extra.Keys){
        $entry=$cleanup.extra[$key]
        $path=$entry.path
        $root,$relative=$key.Split('/',2)
        Assert-PlainPath $path
        if($path -cne [IO.Path]::GetFullPath((Join-Path $script:Roots[$root] $relative)) -or
           !(Test-ResetResidue $key $path) -or (Get-FileHash -LiteralPath $path).Hash -cne $entry.hash){
            throw "Reset residue changed after preview: $key"
        }
        $old=Join-Path "$work\local-only" $key
        Move-ManagedFile $path $old
        $undo.Push(@($old,$path))
    }
    $index=0
    foreach($path in $cleanup.dirs){
        if(($index % 100) -eq 0){Assert-Closed}
        Assert-PlainPath $path
        if([IO.Directory]::GetFileSystemEntries($path).Length){throw "Folder no longer empty: $path"}
        # Keep directory metadata for rollback, outside the original file tree.
        $saved=Join-Path $work "empty-$index"
        [IO.Directory]::Move($path,$saved)
        $undo.Push(@($saved,$path,'directory'))
        if([IO.Directory]::GetFileSystemEntries($saved).Length){throw 'Folder changed during reset.'}
        $index++
    }
}

function Invoke-Reset([bool]$hard){
    Assert-Profile
    if(!$DryRun){Assert-Closed}
    $kind=if($hard){'hard-reset'}else{'soft-reset'}
    $keep=if($DropSessions){$false}elseif($KeepSessions -or $DryRun){$true}else{(Read-Host 'Keep sessions, attachments, databases and memories? [Y/n]') -notin 'n','no'}
    $cache=$hard -or $ClearCaches
    if(!$cache -and !$DryRun){$cache=(Read-Host 'Also clear managed caches and logs? [y/N]') -in 'y','yes'}
    $scan=@{dirs=@{};extra=@{};keep=$keep}
    $items=Get-Inventory $cache $scan
    Protect-Inventory $items @{}
    $plan=@{}
    foreach($key in $items.Keys){
        $part=Get-Part $key
        if($keep -and $part -eq 'Sessions'){continue}
        if($part -eq 'Other'){continue}
        if($keep -and $key -match '^Codex/\.codex-global-state'){continue}
        $plan[$key]='remove'
    }
    $cleanup=Get-ResetCleanup $scan $plan
    Write-Step "$kind | Keep sessions: $keep | Clear caches: $cache"
    Write-Info 'Keeps generated work, project folders, built-in skills and installed packages.'
    Write-Info 'Includes shared .agents skills. Login stores are excluded from archive and file operations.'
    if($hard){Write-Warn2 'Signs out via the bundled CLI. Browser data and installed runtimes remain.'}
    Show-Plan $plan
    Write-Info "Move to local recovery only: $($cleanup.extra.Count) leftover files, $($cleanup.dirs.Count) empty folders."
    foreach($key in $cleanup.extra.Keys){Write-Info "  $key"}
    if($DryRun){foreach($dir in $cleanup.dirs){Write-Info "  Empty after reset: $dir"};return}
    Invoke-Change $plan $kind '' @('All') $cache $cleanup
}
