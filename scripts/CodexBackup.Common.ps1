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
using namespace System.Security.AccessControl
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:ToolVersion='2.4.0'
$script:SettingsParts='Instructions','Settings','Skills'
$script:SettingsFormat='codex-desktop-settings-v2'
$script:ProjectRoot=Split-Path -Parent $PSScriptRoot
$script:BackupDir=Join-Path $script:ProjectRoot 'Backups'
$script:TagPattern='^codex-backup_[0-9]{8}-[0-9]{6}_[A-Za-z0-9._-]{1,64}$'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent().User
$script:PartsList='Instructions','Settings','Skills','Plugins','Sessions','Desktop','Other'
$script:Roots=[ordered]@{
    Codex="$HOME\.codex"
    Agents="$HOME\.agents"
    Desktop="$env:LOCALAPPDATA\Packages\OpenAI.Codex_2p2nqsd0c76g0\LocalCache\Roaming\Codex"
    Logs="$env:LOCALAPPDATA\Packages\OpenAI.Codex_2p2nqsd0c76g0\LocalCache\Local\Codex\Logs"
    Overlay="$env:LOCALAPPDATA\CodexContextOverlay"
}
function Assert-Profile {
    if(!$IsWindows){throw 'Windows required.'}
    if($env:CODEX_HOME -and [Path]::GetFullPath($env:CODEX_HOME).TrimEnd('\') -ne $script:Roots.Codex){
        throw 'Custom CODEX_HOME detected. This build supports the default Windows profile only.'
    }
    if(![Directory]::Exists($script:Roots.Codex)){throw 'Default Codex profile not found.'}
    foreach($root in $script:Roots.Values){
        Assert-PlainPath $root
        if($script:ProjectRoot.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase) -or $root -eq $script:ProjectRoot){throw 'Move the utility outside the source profile.'}
    }
}
function Assert-PlainPath([string]$path){
    for($p=[Path]::GetFullPath($path);$p;$p=[Path]::GetDirectoryName($p)){
        try {if([File]::GetAttributes($p) -band 1024){throw "Linked path refused: $p"}}
        catch [FileNotFoundException],[DirectoryNotFoundException] {continue}
    }
}
function Open-PrivateFolder($path) {
    $acl=[DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([FileSystemAccessRule]::new($identity,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    $dir=[FileSystemAclExtensions]::CreateDirectory($acl,$path)
    $actual=[FileSystemAclExtensions]::GetAccessControl($dir)
    if(($dir.Attributes -band 1024) -or !$actual.AreAccessRulesProtected -or
       $actual.GetOwner([Security.Principal.SecurityIdentifier]) -ne $identity -or
       $actual.GetSecurityDescriptorSddlForm('Access') -ne $acl.GetSecurityDescriptorSddlForm('Access')){
        throw "Expected private directory owned by current user at $path"
    }
}
function Test-Running {
    return [bool](Get-Process -Name Codex,codex-code-mode-host,codex-computer-use-swift -ErrorAction SilentlyContinue)
}
function Assert-Closed {
    if(Test-Running){throw 'Quit Codex Desktop, CLI and IDE agents first. No process will be stopped.'}
}

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host "    $Text" -ForegroundColor Green }
function Write-Warn2([string]$Text){ Write-Host "    WARNING: $Text" -ForegroundColor Yellow }
function Write-Info([string]$Text) { Write-Host "    $Text" }

# Sum of numbers, or of one property; 0 for no input (Measure-Object returns nothing then).
function Get-Total($Items, [string]$Property) {
    [long]$t = 0
    foreach ($i in $Items) { if ($null -ne $i) { $t += [long]$(if ($Property) { $i.$Property } else { $i }) } }
    return $t
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N1} KB' -f ($Bytes / 1KB) }
    return "$Bytes B"
}


function Add-CodexEvent([hashtable]$entry){
    Assert-PlainPath "$script:BackupDir\history.jsonl"
    $entry.time=[DateTimeOffset]::Now.ToString('o')
    $entry.tool=$script:ToolVersion
    [File]::AppendAllText("$script:BackupDir\history.jsonl",($entry|ConvertTo-Json -Depth 5 -Compress)+[Environment]::NewLine)
}
function Get-BackupFile {
    if(!(Test-Path -LiteralPath $script:BackupDir)){return}
    Get-ChildItem -LiteralPath $script:BackupDir -File -Filter 'codex-backup_*.zip' |
        Where-Object {$_.BaseName -cmatch $script:TagPattern -and !($_.Attributes -band 1024)} | Sort-Object Name -Descending
}
function Stop-Cancelled {throw [OperationCanceledException]::new('Cancelled.')}
function Confirm-Word($word){
    if((Read-Host "Type $word to continue") -cne $word){Stop-Cancelled}
}
# One allowlist is used for scanning, archive validation, restore and reset.
# Unknown folders and browser/account stores are outside management.
function Get-Part([string]$key){
    if($key -match '(^|/)(\.?(auth|credentials?|oauth|tokens?|secrets?|sessions?[-_]tokens?|access[-_]tokens?|refresh[-_]tokens?|id[-_]tokens?)([._~-](?![^/]*\.(md|js|mjs|ts|py)$|md$|js$|mjs$|ts$|py$)[^/]*)?|cookies[^/]*|login data[^/]*|web data[^/]*|local state[^/]*|cap_sid|installation_id|\.codex|Network|Partitions|IndexedDB|Local Storage|Session Storage|Service Worker|\.sandbox-secrets)(/|$)'){return}
    if($key -match '^Desktop/(Cache|GPUCache|Code Cache|DawnGraphiteCache|DawnWebGPUCache|Crashpad)/'){return}
    if($key -match '(^|/)(\.?credentials(\..*)?|auth\.json.*|cookies(-journal)?|Local State|\.env(\..*)?|[^/]*\.(key|pfx|pem)|\.git|\.sandbox-secrets|\.ssh|\.npmrc|\.netrc)(/|$)'){return}
    switch -Regex ($key){
        '^Codex/AGENTS(\.override)?\.md(\.bak)?$' {return 'Instructions'}
        '^Codex/(config\.toml|hooks\.json|keybindings\.json|rules/.*|hooks/.*|prompts/.*|profiles/.*|automations/.*)$' {return 'Settings'}
        '^Codex/skills/\.system(/|$)' {return}
        '^(Codex|Agents)/skills/.+|^Agents/\.skill-lock\.json$' {return 'Skills'}
        '^Codex/(agents|commands|marketplaces|extensions)/|^Codex/plugins/(?!cache/openai-(primary-runtime|bundled)(/|$)|\.plugin-appserver/|\.remote-plugin-install-staging/)|^Agents/plugins/' {return 'Plugins'}
        '^Codex/(sessions/|archived_sessions/|attachments/|memories(_v2)?/|sqlite/|history\.jsonl$|session_index\.jsonl$|external_agent_session_imports\.json$|(?:thread_history|state|turn_metadata|memories(?:_v2)?|queue|goals)_\d+\.sqlite(?:-wal|-shm)?$)' {return 'Sessions'}
        '^Codex/(\.codex-global-state\.json(\.bak)?|\.codex-global-state\.sqlite(-wal|-shm)?|pets/.+)$|^Desktop/(Preferences|browser-sidebar-local-servers\.json)$|^Overlay/state/' {return 'Desktop'}
        '^Codex/(generated_images|visualizations|dictation-history|ambient-suggestions)/|^Codex/transcription-history\.jsonl$' {return 'Other'}
        '^Codex/(cache/|log/|logs_\d+\.sqlite(-wal|-shm)?$|sandbox\.log$|models_cache\.json$)|^Logs/' {return 'Cache'}
    }
}
function Get-LocalPath([string]$key){
    if($key -cnotmatch '^(Codex|Agents|Desktop|Logs|Overlay)/[^/]' -or
       $key -match '[\\:*?"<>|\x00-\x1f]|//|/$|[. ](/|$)|(^|/)(con|nul|prn|aux|com[0-9]|lpt[0-9])(\.|/|$)' -or !(Get-Part $key)){throw "Unmanaged path: $key"}
    $root,$rel=$key.Split('/',2)
    $base=$script:Roots[$root]
    $path=[Path]::GetFullPath((Join-Path $base $rel))
    if(!$path.StartsWith("$base\",[StringComparison]::OrdinalIgnoreCase)){throw 'Outside root.'}
    return $path
}
function Get-Inventory([bool]$full,[hashtable]$resetScan){
    $map=@{}
    foreach($root in $script:Roots.Keys){
        $base=$script:Roots[$root]
        if(!(Test-Path -LiteralPath $base) -or (!$full -and $root -eq 'Logs')){continue}
        $stack=[Collections.Generic.Stack[string]]::new()
        $stack.Push($base)
        while($stack.Count){
            $dir=$stack.Pop()
            foreach($item in [DirectoryInfo]::new($dir).EnumerateFileSystemInfos()){
                $key=$root+'/'+$item.FullName.Substring($base.Length+1).Replace('\','/')
                $isDir=($item.Attributes -band 16) -ne 0
                $probe=if($isDir){"$key/__file"}else{$key}
                $part=Get-Part $probe
                if($isDir -and $key -in 'Codex/plugins/cache/openai-primary-runtime','Codex/plugins/cache/openai-bundled'){continue}
                if($null -ne $resetScan -and !$part -and !$isDir -and !($item.Attributes -band 1024)){
                    if(Test-ResetResidue $key $item.FullName){$resetScan.extra.Add($key,$item)}
                }
                if(!$part -or ($part -eq 'Cache' -and !$full)){continue}
                if($item.Attributes -band 1024){throw "Linked item in managed scope: $key"}
                if($isDir){
                    if($null -ne $resetScan -and $part -ne 'Other' -and !($resetScan.keep -and $part -eq 'Sessions')){
                        $resetScan.dirs.Add($key,$item.FullName)
                    }
                    $stack.Push($item.FullName)
                    continue
                }
                if((Get-LocalPath $key) -cne $item.FullName){throw "Path mismatch $key"}
                $map.Add($key,$item)
            }
        }
    }
    return $map
}
function Get-Category($key){
    $part=Get-Part $key
    if($part -eq 'Cache'){return 'Other'}
    return $part
}
function Assert-Config($path){
    if([File]::Exists($path) -and [File]::ReadAllText($path) -match '(?im)^\s*["'']?(cli_auth_credentials_store|mcp_oauth_credentials_store|profile|model_provider|forced_login_method|forced_chatgpt_workspace_id|chatgpt_base_url|openai_base_url)["'']?\s*='){
        throw 'Account/provider overrides detected. Automatic settings replacement refused.'
    }
}
. "$PSScriptRoot\CodexCloud.ps1"
. "$PSScriptRoot\Backup-Codex.ps1"
. "$PSScriptRoot\Restore-Codex.ps1"
. "$PSScriptRoot\Reset-Codex.ps1"
