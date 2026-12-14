# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
# Claude Desktop Backup Manager
# Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
# Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12 for Codex Desktop. Different paths, archive policy and workflow.
#Requires -Version 7.5
using namespace System.IO
if($MyInvocation.InvocationName -ne '.'){
    $action=if('-List' -in $args){'List'}elseif('-ExtractTo' -in $args){'Extract'}else{'Restore'}
    $forward=@($args | Where-Object {$_ -ne '-List'})
    & "$PSHOME\pwsh.exe" -NoProfile -File "$PSScriptRoot\CodexManager.ps1" -Action $action @forward
    exit $LASTEXITCODE
}

function Select-Archive([string]$requested,[switch]$Newest,[switch]$LocalOnly){
    $local=@(Get-BackupFile)
    if($requested){
        $path=if([Path]::IsPathRooted($requested)){$requested}else{Join-Path $script:BackupDir $requested}
        if([File]::Exists($path)){return [Path]::GetFullPath($path)}
        if(!$LocalOnly){return Save-CloudBackup ([Path]::GetFileNameWithoutExtension($requested))}
        throw 'Archive not found.'
    }
    $catalog=@{}
    foreach($item in $local){$catalog[$item.Name]='PC'}
    if(!$LocalOnly){
        try {
            if((Get-CloudStatus).Ready){
                foreach($item in Get-CloudBackup){
                    if($item.Tag -cnotmatch $script:TagPattern){continue}
                    $catalog[$item.Name]=if($catalog.Contains($item.Name)){'PC + online'}else{'Online'}
                }
            }
        } catch {Write-Warn2 'Online list unavailable.'}
    }
    $names=@($catalog.Keys|Sort-Object -Descending)
    if(!$names.Count){throw 'No supported backups found. Choose Backup to create one. Raw legacy archives are unsupported.'}
    $number=1
    if(!$Newest){
        for($i=0;$i -lt $names.Count;$i++){Write-Host "[$($i+1)] $($names[$i])  $($catalog[$names[$i]])"}
        $choice=Read-Host 'Archive number (Enter = newest, Q = cancel)'
        if($choice -eq 'Q'){Stop-Cancelled}
        if($choice){$number=[int]$choice}
        if($number -lt 1 -or $number -gt $names.Count){throw 'Invalid selection.'}
    }
    $file=$names[$number-1]
    if($catalog[$file] -eq 'Online'){return Save-CloudBackup ([Path]::GetFileNameWithoutExtension($file))}
    return Join-Path $script:BackupDir $file
}
function Select-Category($manifest,[string[]]$chosen){
    if($chosen){return $chosen}
    $counts=@{}
    foreach($key in $manifest.files.Keys){$counts[(Get-Category $key)]++}
    Write-Host '[A] Everything in scope'
    for($i=0;$i -lt $script:PartsList.Count;$i++){
        $part=$script:PartsList[$i]
        Write-Host "[$($i+1)] $part ($([int]$counts[$part]) files)"
    }
    $answer=Read-Host 'Categories e.g. 1,3 (Enter = all, Q = cancel)'
    if(!$answer -or $answer -eq 'A'){return 'All'}
    if($answer -eq 'Q'){Stop-Cancelled}
    foreach($value in $answer -split '[, ]+'){
        if($value -notmatch '^[1-7]$'){throw 'Invalid category.'}
        $script:PartsList[[int]$value-1]
    }
}
function Show-Plan($plan){
    $plan.GetEnumerator() | Group-Object { "$($_.Value) $(Get-Category $_.Key)" } |
        Select-Object Name,Count | Format-Table -AutoSize | Out-Host
    foreach($key in @($plan.Keys | ForEach-Object {($_ -split '/')[0..1] -join '/'} | Sort-Object -Unique)){
        Write-Host "  $key"
    }
}
function Move-ManagedFile($from,$to){
    [void][Directory]::CreateDirectory([Path]::GetDirectoryName($to))
    [File]::Move($from,$to)
}
function Invoke-Change($plan,[string]$kind,[string]$source,[string[]]$categories,[bool]$includeCache,[hashtable]$cleanup){
    Assert-Closed
    $reset=$null -ne $cleanup
    $dirCount=if($reset){$cleanup.dirs.Count}else{0}
    $extraCount=if($reset){$cleanup.extra.Count}else{0}
    if(!$plan.Count -and !$dirCount -and !$extraCount -and $kind -ne 'hard-reset'){Write-Info 'Nothing to change.';return}
    $word=switch($kind){'restore'{'RESTORE'} 'soft-reset'{'RESET'} 'hard-reset'{'HARD RESET'} default{throw 'Invalid operation.'}}
    if($kind -eq 'hard-reset'){
        Assert-LogoutAvailable
        Write-Warn2 'Hard reset also invokes Codex CLI logout. This cannot be undone by restoring a ZIP.'
    }
    if($plan.Contains('Codex/config.toml')){Assert-Config "$($script:Roots.Codex)\config.toml"}
    Confirm-Word $word
    $localOnly=$reset -and !$plan.Count
    if(!$localOnly){
        $safety=New-CodexBackup "pre-$kind" -IncludeCache:$includeCache
        $before=Test-Archive $safety
    }
    $work=Join-Path (Split-Path -Parent $script:Roots.Codex) ('CodexRecovery-'+[guid]::NewGuid().ToString('N'))
    Open-PrivateFolder $work
    $stage="$work\incoming"
    if($source){
        [void][Directory]::CreateDirectory($stage)
        if((Get-FileHash -LiteralPath $source).Hash -cne $sourceHash){throw 'Archive changed after preview.'}
        $restored=Test-Archive $source $stage $categories
        if($restored.live){throw 'Live archives are inspection only.'}
        Assert-Config "$stage\Codex\config.toml"
    }
    if($localOnly){$safety="$work\pre-$kind-plan.zip"}
    $journal="$work\plan.json"
    [File]::WriteAllText($journal,(@{plan=$plan;safety=$safety;source=$source;cleanup=$cleanup}|ConvertTo-Json -Depth 6))
    if($localOnly){
        # No managed file is being changed. Keep this recovery receipt out of
        # the restore catalog: Replace from an empty snapshot would be unsafe.
        $zip=[IO.Compression.ZipFile]::Open($safety,'Create')
        try {[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$journal,'plan.json')}finally{$zip.Dispose()}
        $zip=[IO.Compression.ZipFile]::OpenRead($safety)
        try {
            $stream=$zip.GetEntry('plan.json').Open()
            try {$hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))}finally{$stream.Dispose()}
            if($hash -cne (Get-FileHash -LiteralPath $journal).Hash){throw 'Recovery receipt mismatch.'}
        }finally{$zip.Dispose()}
        Write-Info 'No managed files to move. Verified a local recovery receipt only.'
    }
    Write-Host "Recovery folder: $work"
    $undo=[Collections.Generic.Stack[object]]::new()
    Assert-Closed
    try {
        $i=0
        foreach($key in $plan.Keys){
            if(($i++ % 100) -eq 0){Assert-Closed}
            $path=Get-LocalPath $key
            Assert-PlainPath $path
            if([Path]::GetPathRoot($path) -ne [Path]::GetPathRoot($work)){throw 'Cross-volume move refused.'}
            $old=Join-Path "$work\original" $key
            $incoming=Join-Path $stage $key
            if([File]::Exists($path)){
                if(!$before.files.Contains($key) -or (Get-FileHash -LiteralPath $path).Hash -cne $before.files[$key].sha256){
                    throw "Not covered by safety copy or changed: $key"
                }
                Move-ManagedFile $path $old
                $undo.Push(@($old,$path))
            }elseif($before.files.Contains($key)){throw "File disappeared: $key"}
            if($plan[$key] -eq 'write'){
                Move-ManagedFile $incoming $path
                $undo.Push(@($path,$incoming))
                if((Get-FileHash -LiteralPath $path).Hash -cne $restored.files[$key].sha256){throw "Write mismatch $key"}
            }
        }
        if($reset){
            Assert-Closed
            Move-ResetResidue $cleanup $work $undo
            foreach($key in $plan.Keys){
                if(Test-Path -LiteralPath (Get-LocalPath $key)){throw "Managed file reappeared: $key"}
            }
            foreach($entry in $cleanup.extra.Values){
                if(Test-Path -LiteralPath $entry.path){throw 'Leftover file reappeared.'}
            }
            foreach($dir in $cleanup.dirs){
                if(Test-Path -LiteralPath $dir){throw "Folder reappeared: $dir"}
            }
        }
        Assert-Closed
    }catch{
        $problem=$_
        while($undo.Count){
            $pair=$undo.Pop()
            try {
                Assert-PlainPath $pair[1]
                if($pair.Count -eq 3){[IO.Directory]::Move($pair[0],$pair[1])}
                else{Move-ManagedFile $pair[0] $pair[1]}
            }catch{Write-Warn2 "Rollback incomplete. Keep Codex closed. Inspect $work. $_"}
        }
        throw $problem
    }
    if($kind -eq 'hard-reset'){
        try {Invoke-CodexLogout}
        catch {
            Add-CodexEvent @{action=$kind;result='partial';backup=$safety;recovery=$work}
            $failure=[InvalidOperationException]::new("Files reset. Sign-out could not be verified. Check Codex manually. $_")
            $failure.Data['recorded']=$true
            throw $failure
        }
    }
    Add-CodexEvent @{action=$kind;result='ok';backup=$safety;archive=$source;parts=$categories;changes=$plan.Count;leftovers=$extraCount;emptyFolders=$dirCount;recovery=$work}
    if($reset){Write-Ok "Moved $($plan.Count) managed files, $extraCount leftover files and $dirCount empty folders. Codex may rebuild defaults when reopened."}
    Write-Ok "Completed $kind. Restart Codex Desktop and verify the account and settings."
}
function Invoke-Restore {
    $path=Select-Archive $BackupFile -Newest:$Latest -LocalOnly:$NoOnline
    $sourceHash=(Get-FileHash -LiteralPath $path).Hash
    $m=Test-Archive $path
    if($m.live){throw 'Live archive. Use Extract instead.'}
    $selected=@(Select-Category $m $Parts)
    if($m.format -eq $script:SettingsFormat){
        if('All' -in $selected){$selected=$script:SettingsParts}
        foreach($part in $selected){if($part -notin $script:SettingsParts){throw "Settings archive does not include $part."}}
        Write-Info 'Settings archive. Only instructions, settings and skills are in scope.'
    }
    $current=Get-Inventory $m.full
    $protected=@{}
    Protect-Inventory $current $protected
    foreach($group in $m.withheld.Keys){$protected[$group]=$true}
    if($m.withheld.Count){Write-Warn2 "The backup omitted $($m.withheld.Count) groups. Replace will leave them untouched."}
    $plan=@{}
    foreach($key in $m.files.Keys){
        if($protected.Contains((Get-FileGroup $key))){continue}
        if('All' -in $selected -or (Get-Category $key) -in $selected){$plan[$key]='write'}
    }
    if($Mode -eq 'Replace'){
        foreach($key in $current.Keys){
            if($protected.Contains((Get-FileGroup $key))){continue}
            if(!$plan.Contains($key) -and ('All' -in $selected -or (Get-Category $key) -in $selected)){$plan[$key]='remove'}
        }
    }else{
        foreach($key in $current.Keys){
            if($key -match '^(.+\.(?:sqlite|db))-(?:wal|shm|journal)$' -and $plan.Contains($Matches[1]) -and !$plan.Contains($key)){
                throw "Merge would mix database sidecars for $key. Use Replace for this category."
            }
        }
    }
    Write-Step "$Mode from $path. Replace removes extra files even in empty selected categories."
    Show-Plan $plan
    if(!$DryRun){Invoke-Change $plan 'restore' $path $selected $m.full}
}
