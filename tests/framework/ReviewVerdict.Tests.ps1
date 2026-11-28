Set-StrictMode -Version Latest

# Review verdict recorder and G2 enforcement. SCRIPT-LEVEL behavioral tests in disposable repositories only.
# Stdin is redirected, so the positive path stops at the interactive-confirmation check and records nothing.
# Positive human confirmation, the revision-cap path, and a real recorded verdict are deferred to integration testing.
# Some run-state fields are set directly in the fixture to test approve.ps1 enforcement. That does not model a trusted verdict.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

function Write-FixtureText {
    param([string]$Path, [string]$Text)
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function New-ReviewFixture {
    # Builds an approved-requirements run with a stamped architecture and design review. Commit is marked COMMITTED.
    param([string]$DrVerdict = 'PASS', [string]$DrSeverity = 'LOW')
    $repo = New-SdlcTestRepo
    $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
    Import-SdlcTestModule -RepoDir $repo
    $config = Confirm-SdlcConfig -RepoRoot $repo
    $runDir = Get-SdlcRunDirectory -RepoRoot $repo -Config $config -RunId $runId
    $statePath = Join-Path $runDir 'run-state.json'

    $reqHash = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Join-Path $runDir 'requirements.md'))
    $archText = @"
---
artifact: architecture
run_id: "$runId"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "$reqHash"
generated_by: "architecture-agent"
content_sha256: ""
status: "DRAFT"
---

# Architecture

## 1. Summary

Synthetic architecture fixture for verdict tests.
"@
    Write-FixtureText -Path (Join-Path $runDir 'architecture.md') -Text $archText
    $stamp = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId, '-Apply')
    if ($stamp.ExitCode -ne 0) { throw ('Architecture stamping failed: ' + $stamp.Output) }
    $archHash = [string](Read-SdlcJsonFile -Path $statePath).artifacts.architecture.content_sha256

    $drText = @"
---
artifact: design-review
run_id: "$runId"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "$reqHash"
  - artifact: architecture
    version: 1
    content_sha256: "$archHash"
generated_by: "design-review-agent"
content_sha256: ""
status: "DRAFT"
---

# Design Review

## 1. Reviewed Artifact

| Field | Value |
|---|---|
| Architecture version | 1 |
| Architecture content SHA-256 | $archHash |

## 2. Verdict

Verdict: $DrVerdict

## 3. Coverage Check

| Requirement | Status |
|---|---|
| FR-001 | COVERED |

## 4. Findings

| ID | Severity | Section | Finding | Recommendation | Status |
|---|---|---|---|---|---|
| DR-001 | $DrSeverity | 1 | Synthetic finding | Synthetic recommendation | OPEN |

## 5. Checks Performed

Synthetic check list.

## 6. Revision Count

0 of 2 used.
"@
    Write-FixtureText -Path (Join-Path $runDir 'design-review.md') -Text $drText
    $stamp = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId, '-Apply')
    if ($stamp.ExitCode -ne 0) { throw ('Design review stamping failed: ' + $stamp.Output) }
    $drHash = [string](Read-SdlcJsonFile -Path $statePath).artifacts.'design-review'.content_sha256

    $state = Read-SdlcJsonFile -Path $statePath
    $state.commit.status = 'COMMITTED'
    $state.commit.sha = ('a' * 40)
    Write-SdlcJsonFile -Path $statePath -Data $state

    return [pscustomobject]@{ Repo = $repo; RunId = $runId; RunDir = $runDir; ArchHash = $archHash; DrHash = $drHash; StatePath = $statePath }
}

function Set-FixtureReview {
    # Test-only: writes a review object directly so approve.ps1 G2 enforcement can be exercised.
    param($Fixture, [string]$Verdict, [string]$Bound, [string]$ReviewHash)
    $state = Read-SdlcJsonFile -Path $Fixture.StatePath
    $review = [pscustomobject]@{ verdict = $Verdict; rounds_used = 1; bound_sha256 = $Bound; review_sha256 = $ReviewHash }
    $state.artifacts.architecture | Add-Member -NotePropertyName review -NotePropertyValue $review -Force
    Write-SdlcJsonFile -Path $Fixture.StatePath -Data $state
}

function Invoke-G2Approve {
    param($Fixture)
    return Invoke-SdlcTestScript -RepoDir $Fixture.Repo -Script 'approve.ps1' -Arguments @('-RunId', $Fixture.RunId, '-Artifact', 'architecture', '-Checkpoint', 'G2')
}

Describe 'BEHAVIORAL: record-review.ps1 refusals' {
    It 'stops at the interactive check on redirected stdin and leaves run-state unchanged' {
        $f = New-ReviewFixture
        try {
            $before = [System.IO.File]::ReadAllText($f.StatePath)
            $r = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'record-review.ps1' -Arguments @('-RunId', $f.RunId, '-Verdict', 'PASS')
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'HUMAN_CONFIRMATION_FAILED')
            [System.IO.File]::ReadAllText($f.StatePath) | Should Be $before
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses a -Verdict argument that differs from the review file' {
        $f = New-ReviewFixture -DrVerdict 'FAIL'
        try {
            $r = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'record-review.ps1' -Arguments @('-RunId', $f.RunId, '-Verdict', 'PASS')
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses a PASS when a HIGH finding is open' {
        $f = New-ReviewFixture -DrSeverity 'HIGH'
        try {
            $r = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'record-review.ps1' -Arguments @('-RunId', $f.RunId, '-Verdict', 'PASS')
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses a malformed review with no verdict value' {
        $f = New-ReviewFixture -DrVerdict ''
        try {
            $r = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'record-review.ps1' -Arguments @('-RunId', $f.RunId, '-Verdict', 'PASS')
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses when the design review changed after stamping' {
        $f = New-ReviewFixture
        try {
            $drPath = Join-Path $f.RunDir 'design-review.md'
            Write-FixtureText -Path $drPath -Text ([System.IO.File]::ReadAllText($drPath) + "`nEdited after stamping.`n")
            $r = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'record-review.ps1' -Arguments @('-RunId', $f.RunId, '-Verdict', 'PASS')
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }
}

Describe 'BEHAVIORAL: approve.ps1 G2 enforcement' {
    It 'refuses G2 when no review verdict is recorded' {
        $f = New-ReviewFixture
        try {
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses G2 when the recorded verdict is FAIL' {
        $f = New-ReviewFixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'FAIL' -Bound $f.ArchHash -ReviewHash $f.DrHash
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses G2 when the PASS verdict is bound to a different architecture hash' {
        $f = New-ReviewFixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'PASS' -Bound ('b' * 64) -ReviewHash $f.DrHash
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses G2 when the PASS verdict is bound to a different design-review hash' {
        $f = New-ReviewFixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'PASS' -Bound $f.ArchHash -ReviewHash ('c' * 64)
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses G2 when the requirements commit is not recorded' {
        $f = New-ReviewFixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'PASS' -Bound $f.ArchHash -ReviewHash $f.DrHash
            $state = Read-SdlcJsonFile -Path $f.StatePath
            $state.commit.status = 'NOT_COMMITTED'
            $state.commit.sha = $null
            Write-SdlcJsonFile -Path $f.StatePath -Data $state
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'passes every prerequisite for a valid PASS binding, then stops at the interactive check without recording' {
        $f = New-ReviewFixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'PASS' -Bound $f.ArchHash -ReviewHash $f.DrHash
            $approvalsPath = Join-Path $f.RunDir 'approvals.json'
            $approvalsBefore = [System.IO.File]::ReadAllText($approvalsPath)
            $r = Invoke-G2Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'HUMAN_CONFIRMATION_FAILED')
            [System.IO.File]::ReadAllText($approvalsPath) | Should Be $approvalsBefore
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }
}

function New-G3Fixture {
    # Test-only: a PASS-reviewed run with an APPROVED architecture, a synthetic G2 ledger entry, and a stamped impl-plan.
    # The G2 entry is written directly, not through approve.ps1, so no human approval is simulated.
    param([string]$OpenItems = '- None', [switch]$NoOpenItemsSection, [switch]$SkipStamp)
    $f = New-ReviewFixture
    Set-FixtureReview -Fixture $f -Verdict 'PASS' -Bound $f.ArchHash -ReviewHash $f.DrHash
    $state = Read-SdlcJsonFile -Path $f.StatePath
    $state.artifacts.architecture.approval_status = 'APPROVED'
    Write-SdlcJsonFile -Path $f.StatePath -Data $state

    Import-SdlcTestModule -RepoDir $f.Repo
    $approvalsPath = Join-Path $f.RunDir 'approvals.json'
    $ledger = Read-SdlcJsonFile -Path $approvalsPath
    $reqHash = [string]$state.artifacts.requirements.content_sha256
    $reqVersion = [int]$state.artifacts.requirements.version
    $g2 = [pscustomobject]@{
        checkpoint = 'G2'; artifact = 'architecture'; version = 1; content_sha256 = $f.ArchHash
        dependency_hashes = @([pscustomobject]@{ artifact = 'requirements'; version = $reqVersion; content_sha256 = $reqHash })
        decision = 'APPROVED'; decided_at = '2026-01-01T00:00:02Z'; operator = 'synthetic-fixture'
        previous_entry_sha256 = [string]$ledger.entries[-1].entry_sha256
    }
    $g2 | Add-Member -NotePropertyName 'entry_sha256' -NotePropertyValue (Get-SdlcEntryHash -Entry $g2)
    $ledger.entries = @($ledger.entries) + $g2
    Write-SdlcJsonFile -Path $approvalsPath -Data $ledger

    $openSection = if ($NoOpenItemsSection) { '' } else { "## 6. Open Items`n`n$OpenItems`n`n" }
    $planText = @"
---
artifact: impl-plan
run_id: "$($f.RunId)"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "$reqHash"
  - artifact: architecture
    version: 1
    content_sha256: "$($f.ArchHash)"
  - artifact: design-review
    version: 1
    content_sha256: "$($f.DrHash)"
generated_by: "implementation-planning-agent"
content_sha256: ""
status: "DRAFT"
---

# Implementation Plan

## 1. Preconditions

| Condition | Status |
|---|---|
| Architecture APPROVED for the same content hash | YES |
| Design review verdict PASS for the same content hash | YES |

## 2. Tasks

| Task ID | Title | Component(s) | Requirement IDs | Depends on | Status |
|---|---|---|---|---|---|
| TASK-001 | Synthetic task | ARCH-001 | FR-001 | none | PLANNED |

## 3. Planned Tests

| Test ID | Covers | Type | Description | Task |
|---|---|---|---|---|
| TC-001 | AC-001 | UNIT | Synthetic test | TASK-001 |

## 4. Coverage Matrix

| Acceptance criterion | Planned tests | Tasks |
|---|---|---|
| AC-001 | TC-001 | TASK-001 |

## 5. Ordering

1. TASK-001

$openSection## 7. Approval

| Gate | Requirement | Status |
|---|---|---|
| G3 | Implementation plan approval | PENDING |
"@
    Write-FixtureText -Path (Join-Path $f.RunDir 'impl-plan.md') -Text $planText
    if (-not $SkipStamp) {
        $stamp = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'validate.ps1' -Arguments @('-RunId', $f.RunId, '-Apply')
        if ($stamp.ExitCode -ne 0) { throw ('Impl-plan stamping failed: ' + $stamp.Output) }
    }
    return $f
}

function Invoke-G3Approve {
    param($Fixture)
    return Invoke-SdlcTestScript -RepoDir $Fixture.Repo -Script 'approve.ps1' -Arguments @('-RunId', $Fixture.RunId, '-Artifact', 'impl-plan', '-Checkpoint', 'G3')
}

Describe 'BEHAVIORAL: G3 implementation plan approval enforcement' {
    It 'refuses an unstamped impl-plan before any prompt' {
        $f = New-G3Fixture -SkipStamp
        try {
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses an impl-plan edited after stamping (stale content hash)' {
        $f = New-G3Fixture
        try {
            $planPath = Join-Path $f.RunDir 'impl-plan.md'
            Write-FixtureText -Path $planPath -Text (([System.IO.File]::ReadAllText($planPath)) + "`nEdited after stamping.`n")
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses when an architecture change makes the plan dependency hash stale' {
        $f = New-G3Fixture
        try {
            $archPath = Join-Path $f.RunDir 'architecture.md'
            Write-FixtureText -Path $archPath -Text (([System.IO.File]::ReadAllText($archPath)) + "`nChanged after the plan was stamped.`n")
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses an impl-plan with an unresolved Open Items bullet' {
        $f = New-G3Fixture -OpenItems '- Decide the storage engine.'
        try {
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses an impl-plan with no Open Items section' {
        $f = New-G3Fixture -NoOpenItemsSection -SkipStamp
        try {
            $stamp = Invoke-SdlcTestScript -RepoDir $f.Repo -Script 'validate.ps1' -Arguments @('-RunId', $f.RunId, '-Apply')
            $stamp.ExitCode | Should Be 0
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'CONTRACT_FAILED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses when the architecture is not APPROVED' {
        $f = New-G3Fixture
        try {
            $state = Read-SdlcJsonFile -Path $f.StatePath
            $state.artifacts.architecture.approval_status = 'PENDING_APPROVAL'
            Write-SdlcJsonFile -Path $f.StatePath -Data $state
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'refuses when the design review verdict is FAIL' {
        $f = New-G3Fixture
        try {
            Set-FixtureReview -Fixture $f -Verdict 'FAIL' -Bound $f.ArchHash -ReviewHash $f.DrHash
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'UNSAFE_REFUSED')
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }

    It 'stops at the interactive check for a valid binding and records nothing' {
        $f = New-G3Fixture
        try {
            $approvalsPath = Join-Path $f.RunDir 'approvals.json'
            $approvalsBefore = [System.IO.File]::ReadAllText($approvalsPath)
            $r = Invoke-G3Approve -Fixture $f
            $r.ExitCode | Should Be (Get-SdlcExitCode -Name 'HUMAN_CONFIRMATION_FAILED')
            [System.IO.File]::ReadAllText($approvalsPath) | Should Be $approvalsBefore
        }
        finally { Remove-SdlcTestRepo -Dir $f.Repo }
    }
}
