Set-StrictMode -Version Latest

# Approval ledger, active-approval resolution, and non-interactive approval refusal.
# Synthetic ledger entries are built only inside disposable repositories. approve.ps1 is never given a human confirmation.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

function New-SdlcTestLedgerEntry {
    param(
        [string]$Checkpoint, [string]$Artifact, [int]$Version, [string]$Hash, [string]$Decision,
        [string]$DecidedAt, [string]$Operator = 'synthetic-fixture', $Previous = $null
    )
    $e = [pscustomobject]@{
        checkpoint = $Checkpoint; artifact = $Artifact; version = $Version; content_sha256 = $Hash
        dependency_hashes = @(); decision = $Decision; decided_at = $DecidedAt; operator = $Operator
        previous_entry_sha256 = $Previous
    }
    $e | Add-Member -NotePropertyName 'entry_sha256' -NotePropertyValue (Get-SdlcEntryHash -Entry $e)
    return $e
}

function Get-SdlcSyntheticLedgerContext {
    # Returns repo, run ID, config, and a loaded synthetic ledger for a freshly approved synthetic run.
    param([string]$RepoDir)
    $runId = New-SdlcSyntheticApprovedRun -RepoDir $RepoDir
    Import-SdlcTestModule -RepoDir $RepoDir
    $config = Confirm-SdlcConfig -RepoRoot $RepoDir
    $runDir = Get-SdlcRunDirectory -RepoRoot $RepoDir -Config $config -RunId $runId
    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $runId
    $parsed = Read-SdlcArtifact -Path (Join-Path $runDir 'requirements.md')
    return [pscustomobject]@{
        RunId = $runId; RunDir = $runDir; Config = $config; Ledger = $ledger
        Hash = (Get-SdlcArtifactHash -Parsed $parsed); Version = [int]$parsed.FrontMatter['version']
    }
}

Describe 'Approval ledger - valid synthetic chain' {
    It 'reports no ledger findings for a consistent synthetic G1 and G1-C chain' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId).Count | Should Be 0
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'resolves an active approval only for the current version and hash' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $active = Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash $ctx.Hash
            ($active -ne $null) | Should Be $true
            (Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1' -Artifact 'requirements' -Version ($ctx.Version + 1) -Hash $ctx.Hash) | Should Be $null
            (Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash ('0' * 64)) | Should Be $null
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}

Describe 'Approval ledger - stale, tampered, and malformed states' {
    It 'rejects a stale artifact hash (no active approval)' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $stale = (Get-SdlcTextSha256 -Text 'synthetic-older-content')
            (Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1-C' -Artifact 'requirements' -Version $ctx.Version -Hash $stale) | Should Be $null
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'detects a tampered entry body through its entry hash' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $ctx.Ledger.entries[0].operator = 'tampered-operator'
            $codes = @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId | ForEach-Object { $_.Code })
            (@($codes) -contains 'LEDGER_ENTRY_HASH') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'detects a broken previous-entry chain when an entry is removed' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $ctx.Ledger.entries = @($ctx.Ledger.entries[1])
            $codes = @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId | ForEach-Object { $_.Code })
            (@($codes) -contains 'LEDGER_CHAIN_BROKEN') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'flags a ledger that belongs to a different run' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $codes = @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId '20260102-other-run' | ForEach-Object { $_.Code })
            (@($codes) -contains 'LEDGER_RUN_MISMATCH') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'flags unknown checkpoints, invalid decisions, bad timestamps, and unknown fields' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $bad = New-SdlcTestLedgerEntry -Checkpoint 'G42' -Artifact 'requirements' -Version 1 -Hash ('a' * 64) -Decision 'MAYBE' -DecidedAt '2026-01-01 00:00:00' -Previous $ctx.Ledger.entries[1].entry_sha256
            $bad | Add-Member -NotePropertyName 'unexpected_field' -NotePropertyValue 'x'
            $ctx.Ledger.entries = @($ctx.Ledger.entries + $bad)
            $codes = @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId | ForEach-Object { $_.Code })
            (@($codes) -contains 'LEDGER_CHECKPOINT') | Should Be $true
            (@($codes) -contains 'LEDGER_DECISION') | Should Be $true
            (@($codes) -contains 'LEDGER_TIMESTAMP') | Should Be $true
            (@($codes) -contains 'LEDGER_FIELD_UNKNOWN') | Should Be $true
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'fails closed on the malformed approvals fixture (JSON parse throws)' {
        $fixture = Join-Path $script:SdlcSourceRoot 'tests\fixtures\malformed\approvals-malformed.json'
        Import-SdlcTestModule -RepoDir $script:SdlcSourceRoot
        { Read-SdlcJsonFile -Path $fixture } | Should Throw
    }
}

Describe 'Approval ledger - duplicates and history preservation' {
    It 'keeps superseded entries and resolves the latest decision as authoritative' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $g1c = $ctx.Ledger.entries[1]
            $rej = New-SdlcTestLedgerEntry -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash $ctx.Hash -Decision 'REJECTED' -DecidedAt '2026-01-01T00:00:02Z' -Previous $g1c.entry_sha256
            $ctx.Ledger.entries = @($ctx.Ledger.entries + $rej)
            @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId).Count | Should Be 0
            $ctx.Ledger.entries.Count | Should Be 3
            (Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash $ctx.Hash) | Should Be $null
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'does not reject a duplicate APPROVED entry in the checker; the latest one is active and history is kept' {
        $repo = New-SdlcTestRepo
        try {
            $ctx = Get-SdlcSyntheticLedgerContext -RepoDir $repo
            $g1c = $ctx.Ledger.entries[1]
            $dup = New-SdlcTestLedgerEntry -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash $ctx.Hash -Decision 'APPROVED' -DecidedAt '2026-01-01T00:00:03Z' -Previous $g1c.entry_sha256
            $ctx.Ledger.entries = @($ctx.Ledger.entries + $dup)
            @(Test-SdlcLedger -Config $ctx.Config -Ledger $ctx.Ledger -RunId $ctx.RunId).Count | Should Be 0
            $active = Get-SdlcActiveApproval -Ledger $ctx.Ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $ctx.Version -Hash $ctx.Hash
            [string]$active.entry_sha256 | Should Be ([string]$dup.entry_sha256)
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}

Describe 'Approval mechanism - non-interactive refusal and history preservation' {
    It 'refuses approve.ps1 with redirected stdin (exit 5) and writes no ledger' {
        $repo = New-SdlcTestRepo
        try {
            New-SdlcTestRunWithRequirements -RepoDir $repo | Out-Null
            $runId = '20260101-synthetic-run'
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId, '-Apply')
            $v.ExitCode | Should Be 0
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'approve.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'requirements', '-Checkpoint', 'G1')
            $r.ExitCode | Should Be 5
            Test-Path -LiteralPath (Join-Path $repo ('.sdlc\runs\' + $runId + '\approvals.json')) | Should Be $false
            $state = Get-Content -LiteralPath (Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
            [string]$state.artifacts.requirements.approval_status | Should Not Be 'APPROVED'
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'validation -Apply does not rewrite an existing approval ledger' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $ledgerPath = Join-Path $repo ('.sdlc\runs\' + $runId + '\approvals.json')
            $before = [System.IO.File]::ReadAllBytes($ledgerPath)
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId, '-Apply')
            $v.ExitCode | Should Be 0
            $after = [System.IO.File]::ReadAllBytes($ledgerPath)
            ([Convert]::ToBase64String($after)) | Should Be ([Convert]::ToBase64String($before))
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
