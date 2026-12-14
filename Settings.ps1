# Loaded by CodexBackup.ps1. Settings changes never operate on the Windows package.
function Get-SettingPath($relative){
    $key,$tail=$relative.Split('/',2)
    return Join-Path $roots[$key] $tail
}
function Show-Scope {
    Write-Host 'Settings replaced by restore or moved aside by reset (built-in skills preserved):'
    foreach($name in $settings){
        $path=Get-SettingPath $name
        if(Test-Path -LiteralPath $path){Write-Host "  $path"}
    }
    Write-Host 'Account storage, chats, memories, browser profile and project files are left in place.'
}
function Assert-LoginConfig($path){
    if([File]::Exists($path) -and [File]::ReadAllText($path) -match '(?im)^\s*["'']?(cli_auth_credentials_store|profile|model_provider|forced_login_method|forced_chatgpt_workspace_id|chatgpt_base_url|openai_base_url)["'']?\s*='){
        throw 'Account or provider override found in config.toml. Review before changing settings.'
    }
}
function Compare-Settings($m){
    $expected=@{}
    foreach($name in $m.files.Keys){
        if(Test-Setting $name){$expected[$name]=$m.files[$name]}
    }
    foreach($name in $m.links.Keys){if(Test-Setting $name){throw "Linked setting $name"}}
    $count=0
    foreach($name in $settings){
        $path=Get-SettingPath $name
        if(!(Test-Path -LiteralPath $path)){continue}
        $first=Get-Item -LiteralPath $path -Force
        if($first.Attributes -band 1024){throw "Linked setting $path"}
        $items=@($first)
        if($first.PSIsContainer){$items+=@(Get-ChildItem -LiteralPath $path -Force -Recurse)}
        foreach($item in $items){
            if($item.Attributes -band 1024){throw "Linked setting inside $path"}
            $key=$name+$item.FullName.Substring($path.Length).Replace('\','/')
            if($item.PSIsContainer){$key+='/';$hash='dir'}
            else {$hash=(Get-FileHash -LiteralPath $item.FullName).Hash;$count++}
            if($expected[$key] -cne $hash){throw "Changed or missing from backup $key"}
            $expected.Remove($key)
        }
    }
    if($expected.Count){throw 'Settings changed since snapshot.'}
    Write-Host "Matched $count settings files against disk."
}
function Expand-Checked($path,$destination,[switch]$OnlySettings){
    $zip=[ZipFile]::OpenRead($path)
    try {
        $m=Read-Manifest $zip
        foreach($n in $m.links.Keys){if(Test-Setting $n){throw "Cannot restore linked setting $n"}}
        foreach($entry in $zip.Entries){
            $n=$entry.FullName
            if($n -eq 'manifest.json' -or ($OnlySettings -and !(Test-Setting $n))){continue}
            if($OnlySettings -and $n -match '^Codex/skills/\.system(/|$)'){continue}
            if($n -match '(^/|\\|:|//|[. ](/|$)|(^|/)(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|/|$))'){throw "Unsafe path $n"}
            $target=[Path]::GetFullPath((Join-Path $destination $n))
            if(!$target.StartsWith($destination+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Path escapes staging area.'}
            if($n.EndsWith('/')){[void][Directory]::CreateDirectory($target);continue}
            [void][Directory]::CreateDirectory([Path]::GetDirectoryName($target))
            [ZipFileExtensions]::ExtractToFile($entry,$target,$false)
            if((Get-FileHash -LiteralPath $target).Hash -cne $m.files[$n]){throw "Extract verification failed $n"}
        }
    } finally {$zip.Dispose()}
}
function Move-Setting($source,$target){
    [void][Directory]::CreateDirectory([Path]::GetDirectoryName($target))
    if([Directory]::Exists($source)){[Directory]::Move($source,$target)}
    else {[File]::Move($source,$target)}
}
function Set-LocalSettings($archive,$before){
    Assert-Closed
    foreach($key in 'Codex','Agents'){
        $base=$roots[$key]
        if([Path]::GetPathRoot($base) -ne [Path]::GetPathRoot($profileRoot) -or
           ((Test-Path -LiteralPath $base) -and ([File]::GetAttributes($base) -band 1024))){throw "Unsafe root $base"}
    }
    Assert-LoginConfig "$($roots.Codex)\config.toml"
    Compare-Settings $before
    $work=Join-Path $profileRoot ("CodexSettingsRollback-"+[guid]::NewGuid().ToString('N'))
    Open-PrivateFolder $work
    $stage="$work\incoming"
    [void][Directory]::CreateDirectory($stage)
    if($archive){
        Expand-Checked $archive $stage -OnlySettings
        Assert-LoginConfig "$stage\Codex\config.toml"
    }
    $system="$($roots.Codex)\skills\.system"
    if([Directory]::Exists($system)){
        [void][Directory]::CreateDirectory("$stage\Codex\skills")
        Copy-Item -LiteralPath $system -Destination "$stage\Codex\skills\.system" -Recurse -Force
    }
    $undo=[Collections.Generic.Stack[object]]::new()
    Write-Host "Original settings retained in $work\original"
    try {
        foreach($name in $settings){
            Assert-Closed
            $current=Get-SettingPath $name
            $original=Join-Path "$work\original" $name
            $new=Join-Path $stage $name
            if(Test-Path -LiteralPath $current){
                Move-Setting $current $original
                $undo.Push(@($original,$current))
            }
            if(Test-Path -LiteralPath $new){
                Move-Setting $new $current
                $undo.Push(@($current,$new))
            }
        }
        Assert-Closed
    } catch {
        $problem=$_
        while($undo.Count){
            $pair=$undo.Pop()
            try {Move-Setting $pair[0] $pair[1]} catch {Write-Warning "Rollback failed. Inspect $work before reopening Codex. $_"}
        }
        throw $problem
    }
    Write-Host 'Settings operation complete. Reopen Codex Desktop and check your account.'
}
function Select-Snapshot {
    $list=@(Get-ChildItem -LiteralPath $vault -File -Filter '*.zip' | Sort-Object Name -Descending)
    if(!$list.Count){throw 'No ZIP history found.'}
    for($i=0;$i -lt $list.Count;$i++){Write-Host "[$($i+1)] $($list[$i].Name)"}
    $choice=Read-Host 'Archive number (Enter cancels)'
    if(!$choice){return}
    if($choice -notmatch '^[1-9]\d*$' -or [int]$choice -gt $list.Count){throw 'Invalid number.'}
    return $list[[int]$choice-1].FullName
}
function Invoke-SettingsMenu {
    if($Action -eq 'Preview'){Show-Scope;return}
    if($Action -eq 'Verify'){$op='2'}
    else {
        Write-Host @'
Codex Desktop | Local ZIP history
[1] Back up Codex data and installed packages (quit Codex first)
[2] History and verification
[3] Reset custom settings after a new offline backup
[4] Restore settings from history after a new offline backup
[5] Extract Offline or Packages ZIP to a separate private folder
[6] Back up settings only
[0] Exit
ZIPs contain private data. Keep them local. No automatic deletion.
'@
        $op=Read-Host 'Choose'
    }
    if($op -eq '0'){return}
    if($op -eq '6'){$null=New-Snapshot -SettingsOnly;return}
    $archive=$null
    if($op -in '2','4','5'){
        $archive=Select-Snapshot
        if(!$archive){return}
        $info=Confirm-Archive $archive
        if($op -eq '2'){$info.issues | ForEach-Object {Write-Warning $_};return}
        if($op -eq '5'){
            if($info.issues.Count -or $info.status -notin 'Offline','Packages'){throw 'Choose an Offline or Packages ZIP.'}
            $dest=Join-Path $vault ('Recovered-'+[guid]::NewGuid().ToString('N'))
            Open-PrivateFolder $dest
            Write-Host "Extracting private data into $dest"
            Expand-Checked $archive $dest
            Write-Host 'Extraction verified. Links were recorded only. Live data unchanged.'
            return
        }
        if($info.issues.Count -or $info.status -notin 'Offline','Settings'){throw 'Choose a clean Offline or Settings archive.'}
    }
    if($op -notin '1','3','4'){throw 'Invalid selection.'}
    Assert-Closed
    if($op -ne '1'){
        Show-Scope
        $word=if($archive){'RESTORE'}else{'RESET'}
        if((Read-Host "Type $word to continue") -cne $word){return}
        Assert-Closed
    }
    $packagePath=Save-Packages
    Assert-Closed
    $fresh=New-Snapshot -PackageZip $packagePath
    if(!$fresh.EndsWith('-Offline.zip')){throw 'Offline backup required. Settings unchanged.'}
    if($op -eq '1'){return}
    $before=Confirm-Archive $fresh
    if($archive){$null=Confirm-Archive $archive}
    Set-LocalSettings $archive $before
}
