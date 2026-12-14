#Requires -Version 7.5
# Use the current suite, which exercises the account exclusions.
& "$PSHOME\pwsh.exe" -NoProfile -File "$PSScriptRoot\tests\Test-Manager.ps1"
exit $LASTEXITCODE
