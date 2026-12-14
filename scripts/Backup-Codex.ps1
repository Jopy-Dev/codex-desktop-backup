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

# Screen the exact open stream before writing it, including configuration and
# transcript text. Only the logical path is reported. Never log matching bytes.
$script:LoginPattern=[regex]::new(
    '(?i)(?:\bsk-(?:proj-|svcacct-)?[a-z0-9_-]{24,}|\beyJ[a-z0-9_-]{12,}\.[a-z0-9_-]{10,}\.[a-z0-9_-]{8,}|\bBearer[ \t]+[a-z0-9._~+/=-]{20,}|\b(?:openai_api_key|auth_token|api[_-]?key|(?:access|refresh|id|bearer|session)[_-]?token|oauth:tokenCache(?:V2)?|sessionToken)["'']?\s{0,32}[:=]\s{0,32}["''][^"''\s]{6,})',
    [Text.RegularExpressions.RegexOptions]'CultureInvariant,Compiled',[timespan]::FromSeconds(3))
function Assert-NoLoginData([Stream]$inputStream,[string]$key){
    $reader=[StreamReader]::new($inputStream,[Text.Encoding]::UTF8,$true,65536,$true)
    $buffer=[char[]]::new(65536)
    $tail=''
    try {
        while(($count=$reader.Read($buffer,0,$buffer.Length)) -gt 0){
            $chunk=($tail+[string]::new($buffer,0,$count)).Replace([string][char]0,'').Replace('\"','"')
            if($script:LoginPattern.IsMatch($chunk)){throw "Possible sign-in material in $key. Operation blocked."}
            $tail=$chunk.Substring([math]::Max(0,$chunk.Length-1024))
        }
    }finally{$reader.Dispose()}
}
function Get-FileGroup([string]$key){
    return ($key -replace '(\.(?:sqlite\d*|db))-(wal|shm|journal)$','$1')
}
function Protect-Inventory($map,[hashtable]$withheld,[bool]$live=$false){
    $groups=@{}
    foreach($key in $map.Keys){
        if($script:LoginPattern.IsMatch($key)){throw 'Potential credential in a file name. Backup stopped.'}
        $group=Get-FileGroup $key
        if($groups.Contains($group)){continue}
        try {
            $stream=[File]::Open($map[$key].FullName,'Open','Read','ReadWrite,Delete')
            try {Assert-NoLoginData $stream $key}finally{$stream.Dispose()}
        }catch{
            if(!$live -and $_.Exception.Message -notlike 'Possible sign-in material*'){throw}
            $groups[$group]=$true
        }
    }
    foreach($key in @($map.Keys)){
        $group=Get-FileGroup $key
        if($groups.Contains($group)){
            $withheld[$group]=$true
            $map.Remove($key)
        }
    }
    if($withheld.Count){Write-Warn2 "Protected $($withheld.Count) file groups. Excluded from this operation and left on disk."}
}
function Test-Archive([string]$path,[string]$extract='',[string[]]$categories=@('All')){
    Assert-PlainPath $path
    $zip=[ZipFile]::OpenRead($path)
    try {
        $entry=$zip.GetEntry('_manifest.json')
        if(!$entry -or $entry.Length -gt 128MB){throw 'Missing or oversized manifest.'}
        $checkStream=$entry.Open()
        try {Assert-NoLoginData $checkStream '_manifest.json'}finally{$checkStream.Dispose()}
        $reader=[StreamReader]::new($entry.Open())
        try {$m=ConvertFrom-Json -InputObject $reader.ReadToEnd() -AsHashtable -DateKind String}
        finally {$reader.Dispose()}
        $filtered=$m.format -cin 'codex-filtered-v1','codex-filtered-settings-v1'
        if((!$filtered -and $m.format -cnotin 'codex-desktop-backup-v2',$script:SettingsFormat) -or $m.full -isnot [bool] -or $m.live -isnot [bool] -or
           $m.files -isnot [Collections.IDictionary] -or $m.files.Count -ne $zip.Entries.Count-1 -or !$m.files.Count){throw 'Unexpected archive format or count.'}
        if($filtered){
            if($m.withheld -isnot [Collections.IDictionary] -or !$m.withheld.Count){throw 'Missing protected file groups.'}
            if($m.format -eq 'codex-filtered-settings-v1'){$m.format=$script:SettingsFormat}
        }else{$m.withheld=@{}}
        $seen=@{}
        foreach($e in $zip.Entries){
            $key=$e.FullName
            $seen.Add($key,1)
            if($key -ceq '_manifest.json'){continue}
            $null=Get-LocalPath $key
            if($m.withheld.Contains((Get-FileGroup $key))){throw 'Archive includes a protected group.'}
            if($m.format -eq $script:SettingsFormat -and ($m.full -or $m.live -or (Get-Part $key) -notin $script:SettingsParts)){throw 'Invalid settings archive scope.'}
            if(!$m.files.Contains($key) -or (!$m.full -and (Get-Part $key) -eq 'Cache')){throw "Unexpected archive entry $key"}
            $record=$m.files[$key]
            if($record.size -ne $e.Length -or $record.sha256 -cnotmatch '^[A-F0-9]{64}$'){throw "Invalid record $key"}
            $s=$e.Open()
            try {$sha=[Convert]::ToHexString([SHA256]::HashData($s))}finally{$s.Dispose()}
            if($sha -cne $record.sha256){throw "SHA-256 mismatch $key"}
            $s=$e.Open()
            try {Assert-NoLoginData $s $key}finally{$s.Dispose()}
        }
        if($extract){
            foreach($e in $zip.Entries){
                $key=$e.FullName
                if($key -ceq '_manifest.json'){continue}
                if('All' -notin $categories -and (Get-Category $key) -notin $categories){continue}
                $sha=$m.files[$key].sha256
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
    if($script:LoginPattern.IsMatch($name)){throw 'Unsafe backup label.'}
    if($name -cnotmatch '^[A-Za-z0-9._-]{1,57}$'){throw 'Use 1-57 letters, digits, dots, underscores or hyphens.'}
    $file='codex-backup_'+(Get-Date -Format yyyyMMdd-HHmmss)+'_'+$name+'_'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.zip'
    $path=Join-Path $script:BackupDir $file
    Write-Step "Scanning Codex for $file"
    $items=Get-SnapshotInventory $IncludeCache.IsPresent $PreferencesOnly.IsPresent
    $withheld=@{}
    Protect-Inventory $items $withheld $LiveCopy.IsPresent
    if(!$items.Count){throw 'No managed data found.'}
    $bytes=Get-Total $items.Values Length
    if([DriveInfo]::new([Path]::GetPathRoot($path)).AvailableFreeSpace -lt $bytes+512MB){throw 'Insufficient free space for backup.'}
    $m=[ordered]@{format='codex-desktop-backup-v2';version=$script:ToolVersion;created=[DateTimeOffset]::Now.ToString('o')
        label=$name;full=$IncludeCache.IsPresent;live=$LiveCopy.IsPresent;skipped=@();files=[ordered]@{}}
    if($PreferencesOnly){$m.format=$script:SettingsFormat}
    if($withheld.Count){
        $m.withheld=$withheld
        $m.format=if($PreferencesOnly){'codex-filtered-settings-v1'}else{'codex-filtered-v1'}
    }
    $zip=[ZipFile]::Open("$path.partial",'Create')
    try {
        foreach($key in $items.Keys){
            $info=$items[$key]
            $share=[FileShare]::Read
            try {$src=[File]::Open($info.FullName,'Open','Read',$share)}
            catch {if(!$LiveCopy){throw};$m.skipped+=$key;continue}
            try {
                Assert-NoLoginData $src $key
                $src.Position=0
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
        foreach($key in @($after.Keys)){if($withheld.Contains((Get-FileGroup $key))){$after.Remove($key)}}
        if($after.Count -ne $items.Count){throw 'Profile changed during backup.'}
        foreach($key in $items.Keys){
            if($PreferencesOnly -and (Get-FileHash -LiteralPath $items[$key].FullName).Hash -cne $m.files[$key].sha256){throw "Changed during backup: $key"}
            if(!$after.Contains($key) -or $after[$key].Length -ne $items[$key].Length -or
               $after[$key].LastWriteTimeUtc -ne $items[$key].LastWriteTimeUtc){throw "Changed during backup: $key"}
        }
    }
    [File]::Move("$path.partial",$path)
    $result=if($LiveCopy){'live'}else{'ok'}
    Add-CodexEvent @{action='Backup';result=$result;file=$file;files=$m.files.Count;skipped=$m.skipped.Count;protected=$withheld.Count;bytes=$bytes}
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
