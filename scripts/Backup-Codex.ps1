# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
# Claude Desktop Backup Manager
# Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
# Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12 for Codex Desktop. Different paths, archive policy and workflow.
#Requires -Version 7.5
using namespace System.IO
using namespace System.IO.Compression
using namespace System.Security.Cryptography
if($MyInvocation.InvocationName -ne '.'){
    $action=if('-List' -in $args){'List'}else{'Backup'}
    $forward=@($args | Where-Object {$_ -ne '-List'})
    & "$PSHOME\pwsh.exe" -NoProfile -File "$PSScriptRoot\CodexManager.ps1" -Action $action @forward
    exit $LASTEXITCODE
}

function Test-Archive([string]$path,[string]$extract='',[string[]]$categories=@('All')){
    Assert-PlainPath $path
    $zip=[ZipFile]::OpenRead($path)
    try {
        $entry=$zip.GetEntry('_manifest.json')
        if(!$entry -or $entry.Length -gt 128MB){throw 'Missing or oversized manifest.'}
        $reader=[StreamReader]::new($entry.Open())
        try {$m=ConvertFrom-Json -InputObject $reader.ReadToEnd() -AsHashtable -DateKind String}
        finally {$reader.Dispose()}
        if($m.format -cnotin 'codex-desktop-backup-v2',$script:SettingsFormat -or $m.full -isnot [bool] -or $m.live -isnot [bool] -or
           $m.files -isnot [Collections.IDictionary] -or $m.files.Count -ne $zip.Entries.Count-1 -or !$m.files.Count){throw 'Unexpected archive format or count.'}
        $seen=@{}
        foreach($e in $zip.Entries){
            $key=$e.FullName
            $seen.Add($key,1)
            if($key -ceq '_manifest.json'){continue}
            $null=Get-LocalPath $key
            if($m.format -eq $script:SettingsFormat -and ($m.full -or $m.live -or (Get-Part $key) -notin $script:SettingsParts)){throw 'Invalid settings archive scope.'}
            if(!$m.files.Contains($key) -or (!$m.full -and (Get-Part $key) -eq 'Cache')){throw "Unexpected archive entry $key"}
            $record=$m.files[$key]
            if($record.size -ne $e.Length -or $record.sha256 -cnotmatch '^[A-F0-9]{64}$'){throw "Invalid record $key"}
            $s=$e.Open()
            try {$sha=[Convert]::ToHexString([SHA256]::HashData($s))}finally{$s.Dispose()}
            if($sha -cne $record.sha256){throw "SHA-256 mismatch $key"}
            if($extract -and ('All' -in $categories -or (Get-Category $key) -in $categories)){
                $target=Join-Path $extract $key
                [void][Directory]::CreateDirectory([Path]::GetDirectoryName($target))
                [ZipFileExtensions]::ExtractToFile($e,$target,$false)
                if((Get-FileHash -LiteralPath $target).Hash -cne $sha){throw "Extraction mismatch $key"}
            }
        }
        return $m
    } finally {$zip.Dispose()}
}

function Get-SnapshotInventory([bool]$withCache,[bool]$preferences){
    $map=Get-Inventory $withCache
    if($preferences){
        foreach($key in @($map.Keys)){
            if((Get-Part $key) -notin $script:SettingsParts){$map.Remove($key)}
        }
    }
    return $map
}
function New-CodexBackup([string]$name='manual',[switch]$IncludeCache,[switch]$LiveCopy,[switch]$PreferencesOnly){
    Assert-Profile
    if($PreferencesOnly -and ($IncludeCache -or $LiveCopy)){throw 'SettingsOnly cannot be combined with Full or AllowRunning.'}
    if(!$LiveCopy -and !$PreferencesOnly){Assert-Closed}
    if(!$name){$name='manual'}
    if($name -cnotmatch '^[A-Za-z0-9._-]{1,57}$'){throw 'Use 1-57 letters, digits, dots, underscores or hyphens.'}
    $file='codex-backup_'+(Get-Date -Format yyyyMMdd-HHmmss)+'_'+$name+'_'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.zip'
    $path=Join-Path $script:BackupDir $file
    Write-Step "Scanning Codex for $file"
    $items=Get-SnapshotInventory $IncludeCache.IsPresent $PreferencesOnly.IsPresent
    if(!$items.Count){throw 'No managed data found.'}
    $bytes=Get-Total $items.Values Length
    if([DriveInfo]::new([Path]::GetPathRoot($path)).AvailableFreeSpace -lt $bytes+512MB){throw 'Insufficient free space for backup.'}
    $m=[ordered]@{format='codex-desktop-backup-v2';version=$script:ToolVersion;created=[DateTimeOffset]::Now.ToString('o')
        label=$name;full=$IncludeCache.IsPresent;live=$LiveCopy.IsPresent;skipped=@();files=[ordered]@{}}
    if($PreferencesOnly){$m.format=$script:SettingsFormat}
    $zip=[ZipFile]::Open("$path.partial",'Create')
    try {
        foreach($key in $items.Keys){
            $info=$items[$key]
            $share=if($LiveCopy){[FileShare]'ReadWrite,Delete'}else{[FileShare]::Read}
            try {$src=[File]::Open($info.FullName,'Open','Read',$share)}
            catch {if(!$LiveCopy){throw};$m.skipped+=$key;continue}
            try {
                $entry=$zip.CreateEntry($key,[CompressionLevel]::Fastest)
                if($info.LastWriteTime.Year -ge 1980 -and $info.LastWriteTime.Year -le 2107){$entry.LastWriteTime=$info.LastWriteTime}
                $output=$entry.Open()
                $sha=[SHA256]::Create()
                try {
                    $stream=[CryptoStream]::new($output,$sha,'Write',$true)
                    try {
                        $src.CopyTo($stream,1MB)
                        $stream.FlushFinalBlock()
                        $m.files[$key]=@{sha256=[Convert]::ToHexString($sha.Hash);size=$src.Position}
                    }finally{$stream.Dispose()}
                }finally{$output.Dispose();$sha.Dispose()}
            }finally{$src.Dispose()}
        }
        $writer=[StreamWriter]::new($zip.CreateEntry('_manifest.json').Open())
        try {$writer.Write(($m|ConvertTo-Json -Depth 6 -Compress))}finally{$writer.Dispose()}
    }finally{$zip.Dispose()}
    Write-Step "Verifying $($m.files.Count) files..."
    $null=Test-Archive "$path.partial"
    if(!$LiveCopy){
        if(!$PreferencesOnly){Assert-Closed}
        $after=Get-SnapshotInventory $IncludeCache.IsPresent $PreferencesOnly.IsPresent
        if($after.Count -ne $items.Count){throw 'Profile changed during backup.'}
        foreach($key in $items.Keys){
            if($PreferencesOnly -and (Get-FileHash -LiteralPath $items[$key].FullName).Hash -cne $m.files[$key].sha256){throw "Changed during backup: $key"}
            if(!$after.Contains($key) -or $after[$key].Length -ne $items[$key].Length -or
               $after[$key].LastWriteTimeUtc -ne $items[$key].LastWriteTimeUtc){throw "Changed during backup: $key"}
        }
    }
    [File]::Move("$path.partial",$path)
    $result=if($LiveCopy){'live'}else{'ok'}
    Add-CodexEvent @{action='Backup';result=$result;file=$file;files=$m.files.Count;skipped=$m.skipped.Count;bytes=$bytes}
    Write-Ok "Verified $path"
    if($LiveCopy){Write-Warn2 "Live archive, $($m.skipped.Count) skipped. Inspection only."}
    return $path
}
function Invoke-Retention([int]$limit){
    if($limit -le 0){return}
    $old=@(Get-BackupFile | Where-Object {$_.Name -notmatch '_pre-(restore|soft-reset|hard-reset)_'} | Select-Object -Skip $limit)
    if(!$old.Count){return}
    $old.Name | Out-Host
    Write-Warn2 'Permanently remove these older local archives?'
    Confirm-Word 'PRUNE'
    foreach($item in $old){[File]::Delete($item.FullName);Add-CodexEvent @{action='Prune';file=$item.Name;result='ok'}}
}
