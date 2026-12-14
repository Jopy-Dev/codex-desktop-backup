# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
# Claude Desktop Backup Manager
# Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
# Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12 for Codex Desktop. Different paths, archive policy and workflow.
#Requires -Version 7.5
<#
.SYNOPSIS
    Manage Codex Desktop backups on Windows.
.DESCRIPTION
    Run Codex-Backup-Manager.cmd for the menu. Use -NoOnline to skip GitHub.
    See docs/DETAILS.md for all options, archive exclusions and recovery.
.EXAMPLE
    .\Codex-Backup-Manager.cmd -Action SoftReset -KeepSessions -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu','Status','Backup','Restore','SoftReset','HardReset','Upload','OnlineSetup','List','Verify','Extract','History')]
    [string]$Action='Menu',
    [string]$Label='manual',[switch]$Full,[switch]$AllowRunning,[switch]$SettingsOnly,[ValidateRange(0,10000)][int]$Keep=0,
    [switch]$Upload,[string]$BackupFile,[switch]$Latest,[switch]$NoOnline,
    [ValidateSet('Replace','Merge')][string]$Mode='Replace',
    [string[]]$Parts=@(),[switch]$DryRun,[switch]$KeepSessions,[switch]$DropSessions,
    [Alias('PurgeRuntime')][switch]$ClearCaches,[string]$ExtractTo
)
. "$PSScriptRoot\CodexBackup.Common.ps1"
function Get-CodexEvent {
    $log="$script:BackupDir\history.jsonl"
    if(Test-Path -LiteralPath $log){
        foreach($line in Get-Content -LiteralPath $log -Tail 100){
            try {ConvertFrom-Json -InputObject $line -AsHashtable -DateKind String}catch{continue}
        }
    }
}
function Show-Status {
    $latestEvent=Get-CodexEvent | Select-Object -Last 1
    $archives=@(Get-BackupFile)
    $legacy=@(Get-ChildItem -LiteralPath $script:BackupDir -File -Filter '*-*.zip' -ErrorAction SilentlyContinue | Where-Object {$_.Name -match '^\d{8}-'}).Count
    if($legacy){Write-Host "Legacy ZIPs: $legacy (unsupported, keep private)"}
    $last=if($latestEvent){"$($latestEvent.action) $($latestEvent.result) | $($latestEvent.time)"}else{'none'}
    $recent=if($archives.Count){"$($archives[0].Name) ($(Format-Size $archives[0].Length))"}else{'none'}
    Write-Host "`nCodex Desktop Backup Manager $script:ToolVersion" -ForegroundColor Cyan
    Write-Host "Last action: $last"
    Write-Host "Backups: $($archives.Count)  Latest: $recent"
    $indicator=if(Test-Path -LiteralPath "$($script:Roots.Codex)\auth.json"){'present'}else{'unknown'}
    Write-Host "Local sign-in file: $indicator (session validity unknown) | Running: $(Test-Running)"
    if(!$NoOnline){
        try {
            $cs=Get-CloudStatus -Refresh
            if($cs.Ready){Write-Host "Online: $(@(Get-CloudBackup).Count) in $($cs.Repo) (private)"}
            else{Write-Host "Online: $($cs.Reason)"}
        }catch{Write-Warn2 'Online status unavailable.'}
    }
}
function Invoke-Upload([string]$single){
    if($NoOnline){throw 'Offline mode.'}
    $state=Assert-CloudReady
    $tags=@(Get-CloudBackup | ForEach-Object Tag)
    $pending=@(Get-BackupFile | Where-Object {$_.BaseName -notin $tags -and (!$single -or $_.FullName -eq $single)})
    if(!$pending.Count){Write-Info 'No pending archives.';return}
    if(!$single){
        for($i=0;$i -lt $pending.Count;$i++){Write-Host "[$($i+1)] $($pending[$i].Name)"}
        $choice=Read-Host 'Numbers separated by commas, A = all, Enter cancels'
        if(!$choice){Stop-Cancelled}
        if($choice -ne 'A'){
            $pending=@(foreach($n in $choice -split '[, ]+'){
                if($n -notmatch '^[1-9]\d*$' -or [int]$n -gt $pending.Count){throw 'Invalid number.'}
                $pending[[int]$n-1]
            })
        }
    }
    Write-Warn2 "Upload these UNENCRYPTED archives to $($state.Repo). They may contain private chats, code, configuration secrets and personal files."
    $pending.Name | Out-Host
    Confirm-Word 'UPLOAD'
    foreach($item in $pending){
        if((Assert-CloudReady).Repo -cne $state.Repo){throw 'Cloud destination changed.'}
        Publish-CloudBackup $item.FullName
    }
}
function Invoke-Action([string]$operation){
    if($operation -in 'Backup','Restore','HardReset','SoftReset'){Assert-Profile}
    switch($operation){
        Status {Show-Status}
        History {Get-CodexEvent | ForEach-Object {[pscustomobject]@{Time=$_.time;Action=$_.action;Result=$_.result;File=$_['file']}} | Format-Table -AutoSize}
        List {Get-BackupFile | Format-Table Name,Length,LastWriteTime}
        Backup {
            $title=$Label
            $online=$Upload
            if($Action -eq 'Menu'){
                $title=Read-Host 'Backup label (Enter = manual)'
                if(!$NoOnline -and (Get-CloudStatus).Ready){$online=(Read-Host 'Upload after backup? [y/N]') -in 'y','yes'}
            }
            $path=New-CodexBackup $title -IncludeCache:$Full -LiveCopy:$AllowRunning -PreferencesOnly:$SettingsOnly
            if($online){Invoke-Upload $path}
            if(!$AllowRunning){Invoke-Retention $Keep}
        }
        Restore {
            if($Action -eq 'Menu'){
                $Mode=if((Read-Host 'Replace or Merge? [R/m]') -in 'm','merge'){'Merge'}else{'Replace'}
            }
            Invoke-Restore
        }
        SoftReset {Invoke-Reset $false}
        HardReset {Invoke-Reset $true}
        Upload {Invoke-Upload ''}
        OnlineSetup {
            if($NoOnline){throw 'Offline mode.'}
            $s=Get-CloudStatus -Refresh
            if($s.Ready){Write-Ok "Ready: $($s.Repo)";return}
            if(!$s.Repo -or $s.Exists){throw $s.Reason}
            Write-Host "Create private repository $($s.Repo) with a README."
            Confirm-Word 'CREATE'
            $null=New-CloudRepo
        }
        Verify {
            $file=Select-Archive $BackupFile -Newest:$Latest -LocalOnly:$NoOnline
            $record=Test-Archive $file
            Write-Ok "Verified $($record.files.Count) files. Live: $($record.live). Skipped: $($record.skipped.Count). Protected groups: $($record.withheld.Count)."
        }
        Extract {
            $file=Select-Archive $BackupFile -Newest:$Latest -LocalOnly:$NoOnline
            $target=if($ExtractTo){[IO.Path]::GetFullPath($ExtractTo)}else{Join-Path $script:BackupDir ('Extract-'+[guid]::NewGuid().ToString('N'))}
            Assert-PlainPath $target
            if(Test-Path -LiteralPath $target){throw 'Choose a new directory.'}
            foreach($root in $script:Roots.Values){if($target -eq $root -or $target.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase)){throw 'Choose a destination outside Codex.'}}
            $null=Test-Archive $file
            Open-PrivateFolder $target
            $null=Test-Archive $file $target
            Write-Ok "Extracted to $target"
        }
        default {throw 'Unknown operation.'}
    }
}
function Start-Manager {
    if($ExtractTo -and $Action -ne 'Extract'){throw 'Use -Action Extract with -ExtractTo.'}
    if($NoOnline -and $Upload){throw 'Upload conflicts with offline mode.'}
    if($AllowRunning -and $Action -ne 'Backup'){throw 'AllowRunning requires -Action Backup.'}
    if($DryRun -and $Action -notin 'Restore','SoftReset','HardReset'){throw 'DryRun is only for Restore, SoftReset and HardReset.'}
    if($DryRun){$NoOnline=$true}
    if($KeepSessions -and $DropSessions){throw 'Choose one session policy.'}
    if($AllowRunning -and $Upload){throw 'Live archives cannot be uploaded.'}
    if($Parts.Count){
        $Parts=@($Parts -split ',' | ForEach-Object {$_.Trim()})
        foreach($p in $Parts){if($p -ne 'All' -and $p -notin $script:PartsList){throw "Unknown part $p"}}
    }
    $menu=@{'1'='Backup';'2'='Restore';'3'='SoftReset';'4'='HardReset';'5'='Upload';'6'='OnlineSetup'}
    $lock=$null
    if(!$DryRun -and $Action -notin 'Status','History','List'){
        Open-PrivateFolder $script:BackupDir
        Assert-PlainPath "$script:BackupDir\utility.lock"
        Assert-PlainPath "$script:BackupDir\history.jsonl"
        $lock=[IO.File]::Open("$script:BackupDir\utility.lock",'OpenOrCreate','ReadWrite','None')
    }
    try {
        do {
            $operation=$Action
            if($Action -eq 'Menu'){
                Show-Status
                Write-Host @'
------------------------------------------------------------
[1] Backup       [2] Restore      [3] Soft Reset   [4] Hard Reset
[5] Upload       [6] Online setup [Q] Quit
'@
                $key=Read-Host 'Choose'
                if(!$key -or $key -eq 'Q'){break}
                if(!$menu.ContainsKey($key)){continue}
                $operation=$menu[$key]
            }
            try {Invoke-Action $operation | Out-Host}
            catch [OperationCanceledException]{Write-Host 'Cancelled.';if($Action -ne 'Menu'){return 2}}
            catch {
                Write-Host "Stopped: $($_.Exception.Message)" -ForegroundColor Red
                if($lock -and !$_.Exception.Data.Contains('recorded')){Add-CodexEvent @{action=$operation;result='failed';message=$_.Exception.Message}}
                if($Action -ne 'Menu'){return 1}
            }
        }while($Action -eq 'Menu')
    }finally{if($lock){$lock.Dispose()}}
    return 0
}
if($MyInvocation.InvocationName -ne '.'){exit (Start-Manager)}
