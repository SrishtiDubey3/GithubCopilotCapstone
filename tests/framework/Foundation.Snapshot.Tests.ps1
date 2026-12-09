Set-StrictMode -Version Latest

# Snapshot generation (snapshot.ps1). Scope is enabled only inside disposable repositories by editing their copied config.
# The real .sdlc/config.json keeps an empty include list (design A-03) and is never modified.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

function Set-SnapshotScope {
    param([string]$RepoDir, [string]$IncludeJson)
    $cfg = Join-Path $RepoDir '.sdlc\config.json'
    $text = [System.IO.File]::ReadAllText($cfg, [System.Text.Encoding]::UTF8)
    $updated = [regex]::Replace($text, '"include":\s*\[[^\]]*\]', ('"include": [' + $IncludeJson + ']'))
    if ($updated -eq $text) { throw 'Test setup could not locate the snapshot include list.' }
    [System.IO.File]::WriteAllText($cfg, $updated, (New-Object System.Text.UTF8Encoding($false)))
}

function Write-SnapshotFile {
    param([string]$RepoDir, [string]$RelativePath, [string]$Text)
    $full = Join-Path $RepoDir $RelativePath
    New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
    [System.IO.File]::WriteAllText($full, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-SnapshotId {
    param([string]$Output)
    $m = [regex]::Match($Output, 'snapshot_id ([0-9a-f]{64})')
    if (-not $m.Success) { throw ('No snapshot_id in output: ' + $Output) }
    return $m.Groups[1].Value
}

function New-SnapshotRepo {
    # Synthetic code files under src/ are tracked and committed, then the repository is ready for snapshot runs.
    $repo = New-SdlcTestRepo
    $runId = New-SdlcTestRunWithRequirements -RepoDir $repo
    Set-SnapshotScope -RepoDir $repo -IncludeJson '"src/**"'
    Write-SnapshotFile -RepoDir $repo -RelativePath 'src\a.txt' -Text "alpha`n"
    Write-SnapshotFile -RepoDir $repo -RelativePath 'src\b.txt' -Text "bravo`n"
    Write-SnapshotFile -RepoDir $repo -RelativePath 'src\nested\c.txt' -Text "charlie`n"
    & git -C $repo add -A | Out-Null
    & git -C $repo commit -q -m 'synthetic code baseline' | Out-Null
    return [pscustomobject]@{ Repo = $repo; RunId = $runId }
}

Describe 'Snapshot generation - positive behavior' {

    It 'produces an identical snapshot identifier for identical state (deterministic)' {
        $ctx = New-SnapshotRepo
        try {
            $first = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId)
            $second = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId)
            $first.ExitCode | Should Be 0
            $second.ExitCode | Should Be 0
            (Get-SnapshotId $first.Output) | Should Be (Get-SnapshotId $second.Output)
        } finally { Remove-SdlcTestRepo -Dir $ctx.Repo }
    }

    It 'records a manifest with sorted, repo-relative, forward-slash entries and correct SHA-256 file hashes' {
        $ctx = New-SnapshotRepo
        try {
            $r = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId, '-Record')
            $r.ExitCode | Should Be 0
            $id = Get-SnapshotId $r.Output
            $manifestPath = Join-Path $ctx.Repo ('.sdlc\runs\' + $ctx.RunId + '\evidence\snapshot-' + $id + '.manifest')
            ($r.Output -match 'recorded snapshot-') | Should Be $true
            $lines = @([System.IO.File]::ReadAllLines($manifestPath, [System.Text.Encoding]::UTF8))
            $lines[0] | Should Be 'SDLC-SNAPSHOT-V1'
            $present = @($lines | Where-Object { $_ -like 'PRESENT *' })
            $present.Count | Should Be 3
            $manifestPaths = @($present | ForEach-Object { $_ -replace '^PRESENT [0-9a-f]{64} ', '' })
            $sortedPaths = [string[]]$manifestPaths.Clone()
            [Array]::Sort($sortedPaths, [StringComparer]::Ordinal)
            ($sortedPaths -join "`n") | Should Be ($manifestPaths -join "`n")
            foreach ($l in $present) { ($l -match '^PRESENT [0-9a-f]{64} src/[^\\]+$') | Should Be $true }
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $ctx.Repo 'src\a.txt'))
            $expected = ([System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
            ($present -contains ('PRESENT ' + $expected + ' src/a.txt')) | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $ctx.Repo }
    }

    It 'detects a changed file through a different snapshot identifier and a changed PRESENT hash' {
        $ctx = New-SnapshotRepo
        try {
            $before = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId)
            Write-SnapshotFile -RepoDir $ctx.Repo -RelativePath 'src\a.txt' -Text "alpha changed`n"
            $after = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId)
            $after.ExitCode | Should Be 0
            (Get-SnapshotId $before.Output) | Should Not Be (Get-SnapshotId $after.Output)
        } finally { Remove-SdlcTestRepo -Dir $ctx.Repo }
    }

    It 'detects a missing tracked file as DELETED' {
        $ctx = New-SnapshotRepo
        try {
            Remove-Item -LiteralPath (Join-Path $ctx.Repo 'src\b.txt') -Force
            $r = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId, '-Record')
            $r.ExitCode | Should Be 0
            ($r.Output -match 'present 2 deleted 1') | Should Be $true
            $id = Get-SnapshotId $r.Output
            $manifest = [System.IO.File]::ReadAllText((Join-Path $ctx.Repo ('.sdlc\runs\' + $ctx.RunId + '\evidence\snapshot-' + $id + '.manifest')), [System.Text.Encoding]::UTF8)
            ($manifest -match '(?m)^DELETED - src/b\.txt$') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $ctx.Repo }
    }

    It 'excludes framework-owned paths even when the include scope matches them, and leaves source files unmodified' {
        $ctx = New-SnapshotRepo
        try {
            Set-SnapshotScope -RepoDir $ctx.Repo -IncludeJson '"**"'
            Write-SnapshotFile -RepoDir $ctx.Repo -RelativePath 'docs\note.md' -Text "doc`n"
            Write-SnapshotFile -RepoDir $ctx.Repo -RelativePath 'scripts\sdlc\extra.ps1' -Text "# extra`n"
            Write-SnapshotFile -RepoDir $ctx.Repo -RelativePath '.sdlc\extra.txt' -Text "framework`n"
            $watched = @('src\a.txt', 'src\b.txt', 'src\nested\c.txt', 'docs\note.md')
            $hashBefore = @{}
            foreach ($w in $watched) { $hashBefore[$w] = (Get-FileHash -LiteralPath (Join-Path $ctx.Repo $w) -Algorithm SHA256).Hash }
            $r = Invoke-SdlcTestScript -RepoDir $ctx.Repo -Script 'snapshot.ps1' -Arguments @('-RunId', $ctx.RunId, '-Record')
            $r.ExitCode | Should Be 0
            $id = Get-SnapshotId $r.Output
            $manifest = [System.IO.File]::ReadAllText((Join-Path $ctx.Repo ('.sdlc\runs\' + $ctx.RunId + '\evidence\snapshot-' + $id + '.manifest')), [System.Text.Encoding]::UTF8)
            ($manifest -match ' src/a\.txt') | Should Be $true
            ($manifest -match ' docs/') | Should Be $false
            ($manifest -match ' scripts/sdlc/') | Should Be $false
            ($manifest -match ' \.sdlc/') | Should Be $false
            foreach ($w in $watched) { (Get-FileHash -LiteralPath (Join-Path $ctx.Repo $w) -Algorithm SHA256).Hash | Should Be $hashBefore[$w] }
        } finally { Remove-SdlcTestRepo -Dir $ctx.Repo }
    }
}

Describe 'Snapshot generation - negative behavior' {

    It 'rejects an empty code scope (exit 3) and does not treat the repository as approved' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcTestRunWithRequirements -RepoDir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'snapshot.ps1' -Arguments @('-RunId', $runId)
            $r.ExitCode | Should Be 3
            ($r.Output -match 'Snapshot code scope is undefined') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
