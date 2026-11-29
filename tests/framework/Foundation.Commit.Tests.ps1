Set-StrictMode -Version Latest

# Controlled commit guard, DryRun only. The real commit path is never executed here.
# Every test runs in a disposable repository under %TEMP%.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

function Get-SdlcGitState {
    param([Parameter(Mandatory = $true)][string]$Dir)
    $head = (& git -C $Dir rev-parse HEAD).Trim()
    $cached = (@(& git -C $Dir diff --cached --name-only) -join '|')
    $status = (@(& git -C $Dir status --porcelain) -join '|')
    return ($head + "`n" + $cached + "`n" + $status)
}

function Set-SdlcRunStateField {
    param([string]$RepoDir, [string]$RunId, [string]$Artifact, [string]$Field, $Value)
    $path = Join-Path $RepoDir ('.sdlc\runs\' + $RunId + '\run-state.json')
    $state = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $state.artifacts.$Artifact | Add-Member -NotePropertyName $Field -NotePropertyValue $Value -Force
    [System.IO.File]::WriteAllText($path, ($state | ConvertTo-Json -Depth 32), (New-Object System.Text.UTF8Encoding($false)))
}

Describe 'Controlled commit DryRun - accepted path' {
    It 'accepts a synthetic approved requirements artifact in DryRun' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 0
            $r.Output | Should Match 'DRY RUN'
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'leaves the index, HEAD, and working tree unchanged in DryRun' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $before = Get-SdlcGitState -Dir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 0
            (Get-SdlcGitState -Dir $repo) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}

Describe 'Controlled commit DryRun - fail-closed refusals' {
    It 'refuses an artifact whose run-state approval_status is not APPROVED' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            Set-SdlcRunStateField -RepoDir $repo -RunId $runId -Artifact 'requirements' -Field 'approval_status' -Value 'DRAFT'
            $before = Get-SdlcGitState -Dir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 1
            $r.Output | Should Match 'not in APPROVED state'
            (Get-SdlcGitState -Dir $repo) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses an approved artifact whose stale_root is set' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            Set-SdlcRunStateField -RepoDir $repo -RunId $runId -Artifact 'requirements' -Field 'stale_root' -Value 'synthetic-stale-root'
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 1
            $r.Output | Should Match 'not in APPROVED state'
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses a modified artifact after approval' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $path = Join-Path $repo ('.sdlc\runs\' + $runId + '\requirements.md')
            [System.IO.File]::AppendAllText($path, "`nSynthetic post-approval edit.`n", (New-Object System.Text.UTF8Encoding($false)))
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 1
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses when the approval ledger hash chain is tampered' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $ledgerPath = Join-Path $repo ('.sdlc\runs\' + $runId + '\approvals.json')
            $ledger = Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $ledger.entries[0].operator = 'tampered-operator'
            [System.IO.File]::WriteAllText($ledgerPath, ($ledger | ConvertTo-Json -Depth 32), (New-Object System.Text.UTF8Encoding($false)))
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 1
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses a non-requirements artifact as deferred' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'architecture', '-DryRun')
            $r.ExitCode | Should Be 6
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses when an unrelated file is already staged and leaves it staged' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'unrelated-synthetic.txt'), "synthetic`n")
            & git -C $repo add -- unrelated-synthetic.txt
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 3
            (@(& git -C $repo diff --cached --name-only)) | Should Be 'unrelated-synthetic.txt'
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses when a protected path is staged and leaves it staged' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $cfg = Join-Path $repo '.sdlc\config.json'
            [System.IO.File]::AppendAllText($cfg, "`n", (New-Object System.Text.UTF8Encoding($false)))
            & git -C $repo add -- .sdlc/config.json
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 3
            (@(& git -C $repo diff --cached --name-only)) | Should Be '.sdlc/config.json'
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses an approved artifact that is git-ignored' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r.ExitCode | Should Be 0
            Add-Content -LiteralPath (Join-Path $repo '.gitignore') -Value ('.sdlc/runs/' + $runId + '/requirements.md')
            $r2 = Invoke-SdlcTestScript -RepoDir $repo -Script 'commit-approved.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-DryRun')
            $r2.ExitCode | Should Be 3
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
