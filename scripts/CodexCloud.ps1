# Codex Desktop Backup Manager | Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/codex-desktop-backup)
# Claude Desktop Backup Manager
# Copyright 2026 Mark Jommer (https://github.com/Jopy-Dev/claude-desktop-backup)
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
# Derivative works must keep this notice and the NOTICE file (Apache-2.0 Section 4).
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12 for Codex Desktop. Different paths, archive policy and workflow.
#Requires -Version 7.5
# Online backups: each backup zip is stored as one GitHub Release in a PRIVATE repository
# (default <your GitHub login>/codex-desktop-backup-files). Uses the GitHub CLI (gh) and its
# own sign-in; this tool never reads or stores a GitHub token. Dot-sourced by CodexBackup.Common.ps1.
# GitHub CLI 2.89.0, verified 2026-12. See README.md for commands and sources.

$script:CloudRepoName = 'codex-desktop-backup-files'
$script:CloudConfigFile = Join-Path $script:ProjectRoot 'cloud.json'
$script:CloudPartSize = 1900MB
$script:CloudState = $null

function Get-GhPath {
    $c = Get-Command gh.exe -CommandType Application -ErrorAction SilentlyContinue
    $p = Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    if ($c) { return $c.Source }
    return $null
}

# Run gh with an argument array (no shell parsing). Returns exit code, stdout lines and stderr text.
function Invoke-Gh([string[]]$GhArgs) {
    $gh = Get-GhPath
    if (-not $gh) { throw 'GitHub CLI (gh) is not installed. Install it with: winget install --id GitHub.cli --exact' }
    $all = & $gh @GhArgs 2>&1
    $code = $LASTEXITCODE
    $err = @($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    $out = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    return [pscustomobject]@{ Code = $code; Out = $out; Err = $err }
}

# Whether online backups can be used: gh installed, signed in, repository exists and is private.
function Get-CloudStatus([switch]$Refresh) {
    if ($script:CloudState -and -not $Refresh) { return $script:CloudState }
    $s = [pscustomobject]@{ Ready = $false; Repo = $null; Exists = $false; Reason = $null }
    $script:CloudState = $s
    if (-not (Get-GhPath)) { $s.Reason = 'GitHub CLI (gh) is not installed'; return $s }
    if ((Invoke-Gh @('auth', 'status')).Code -ne 0) { $s.Reason = 'not signed in to GitHub CLI (run: gh auth login)'; return $s }
    $repo = $null
    if (Test-Path -LiteralPath $script:CloudConfigFile) {
        try { $repo = [string](Get-Content -LiteralPath $script:CloudConfigFile -Raw | ConvertFrom-Json).repo } catch { throw "Invalid cloud.json" }
        if (!$repo) {throw "Missing cloud.json repo"}
    }
    if (-not $repo) {
        $u = Invoke-Gh @('api', 'user', '--jq', '.login')
        if ($u.Code -ne 0 -or -not $u.Out) { $s.Reason = "could not read your GitHub login: $($u.Err)"; return $s }
        $repo = "$($u.Out[0].Trim())/$script:CloudRepoName"
    }
    if ($repo -notmatch '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$') { $s.Reason = "invalid repository name in cloud.json: $repo"; return $s }
    $s.Repo = $repo
    $v = Invoke-Gh @('repo', 'view', $repo, '--json', 'visibility', '--jq', '.visibility')
    if ($v.Code -ne 0) { $s.Reason = "repository $repo not found (menu option 6 creates it)"; return $s }
    $s.Exists = $true
    if ("$($v.Out)".Trim() -ne 'PRIVATE') { $s.Reason = "repository $repo is not private; online backups are refused"; return $s }
    $s.Ready = $true
    return $s
}

function Assert-CloudReady {
    $s = Get-CloudStatus -Refresh
    if (-not $s.Ready) { throw "Online backups are not available: $($s.Reason)." }
    return $s
}

# Create the private repository (with a README, because a release needs a commit to tag).
function New-CloudRepo {
    $s = Get-CloudStatus -Refresh
    if (-not $s.Repo) { throw "Online backups are not available: $($s.Reason)." }
    if ($s.Exists) {
        if (-not $s.Ready) { throw $s.Reason }
        Write-Ok "Private repository $($s.Repo) already exists."
        return $s
    }
    $r = Invoke-Gh @('repo', 'create', $s.Repo, '--private', '--add-readme', '--description', 'Private storage for Codex Desktop Backup Manager backups')
    if ($r.Code -ne 0) { throw "Could not create $($s.Repo): $($r.Err)" }
    $s = Get-CloudStatus -Refresh
    if (-not $s.Ready) { throw "Repository was created but is not usable: $($s.Reason)" }
    Write-Ok "Created private repository $($s.Repo)."
    Add-CodexEvent @{ action = 'Online setup'; repo = $s.Repo; result = 'ok' }
    return $s
}

# Online backups, newest first: Tag, Name, Size, Parts, Sha256, Created.
function Get-CloudBackup {
    $s = Assert-CloudReady
    # Drafts are unfinished uploads (gh publishes the release only after every file is uploaded).
    $jq = '.[] | select(.draft | not) | select(.tag_name | startswith("codex-backup_")) | {tag: .tag_name, created: .created_at, body: (.body // ""), assets: [.assets[] | {name: .name, size: .size}]} | tojson'
    $r = Invoke-Gh @('api', "repos/$($s.Repo)/releases?per_page=100", '--paginate', '--jq', $jq)
    if ($r.Code -ne 0) { throw "Could not list online backups: $($r.Err)" }
    $list = foreach ($line in $r.Out) {
        if (-not "$line".Trim()) { continue }
        $o = $line | ConvertFrom-Json
        if ($o.tag -cnotmatch $script:TagPattern) { continue }
        $sha = if ($o.body -match '(?m)^sha256:\s*([0-9A-Fa-f]{64})') { $Matches[1].ToUpperInvariant() } else { $null }
        [pscustomobject]@{
            Tag = $o.tag; Name = "$($o.tag).zip"; Created = $o.created; Sha256 = $sha
            Size = Get-Total @($o.assets) 'size'; Parts = @($o.assets).Count
        }
    }
    return @($list | Sort-Object Name -Descending)
}

# Upload one local backup zip as a release. Splits files of 1900 MB or more into parts.
function Publish-CloudBackup([string]$ZipPath) {
    $s = Assert-CloudReady
    $name = Split-Path -Leaf $ZipPath
    $tag = [System.IO.Path]::GetFileNameWithoutExtension($name)
    if ($tag -cnotmatch $script:TagPattern) { throw "Not a backup file of this tool: $name" }
    if (@(Get-CloudBackup | Where-Object Tag -eq $tag).Count -gt 0) { Write-Ok "$name is already online."; return }
    $manifest = Test-Archive $ZipPath
    if ($manifest.live) { throw 'Live snapshots cannot be uploaded.' }
    $size = (Get-Item -LiteralPath $ZipPath).Length
    $sha = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash
    $files = @($ZipPath)
    $tmp = $null
    try {
        if ($size -gt 999L * $script:CloudPartSize) {throw 'Too many release parts.'}
        if ($size -ge $script:CloudPartSize) {
            $tmp = Join-Path $script:BackupDir (".upload-"+[guid]::NewGuid().ToString("N"))
            if (Test-Path -LiteralPath $tmp) { throw "Temporary directory exists." }
            [void](New-Item -ItemType Directory -Path $tmp)
            Write-Step "Splitting $name into parts of $(Format-Size $script:CloudPartSize) (GitHub limit: 2 GiB per file)"
            $files = @(Split-BackupFile $ZipPath $tmp)
        }
        Write-Step "Uploading $name ($(Format-Size $size), $($files.Count) file(s)) to $($s.Repo)"
        $notes = "Codex Desktop Backup Manager backup`nsha256: $sha`nsize: $size`nparts: $($files.Count)"
        $r = Invoke-Gh (@('release', 'create', $tag) + $files + @('-R', $s.Repo, '--title', $tag, '--notes', $notes))
        if ($r.Code -ne 0) { throw "Upload failed: $($r.Err)" }
        $online = @(Get-CloudBackup | Where-Object Tag -eq $tag)
        if ($online.Count -ne 1 -or $online[0].Sha256 -ne $sha -or $online[0].Size -ne $size -or $online[0].Parts -ne $files.Count) {
            throw "Upload check failed: the online copy of $name is incomplete. Delete release $tag in $($s.Repo) and upload again."
        }
        Write-Ok "Uploaded and checked: $name"
        Add-CodexEvent @{ action = 'Upload'; file = $name; repo = $s.Repo; bytes = $size; parts = $files.Count; result = 'ok' }
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-TransferFolder $tmp }
    }
}

# Write <name>.001, .002, ... of at most $script:CloudPartSize bytes each. Returns the part paths.
function Split-BackupFile([string]$Path, [string]$OutDir) {
    $name = Split-Path -Leaf $Path
    $parts = [System.Collections.Generic.List[string]]::new()
    $buf = [byte[]]::new(4MB)
    $in = [System.IO.File]::OpenRead($Path)
    try {
        $i = 0
        while ($in.Position -lt $in.Length) {
            $i++
            $part = Join-Path $OutDir ('{0}.{1:000}' -f $name, $i)
            $out = [System.IO.File]::Create($part)
            try {
                $left = [long]$script:CloudPartSize
                while ($left -gt 0) {
                    $n = $in.Read($buf, 0, [int][Math]::Min($buf.Length, $left))
                    if ($n -le 0) { break }
                    $out.Write($buf, 0, $n)
                    $left -= $n
                }
            } finally { $out.Dispose() }
            $parts.Add($part)
        }
    } finally { $in.Dispose() }
    return $parts
}

# Download an online backup into backups\, join parts, check the SHA-256. Returns the zip path.
function Save-CloudBackup([string]$Tag) {
    $s = Assert-CloudReady
    $b = @(Get-CloudBackup | Where-Object Tag -eq $Tag)
    if ($b.Count -ne 1) { throw "Online backup not found: $Tag" }
    $b = $b[0]
    if (!$b.Sha256 -or $Tag -cnotmatch $script:TagPattern -or $b.Parts -lt 1 -or $b.Parts -gt 999) { throw "Missing checksum or unsupported release." }
    $dest = Join-Path $script:BackupDir $b.Name
    if (Test-Path -LiteralPath $dest) {
        $null=Test-Archive $dest
        if (-not $b.Sha256 -or (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $b.Sha256) { Write-Ok "$($b.Name) is already on this PC."; return $dest }
        throw "$($b.Name) on this PC differs from the online copy. Rename or delete the local file first."
    }
    $drive = [System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($script:BackupDir))
    if ($drive.AvailableFreeSpace -lt 2 * $b.Size + 256MB) { throw "Not enough free space on $($drive.Name) to download $(Format-Size $b.Size)." }
    $tmp = Join-Path $script:BackupDir (".download-"+[guid]::NewGuid().ToString("N"))
    if (Test-Path -LiteralPath $tmp) { throw "Temporary directory exists." }
    [void](New-Item -ItemType Directory -Path $tmp)
    $partial = "$tmp\joined.partial"
    try {
        Write-Step "Downloading $($b.Name) ($(Format-Size $b.Size)) from $($s.Repo)"
        $r = Invoke-Gh @('release', 'download', $Tag, '-R', $s.Repo, '-D', $tmp, '--clobber')
        if ($r.Code -ne 0) { throw "Download failed: $($r.Err)" }
        $got = @(Get-ChildItem -LiteralPath $tmp -File | Sort-Object Name)
        if ($got.Count -ne $b.Parts) { throw "Download incomplete: expected $($b.Parts) file(s), got $($got.Count)." }
        if ($got.Count -eq 1) {
            Move-Item -LiteralPath $got[0].FullName -Destination $partial -Force
        } else {
            $out = [System.IO.File]::Create($partial)
            try { foreach ($g in $got) { $in = [System.IO.File]::OpenRead($g.FullName); try { $in.CopyTo($out, 4MB) } finally { $in.Dispose() } } } finally { $out.Dispose() }
        }
        if ($b.Sha256) {
            $h = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
            if ($h -ne $b.Sha256) { throw "Downloaded file does not match the online checksum. Nothing was restored." }
        }
        $null = Test-Archive $partial
        Move-Item -LiteralPath $partial -Destination $dest
        Write-Ok "Downloaded and checked: $($b.Name)"
        Add-CodexEvent @{ action = 'Download'; file = $b.Name; repo = $s.Repo; bytes = $b.Size; result = 'ok' }
        return $dest
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-TransferFolder $tmp }
    }
}
function Remove-TransferFolder($path){
    $absolute=[IO.Path]::GetFullPath($path)
    if([IO.Path]::GetDirectoryName($absolute) -ne $script:BackupDir -or
       [IO.Path]::GetFileName($absolute) -notmatch '^\.(upload|download)-[0-9a-f]{32}$' -or
       ([IO.File]::GetAttributes($absolute) -band 1024)){throw 'Unexpected transfer folder.'}
    Remove-Item -LiteralPath $absolute -Recurse -Force
}
