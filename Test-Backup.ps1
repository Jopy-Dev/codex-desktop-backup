# Independent local fixture. No real Codex state is modified.
. "$PSScriptRoot\CodexBackup.ps1"
$profileRoot=Join-Path $env:TEMP ('Fixture-'+[guid]::NewGuid().ToString('N'))
Open-PrivateFolder $profileRoot
$vault="$profileRoot\Backups"
Open-PrivateFolder $vault
$roots=[ordered]@{Codex="$profileRoot\.codex";Agents="$profileRoot\.agents";Desktop="$profileRoot\app"}
function Test-Running {return $false}
function Assert-Rejected([scriptblock]$attempt){
    try {& $attempt} catch {Write-Host "Expected failure: $_";return}
    throw 'Missing expected rejection'
}
function Assert-Value($file,$text){
    if([IO.File]::ReadAllText($file) -cne $text){throw "Wrong value $file"}
}
foreach($relative in 'app','app\empty','.agents\skills','.codex\skills\.system','.codex\skills\demo','.codex\rules','.codex\hooks'){
    [void][IO.Directory]::CreateDirectory("$profileRoot\$relative")
}
$sample=$roots.Codex
foreach($name in 'AGENTS.md','config.toml','skills\.system\base','skills\demo\test.txt','hooks.json','hooks\demo','rules\default.rules'){
    [IO.File]::WriteAllText("$sample\$name",'original')
}
[IO.File]::SetAttributes("$sample\hooks.json",'Hidden')
[IO.File]::WriteAllText("$sample\auth.json",'fixture')
[IO.File]::WriteAllText("$sample\history",'old')
[IO.File]::WriteAllText("$profileRoot\app\preferences",'profile')
$full=New-Snapshot
$manifest=Confirm-Archive $full
if($manifest.status -ne 'Offline'){throw 'Expected offline'}
Expand-Checked $full "$profileRoot\recovery"
Assert-Value "$profileRoot\recovery\Desktop\preferences" 'profile'
if(!(Test-Path "$profileRoot\recovery\Desktop\empty")){throw 'Empty directory missing'}
$clean=New-Snapshot -SettingsOnly
$sm=Confirm-Archive $clean
if($sm.files.Contains('Codex/auth.json')){throw 'Unexpected account file'}
[IO.File]::WriteAllText("$sample\auth.json",'current')
[IO.File]::WriteAllText("$sample\history",'new')
Set-LocalSettings $null $manifest
if((Test-Path "$sample\AGENTS.md") -or (Test-Path "$sample\skills\demo") -or (Test-Path "$sample\hooks.json")){throw 'Reset failed'}
Assert-Value "$sample\skills\.system\base" 'original'
[IO.File]::WriteAllText("$sample\config.toml",'different')
$next=New-Snapshot
Set-LocalSettings $clean (Confirm-Archive $next)
Compare-Settings $sm
Assert-Value "$sample\auth.json" 'current'
Assert-Value "$sample\history" 'new'
Assert-Value "$profileRoot\app\preferences" 'profile'
function Save-Packages {return "$vault\fixture-Packages.zip"}
$script:responses=[Collections.Generic.Queue[string]]::new()
function Read-Host($Prompt){return $script:responses.Dequeue()}
$script:responses.Enqueue('3')
$script:responses.Enqueue('RESET')
Invoke-SettingsMenu
if(Test-Path "$sample\config.toml"){throw 'Menu reset failed'}
$script:responses.Enqueue('4')
$script:responses.Enqueue('1')
$script:responses.Enqueue('RESTORE')
Invoke-SettingsMenu
Compare-Settings $sm
Assert-Value "$sample\auth.json" 'current'
Assert-Value "$sample\history" 'new'
$script:calls=0
function Assert-Closed {$script:calls++;if($script:calls -eq 4){throw 'Simulated interruption'}}
Assert-Rejected {Set-LocalSettings $null $sm}
Compare-Settings $sm
[IO.File]::WriteAllText("$sample\config.toml",'cli_auth_credentials_store = "keyring"')
Assert-Rejected {Assert-LoginConfig "$sample\config.toml"}
Assert-Rejected {Compare-Settings $sm}
[IO.File]::AppendAllText($clean,'damage')
Assert-Rejected {Confirm-Archive $clean}
$bad="$profileRoot\bad.zip"
$z=[IO.Compression.ZipFile]::Open($bad,'Create')
[void]$z.CreateEntry('../escape')
$w=[IO.StreamWriter]::new($z.CreateEntry('manifest.json').Open())
$w.Write((ConvertTo-Json @{schema=1;owner=$identity.Value;files=@{'../escape'=''}}))
$w.Dispose()
$z.Dispose()
Assert-Rejected {Confirm-Archive $bad -Building}
Write-Host 'PASS. Fixture retained under' $profileRoot
