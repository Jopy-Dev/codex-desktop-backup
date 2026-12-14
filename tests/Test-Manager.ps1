#Requires -Version 7.5
# Synthetic data only. No real CLI, GitHub or Codex profile operations.
. "$PSScriptRoot\..\scripts\CodexManager.ps1" -NoOnline
$base=Join-Path $env:TEMP ('CodexFixture-'+[guid]::NewGuid().ToString('N'))
Open-PrivateFolder $base
$script:BackupDir="$base\Backups"
$script:CloudConfigFile="$base\cloud.json"
$script:Roots=[ordered]@{Codex="$base\home";Desktop="$base\app";Agents="$base\agents";Logs="$base\logs";Overlay="$base\overlay"}
$script:running=$false
$script:signedOut=$false
$script:answer=''
$script:checks=0
if($env:CODEX_HOME){throw 'Run fixtures in a clean child process without CODEX_HOME.'}
function Test-Running {return $script:running}
function Assert-LogoutAvailable {}
function Invoke-CodexLogout {$script:signedOut=$true}
function Read-Host($prompt){return $script:answer}
function Invoke-Gh {throw 'External calls prohibited in fixtures'}
function Check($ok,$what){
    if(!$ok){throw "FAILED $what"}
    $script:checks++
    Write-Host "PASS $what"
}
function Reject([scriptblock]$test,$pattern){
    try {& $test}catch{Check ($_.Exception.Message -match $pattern) "reject $pattern";return}
    throw "Expected rejection $pattern"
}
function W($key,$value='initial'){
    $r,$n=$key.Split('/',2)
    $dest=Join-Path $script:Roots[$r] $n
    if(!$dest.StartsWith("$base\")){throw 'Unexpected test destination'}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
    [IO.File]::WriteAllText($dest,$value)
}
function V($key){
    $r,$n=$key.Split('/',2)
    $path=Join-Path $script:Roots[$r] $n
    if([IO.File]::Exists($path)){return [IO.File]::ReadAllText($path)}
    return 'absent'
}
$managed='Codex/AGENTS.md','Codex/config.toml','Codex/hooks.json','Codex/hooks/run.ps1','Codex/skills/custom/SKILL.md',
    'Codex/agents/demo.toml','Codex/plugins/cache/demo.txt','Codex/sessions/day/log.jsonl','Codex/memories/MEMORY.md',
    'Codex/state_5.sqlite','Codex/state_5.sqlite-wal','Codex/.codex-global-state.json','Codex/generated_images/sample.png',
    'Desktop/Preferences','Agents/skills/shared/instructions.txt','Overlay/state/test'
$excluded='Codex/auth.json','Codex/.credentials.json','Codex/skills/.system/base','Codex/browser/data','Codex/.sandbox-secrets/x',
    'Desktop/Network/Cookies','Desktop/Local State','Codex/skills/x/.env','Codex/unknown.txt'
foreach($key in $managed+$excluded+@('Desktop/Cache/data','Logs/a.log')){W $key}
Check ((Get-Inventory $false).Count -eq $managed.Count) 'default scope'
Open-PrivateFolder $script:BackupDir
$original=New-CodexBackup 'base'
$m=Test-Archive $original
Check ($m.files.Count -eq $managed.Count) 'archive manifest'
foreach($key in $excluded){Check (!$m.files.Contains($key)) "excluded $key"}
$fullPath=New-CodexBackup 'full' -IncludeCache
Check ((Test-Archive $fullPath).files.Count -eq $managed.Count+2) 'full archive'
$script:running=$true
Reject {New-CodexBackup} 'Quit Codex'
$settingsZip=New-CodexBackup 'settings' -PreferencesOnly
$sm=Test-Archive $settingsZip
Check ($sm.format -eq $script:SettingsFormat -and $sm.files.Count -eq 6) 'settings snapshot while running'
Reject {New-CodexBackup -PreferencesOnly -IncludeCache} 'cannot be combined'
$live=New-CodexBackup 'live' -LiveCopy
$BackupFile=$live
Reject {Invoke-Restore} 'Live archive'
$script:running=$false
$BackupFile=$settingsZip
$script:answer='RESTORE'
$Parts=@('All')
W 'Codex/AGENTS.md' 'different'
Invoke-Restore
Check ((V 'Codex/AGENTS.md') -eq 'initial' -and (V 'Codex/sessions/day/log.jsonl') -eq 'initial' -and (V 'Desktop/Preferences') -eq 'initial') 'scoped replace preserves sessions and desktop'
$Parts=@('Sessions')
Reject {Invoke-Restore} 'does not include'
$BackupFile=$original
$Parts=@('Instructions')
W 'Codex/AGENTS.md' 'edited'
W 'Codex/skills/extra/test'
W 'Codex/auth.json' 'current'
$script:answer='cancel'
Reject {Invoke-Restore} 'Cancelled'
Check ((V 'Codex/AGENTS.md') -eq 'edited') 'cancel leaves profile'
$script:answer='RESTORE'
Invoke-Restore
Check ((V 'Codex/AGENTS.md') -eq 'initial' -and (V 'Codex/skills/extra/test') -eq 'initial') 'selective restore'
$Parts=@('All')
$Mode='Merge'
Invoke-Restore
Check ((V 'Codex/skills/extra/test') -eq 'initial') 'merge keeps extra'
$Mode='Replace'
Invoke-Restore
Check ((V 'Codex/skills/extra/test') -eq 'absent') 'replace removes extra'
$KeepSessions=$true
$script:answer='RESET'
Invoke-Reset $false
Check ((V 'Codex/config.toml') -eq 'absent' -and (V 'Codex/hooks.json') -eq 'absent') 'settings reset'
Check ((V 'Codex/state_5.sqlite') -eq 'initial' -and (V 'Codex/sessions/day/log.jsonl') -eq 'initial') 'sessions preserved'
Check ((V 'Codex/auth.json') -eq 'current' -and !$script:signedOut) 'soft keeps sign-in'
Check ((V 'Desktop/Cache/data') -eq 'initial') 'optional caches kept'
$script:answer='RESTORE'
Invoke-Restore
foreach($key in $managed){Check ((V $key) -eq 'initial') "restored $key"}
$KeepSessions=$false
$DropSessions=$true
$script:answer='HARD RESET'
Invoke-Reset $true
Check ($script:signedOut -and (V 'Desktop/Cache/data') -eq 'absent' -and (V 'Codex/memories/MEMORY.md') -eq 'absent') 'hard reset, simulated logout'
Check ((V 'Codex/generated_images/sample.png') -eq 'initial') 'generated work preserved'
$script:answer='RESTORE'
Invoke-Restore
$script:counter=0
function Move-ManagedFile($from,$to){
    if(++$script:counter -eq 4){throw 'injected failure'}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
    [IO.File]::Move($from,$to)
}
$script:answer='RESET'
Reject {Invoke-Reset $false} 'injected failure'
Check (@($managed | Where-Object {(V $_) -ne 'initial'}).Count -eq 0) 'rollback'
W 'Codex/config.toml' 'cli_auth_credentials_store = "keyring"'
Reject {Invoke-Reset $false} 'overrides'
W 'Codex/config.toml'
Reject {Get-LocalPath 'Codex/skills/../../auth.json'} 'Unmanaged'
Reject {Get-LocalPath 'Codex/auth.json'} 'Unmanaged'
$bad="$base\bad.zip"
[IO.File]::Copy($original,$bad)
$zip=[IO.Compression.ZipFile]::Open($bad,'Update')
$zip.GetEntry('Codex/AGENTS.md').Delete()
$w=[IO.StreamWriter]::new($zip.CreateEntry('Codex/AGENTS.md').Open())
$w.Write('changed');$w.Dispose();$zip.Dispose()
Reject {Test-Archive $bad} 'SHA-256'
$script:answer='A'
Check (@(Select-Category $m @())[0] -eq 'All') 'interactive selection'
$Action='Backup'
Check ((Start-Manager) -eq 0) 'manager dispatch'
Check (@(Get-CodexEvent).Count -gt 10) 'history'
$Action='Extract'
$ExtractTo="$base\export"
Check ((Start-Manager) -eq 0 -and (Test-Path "$ExtractTo\Codex\AGENTS.md")) 'extract only'
Check ((Start-Manager) -eq 1) 'existing destination rejected'
$ExtractTo=''
$Action='Restore'
$Parts=@('Instructions,Settings')
$DryRun=$true
$beforeCount=@(Get-CodexEvent).Count
Check ((Start-Manager) -eq 0 -and @(Get-CodexEvent).Count -eq $beforeCount) 'dry run does not log or change profile'
$DryRun=$false
$script:answer='cancel'
Check ((Start-Manager) -eq 2) 'cancellation exit code'
$Action='SoftReset'
$script:answer='RESET'
$busy=[IO.File]::Open("$base\home\AGENTS.md",'Open','Read','None')
try {Check ((Start-Manager) -eq 1) 'locked file blocks reset'}finally{$busy.Dispose()}
Check ((V 'Codex/AGENTS.md') -eq 'initial') 'locked profile intact'
$lockFile=[IO.File]::Open("$script:BackupDir\utility.lock",'OpenOrCreate','ReadWrite','None')
try {Reject {Start-Manager} 'utility.lock'}finally{$lockFile.Dispose()}
$script:answer='cancel'
Reject {Invoke-Retention 1} 'Cancelled'
$script:answer='PRUNE'
$script:CloudPartSize=512
$script:repoPrivate=$false
$script:online=@{}
function Get-GhPath {return 'mock'}
function Invoke-Gh([string[]]$GhArgs){
    $out=@()
    switch($GhArgs[0]){
        auth {}
        repo {$out=@($(if($script:repoPrivate){'PRIVATE'}else{'PUBLIC'}))}
        api {
            if($GhArgs[1] -eq 'user'){$out=@('sample')}
            else{foreach($key in $script:online.Keys){
                $record=$script:online[$key]
                $assets=@(foreach($a in $record.data){@{name=$a.name;size=$a.content.Length}})
                $out+=(@{tag=$key;body=$record.notes;assets=$assets;created='2026-12-14'}|ConvertTo-Json -Depth 5 -Compress)
            }}
        }
        release {
            $tag=$GhArgs[2]
            if($GhArgs[1] -eq 'create'){
                $files=@(foreach($p in $GhArgs[3..([array]::IndexOf($GhArgs,'-R')-1)]){
                    @{name=[IO.Path]::GetFileName($p);content=[IO.File]::ReadAllBytes($p)}
                })
                $script:online[$tag]=@{data=$files;notes=$GhArgs[-1]}
            }elseif($GhArgs[1] -eq 'download'){
                $dir=$GhArgs[([array]::IndexOf($GhArgs,'-D')+1)]
                foreach($a in $script:online[$tag].data){[IO.File]::WriteAllBytes("$dir\$($a.name)",$a.content)}
            }else{throw 'unexpected mock action'}
        }
        default {throw 'unknown mock command'}
    }
    return [pscustomobject]@{Code=0;Out=$out;Err=''}
}
Reject {Publish-CloudBackup $original} 'not private'
$script:repoPrivate=$true
Reject {Publish-CloudBackup $live} 'Live snapshots'
foreach($path in $original,$fullPath){
    $digest=(Get-FileHash $path).Hash
    Publish-CloudBackup $path
    Publish-CloudBackup $path
    $tag=[IO.Path]::GetFileNameWithoutExtension($path)
    [IO.File]::Move($path,"$path.aside")
    $saved=Save-CloudBackup $tag
    Check ((Get-FileHash $saved).Hash -eq $digest) "mock cloud roundtrip ($($script:online[$tag].data.Count) parts)"
    $script:CloudPartSize=1900MB
}
Invoke-Retention 3
Check (@(Get-BackupFile | Where-Object {$_.Name -match '_pre-'}).Count -ge 3) 'retention protects safety backups'
Write-Host "TOTAL $script:checks passed. Fixture: $base"
