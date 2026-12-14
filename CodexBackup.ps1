#requires -Version 7.5
# Windows, PowerShell 7.5.5 / .NET 9, verified 2026-12
# https://learn.microsoft.com/dotnet/api/system.io.compression.ziparchive?view=net-9.0
# https://learn.microsoft.com/dotnet/api/system.io.filesystemaclextensions.createdirectory?view=net-9.0
# https://developers.openai.com/codex/auth
using namespace System.IO
using namespace System.IO.Compression
using namespace System.Security.AccessControl
using namespace System.Security.Cryptography
param([ValidateSet('Menu','Backup','Verify','Preview','Settings','Packages')]$Action='Menu')
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$identity=[Security.Principal.WindowsIdentity]::GetCurrent().User
$vault=Join-Path $PSScriptRoot 'Backups'
$profileRoot=$HOME
$roots=[ordered]@{
    Codex="$HOME\.codex"
    Agents="$HOME\.agents"
    Desktop="$env:LOCALAPPDATA\Packages\OpenAI.Codex_2p2nqsd0c76g0"
    Tools="$env:LOCALAPPDATA\OpenAI\Codex"
    Overlay="$env:LOCALAPPDATA\CodexContextOverlay"
    Documents="$HOME\Documents\Codex"
}
foreach($folder in Get-ChildItem "$env:LOCALAPPDATA\Packages\OpenAI.CodexPrimaryRuntime.*" -Directory){
    $roots[$folder.Name]=$folder.FullName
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
function Read-Manifest($zip){
    $reader=[StreamReader]::new($zip.GetEntry('manifest.json').Open())
    try {return ConvertFrom-Json -InputObject $reader.ReadToEnd() -AsHashtable -DateKind String}
    finally {$reader.Dispose()}
}
function Confirm-Archive($path,[switch]$Building){
    if(!$Building){
        if(([File]::GetAttributes($path) -band 1024) -or
            (Get-FileHash -LiteralPath $path).Hash -cne [File]::ReadAllText("$path.sha256")){
            throw 'Archive checksum mismatch or unsafe link.'
        }
    }
    $zip=[ZipFile]::OpenRead($path)
    try {
        $m=Read-Manifest $zip
        if($m.schema -ne 1 -or $m.owner -ne $identity.Value -or $zip.Entries.Count -ne ($m.files.Count+1)){throw 'Unexpected archive structure or owner.'}
        $seen=@{}
        foreach($entry in $zip.Entries){
            $n=$entry.FullName
            if($seen.ContainsKey($n) -or $n -match '(^/|\\|:|//|(^|/)\.{1,2}(/|$))'){throw "Unsafe entry $n"}
            $seen[$n]=1
            if($n -ceq 'manifest.json'){continue}
            if(!$m.files.Contains($n)){throw "Unexpected entry $n"}
            if($n.EndsWith('/')){
                if($entry.Length -or $m.files[$n] -ne 'dir'){throw "Invalid directory $n"}
                continue
            }
            $s=$entry.Open()
            try {$hash=[Convert]::ToHexString([SHA256]::HashData($s))} finally {$s.Dispose()}
            if($hash -cne $m.files[$n]){throw "Corrupt entry $n"}
        }
        Write-Host "Verified $($m.files.Count) entries. Status $($m.status). Exceptions $($m.issues.Count). Links recorded $($m.links.Count)."
        return $m
    } finally {$zip.Dispose()}
}
$settings=@('Codex/AGENTS.md','Codex/AGENTS.override.md','Codex/config.toml','Codex/hooks.json',
    'Codex/hooks','Codex/skills','Codex/rules','Codex/prompts','Codex/agents','Agents/skills')
function Test-Setting([string]$name){
    $name=$name.TrimEnd('/')
    return ($name -in $settings -or $name -match '^(Codex/(hooks|skills|rules|prompts|agents)|Agents/skills)/')
}
function New-Snapshot([switch]$SettingsOnly,[switch]$Packages,[string]$PackageZip='') {
    $live=Test-Running
    $id=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $temp=Join-Path $vault "$id.partial"
    $m=@{schema=1;owner=$identity.Value;roots=$roots;status='Offline';files=[ordered]@{};links=@{};issues=[Collections.Generic.List[string]]::new()}
    if($live){$m.status='Live'}
    if($SettingsOnly){$m.status='Settings'}
    if($Packages){$m.status='Packages'}
    if($PackageZip){$m.packageZip=[Path]::GetFileName($PackageZip)}
    $zip=[ZipFile]::Open($temp,'Create')
    try {
        foreach($key in $roots.Keys){
            if($SettingsOnly -and $key -notin 'Codex','Agents'){continue}
            $base=$roots[$key]
            if(!(Test-Path -LiteralPath $base)){
                if($key -in 'Codex','Desktop'){throw "Missing $base"}
                continue
            }
            Write-Host "Archiving $base"
            $top=Get-Item -Force -LiteralPath $base
            if(!$top.PSIsContainer -or ($top.Attributes -band 1024)){throw "Unexpected source $base"}
            if($SettingsOnly){
                $items=@(foreach($child in Get-ChildItem -Force -LiteralPath $base){
                    if(Test-Setting "$key/$($child.Name)"){
                        $child
                        if($child.PSIsContainer -and !($child.Attributes -band 1024)){
                            Get-ChildItem -LiteralPath $child.FullName -Force -Recurse
                        }
                    }
                })
            } else {$items=@($top)+@(Get-ChildItem -Force -LiteralPath $base -Recurse)}
            foreach($item in $items){
                $n=$key+'/'+$item.FullName.Substring($base.Length).TrimStart('\').Replace('\','/')
                if($item.Attributes -band 1024){
                    $m.links[$n]=$item.LinkTarget
                    continue
                }
                if($item.PSIsContainer){
                    $n=$n.TrimEnd('/')+'/'
                    [void]$zip.CreateEntry($n)
                    $m.files[$n]='dir'
                    continue
                }
                try {$src=[File]::Open($item.FullName,'Open','Read','ReadWrite,Delete')}
                catch {
                    $m.issues.Add("Unreadable $n")
                    continue
                }
                try {
                    $entry=$zip.CreateEntry($n,[CompressionLevel]::Fastest)
                    if($item.LastWriteTime.Year -in 1980..2107){$entry.LastWriteTime=$item.LastWriteTime}
                    $dest=$entry.Open()
                    $sha=[SHA256]::Create()
                    try {
                        $stream=[CryptoStream]::new($dest,$sha,'Write',$true)
                        try {
                            try {$src.CopyTo($stream)}
                            catch [IOException] {
                                if(($_.Exception.HResult -band 65535) -ne 33){throw}
                                $m.issues.Add("Range locked, truncated $n")
                            }
                            $stream.FlushFinalBlock()
                            $m.files[$n]=[Convert]::ToHexString($sha.Hash)
                        }
                        finally {$stream.Dispose()}
                    } finally {$dest.Dispose();$sha.Dispose()}
                    if($src.Position -ne $item.Length -or [File]::GetLastWriteTimeUtc($item.FullName) -ne $item.LastWriteTimeUtc){
                        $m.issues.Add("Changed $n")
                    }
                } finally {$src.Dispose()}
            }
        }
        if(!$Packages -and !$SettingsOnly -and (Test-Running)){$m.status='Live'}
        if($m.issues.Count){$m.status='Incomplete'}
        $writer=[StreamWriter]::new($zip.CreateEntry('manifest.json').Open())
        try {$writer.Write((ConvertTo-Json $m -Depth 6 -Compress))} finally {$writer.Dispose()}
    } finally {$zip.Dispose()}
    Write-Host 'Verifying compressed data...'
    $null=Confirm-Archive $temp -Building
    $path=Join-Path $vault "$id-$($m.status).zip"
    [File]::WriteAllText("$path.sha256",(Get-FileHash -LiteralPath $temp).Hash)
    [File]::Move($temp,$path)
    Write-Host "Saved $path"
    if($m.issues.Count){$m.issues | ForEach-Object {Write-Warning $_}}
    return $path
}
function Save-Packages {
    $roots=[ordered]@{}
    foreach($pkg in Get-AppxPackage -Name 'OpenAI.Codex*' | Sort-Object PackageFullName){
        if($pkg.Name -eq 'OpenAI.Codex' -or $pkg.Name -like 'OpenAI.CodexPrimaryRuntime.*'){
            if(![Directory]::Exists($pkg.InstallLocation)){throw 'Missing Windows package directory.'}
            $roots[$pkg.PackageFullName]=$pkg.InstallLocation
        }
    }
    if(!($roots.Keys -like 'OpenAI.Codex_*')){throw 'Codex Windows package not found.'}
    foreach($old in Get-ChildItem -LiteralPath $vault -Filter '*-Packages.zip' -File | Sort-Object Name -Descending){
        $z=[ZipFile]::OpenRead($old.FullName)
        try {$saved=Read-Manifest $z} finally {$z.Dispose()}
        if(($roots.Keys -join '|') -eq ($saved.roots.Keys -join '|')){
            $null=Confirm-Archive $old.FullName
            Write-Host "Reusing $($old.Name)"
            return $old.FullName
        }
    }
    $result=New-Snapshot -Packages
    if(!$result.EndsWith('-Packages.zip')){throw 'Incomplete package backup.'}
    return $result
}
function Start-Utility {
    Open-PrivateFolder $vault
    $lock=[File]::Open("$vault\utility.lock",'OpenOrCreate','ReadWrite','None')
    try {
        if($Action -eq 'Packages'){$null=Save-Packages;return}
        if($Action -in 'Backup','Settings'){
            if($Action -eq 'Backup'){$path=New-Snapshot -PackageZip (Save-Packages)}
            else {$path=New-Snapshot -SettingsOnly}
            if($path.EndsWith('-Incomplete.zip')){throw 'Partial backup. Close all Codex processes and retry.'}
            return
        }
        Invoke-SettingsMenu
    } finally {$lock.Dispose()}
}
. "$PSScriptRoot\Settings.ps1"
if($MyInvocation.InvocationName -ne '.'){Start-Utility}
