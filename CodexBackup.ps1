#Requires -Version 7.5
# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer
# Modified 2026-12. Compatibility entry point. No raw profile copies.
param([ValidateSet('Menu','Backup','Verify','Preview','Settings','Packages')]$Action='Menu')
if($MyInvocation.InvocationName -eq '.'){throw 'Legacy backup functions retired.'}
$manager="$PSScriptRoot\scripts\CodexManager.ps1"
switch($Action){
    'Packages' {throw 'Legacy package backups retired. Use the current manager.'}
    'Settings' { & $manager -Action Backup -SettingsOnly -Label settings -NoOnline }
    'Preview'  { & $manager -Action SoftReset -DryRun -NoOnline }
    default    { & $manager -Action $Action -NoOnline }
}
exit $LASTEXITCODE
