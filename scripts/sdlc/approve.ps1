[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    [Parameter(Mandatory = $true)]
    [ValidateSet('requirements', 'architecture', 'design-review', 'impl-plan', 'implementation-log', 'code-review', 'verification-report', 'pr-description')]
    [string]$Artifact,

    # G1, G1-C, G2, G3, G4, and G7 are implemented. G5 is recorded by record-code-review.ps1. G6 and other gates return DEFERRED_NOT_IMPLEMENTED (exit 6).
    [Parameter(Mandatory = $true)]
    [string]$Checkpoint,

    # Required for G4 only (for example TASK-001). G4 approves one task at a time (design section 6.5).
    [string]$TaskId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    if (@('G1', 'G1-C', 'G2', 'G3', 'G4', 'G6', 'G7', 'G8') -notcontains $Checkpoint) {
        Stop-Sdlc -Code 'DEFERRED_NOT_IMPLEMENTED' -Message ('Gate ' + $Checkpoint + ' is not implemented.')
    }
    if ($Checkpoint -eq 'G4' -and [string]$TaskId -cnotmatch '^TASK-[0-9]{3}$') {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message 'G4 requires -TaskId in the form TASK-###.'
    }
    if ($Checkpoint -ne 'G4' -and -not [string]::IsNullOrEmpty($TaskId)) {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message '-TaskId is accepted only for G4.'
    }

    $ctx = Get-SdlcRunContext -RunId $RunId
    $config = $ctx.Config
    $state = $ctx.State
    $runDir = $ctx.RunDirectory

    if ([string](Get-SdlcCheckpointArtifact -Config $config -Checkpoint $Checkpoint) -ne $Artifact) {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message ('Gate ' + $Checkpoint + ' does not apply to artifact ' + $Artifact + '.')
    }

    $validation = Invoke-SdlcValidation -RepoRoot $ctx.RepoRoot -Config $config -RunId $RunId
    if (-not $validation.Pass) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Validation must pass before approval. Run validate.ps1 for details.'
    }

    $artifactConfig = Get-SdlcArtifactConfig -Config $config -Name $Artifact
    $parsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$artifactConfig.file))
    $hash = Get-SdlcArtifactHash -Parsed $parsed
    $version = [int]$parsed.FrontMatter['version']
    $stored = $state['artifacts'][$Artifact]

    if ([string]$parsed.FrontMatter['content_sha256'] -ne $hash -or [string]$stored['content_sha256'] -ne $hash -or [int]$stored['version'] -ne $version) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact hash or version does not match run-state. Re-stamp with validate.ps1 -Apply after review.'
    }
    if (@('STALE', 'SUPERSEDED') -contains [string]$stored['approval_status']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Artifact is ' + $stored['approval_status'] + ' and cannot be approved.')
    }

    # Dependency hashes are recorded in the approval. Each must match the current file content.
    $dependencyHashes = New-Object System.Collections.ArrayList
    foreach ($dep in @($artifactConfig.dependsOn)) {
        $depConfig = Get-SdlcArtifactConfig -Config $config -Name ([string]$dep)
        $depParsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$depConfig.file))
        $depHash = Get-SdlcArtifactHash -Parsed $depParsed
        $depState = $state['artifacts'][[string]$dep]
        if ([string]$depState['content_sha256'] -ne $depHash) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Dependency ' + $dep + ' hash is stale.')
        }
        [void]$dependencyHashes.Add([pscustomobject]@{ artifact = [string]$dep; version = [int]$depState['version']; content_sha256 = $depHash })
    }

    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $RunId
    $ledgerFindings = @(Test-SdlcLedger -Config $config -Ledger $ledger -RunId $RunId | Where-Object { $_.Severity -eq 'FAIL' })
    if ($ledgerFindings.Count -gt 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Existing approval ledger is malformed or inconsistent. Refusing to append.'
    }

    # G4 duplicates are checked per task below, because the log hash changes with every task.
    if ($Checkpoint -ne 'G4' -and $null -ne (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint $Checkpoint -Artifact $Artifact -Version $version -Hash $hash)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('An active ' + $Checkpoint + ' approval already exists for this version and hash.')
    }
    if ($Checkpoint -eq 'G1-C' -and $null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1' -Artifact $Artifact -Version $version -Hash $hash)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G1-C requires an active G1 approval for the same version and hash.'
    }

    if (@('G2', 'G3') -contains $Checkpoint) {
        # G2 prerequisites (design sections 6.2 and 8). G3 reuses them and binds to the current architecture.
        # Each refusal happens before any prompt or write.
        $reqState = $state['artifacts']['requirements']
        $reqVersion = [int]$reqState['version']
        $reqHash = [string]$reqState['content_sha256']
        if ($null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $reqVersion -Hash $reqHash) -or
            $null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1-C' -Artifact 'requirements' -Version $reqVersion -Hash $reqHash)) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G2 requires active G1 and G1-C approvals for the current requirements version and hash.'
        }
        if ([string]$state['commit']['status'] -ne 'COMMITTED' -or [string]$state['commit']['sha'] -cnotmatch '^[0-9a-f]{40}$') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G2 requires the requirements commit (G1-C) to be recorded with a SHA.'
        }
        if ([string]$state['artifacts']['design-review']['approval_status'] -eq 'STALE') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Design review is STALE. Re-run the Design Review Agent and record a new verdict.'
        }
        $archConfig = Get-SdlcArtifactConfig -Config $config -Name 'architecture'
        $archParsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$archConfig.file))
        $archHash = Get-SdlcArtifactHash -Parsed $archParsed
        $archVersion = [int]$archParsed.FrontMatter['version']
        $archState = $state['artifacts']['architecture']
        if ([string]$archState['content_sha256'] -ne $archHash -or [int]$archState['version'] -ne $archVersion) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Architecture hash or version does not match run-state. Re-stamp with validate.ps1 -Apply after review.'
        }
        $review = $archState['review']
        if ($null -eq $review -or [string]$review['verdict'] -ne 'PASS') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G2 requires a recorded PASS design-review verdict (record-review.ps1). A FAIL or missing verdict blocks approval.'
        }
        if ([string]$review['bound_sha256'] -ne $archHash) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The PASS verdict covers a different architecture hash. Record a new review.'
        }
        $reviewConfig = Get-SdlcArtifactConfig -Config $config -Name 'design-review'
        $reviewHash = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Join-Path $runDir ([string]$reviewConfig.file)))
        if ([string]$review['review_sha256'] -ne $reviewHash -or [string]$state['artifacts']['design-review']['content_sha256'] -ne $reviewHash) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The PASS verdict covers a different design-review hash. Record a new review.'
        }
    }

    if ($Checkpoint -eq 'G3') {
        # G3 only (design section 6.4). The implementation plan is the artifact under approval.
        if ([string]$archState['approval_status'] -ne 'APPROVED') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G3 requires the architecture to be APPROVED.'
        }
        if ($null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G2' -Artifact 'architecture' -Version $archVersion -Hash $archHash)) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G3 requires an active G2 approval for the current architecture version and hash.'
        }
        # Conservative check: any Open Items bullet other than "- None" refuses G3. Missing section also refuses.
        $openItems = [regex]::Match([string]$parsed.Body, '(?ms)^## 6\. Open Items\r?\n(.*?)(?=^## \d|\z)')
        if (-not $openItems.Success) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Implementation plan section 6 (Open Items) is missing.'
        }
        $unresolved = @($openItems.Groups[1].Value -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^- ' -and $_ -ne '- None' })
        if ($unresolved.Count -gt 0) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Implementation plan has ' + $unresolved.Count + ' unresolved Open Item(s). Resolve them and re-stamp before G3.')
        }
    }

    if ($Checkpoint -eq 'G4') {
        # Per-task G4 (design section 6.5). Each task is approved on its own log section and the current code snapshot.
        if ([string]$state['current_stage'] -ne 'implementation') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G4 requires the run to be in the implementation stage.'
        }
        Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage 'implementation'
        if ($null -eq $state['snapshot'] -or [string]$state['snapshot']['snapshot_id'] -notmatch '^[0-9a-f]{64}$') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation entry is not recorded. Run check-entry.ps1 -Stage implementation -Enter first.'
        }

        $plan = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'impl-plan'
        $planTask = @(Get-SdlcPlanTasks -Body ([string]$plan.Parsed.Body) | Where-Object { $_.TaskId -ceq $TaskId })
        if ($planTask.Count -ne 1) {
            Stop-Sdlc -Code 'INVALID_INPUT' -Message ('Task ' + $TaskId + ' is not in the approved implementation plan.')
        }
        $logSection = Get-SdlcLogTaskSection -Body ([string]$parsed.Body) -TaskId $TaskId
        if ($null -eq $logSection) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('implementation-log.md has no section for ' + $TaskId + '.')
        }
        if ((Get-SdlcLogTaskStatus -Section $logSection) -ne 'DONE') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ($TaskId + ' is not DONE in implementation-log.md.')
        }
        $planTests = @(Get-SdlcPlanTests -Body ([string]$plan.Parsed.Body) | Where-Object { $_.Task -ceq $TaskId })
        if ($planTests.Count -eq 0) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ($TaskId + ' has no planned tests in the implementation plan.')
        }
        foreach ($tc in $planTests) {
            if (-not (Test-SdlcLogTestPassed -Section $logSection -TestId ([string]$tc.TestId))) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ([string]$tc.TestId + ' is not recorded as PASS for ' + $TaskId + '.')
            }
        }
        foreach ($depId in @($planTask[0].DependsOn)) {
            $depSection = Get-SdlcLogTaskSection -Body ([string]$parsed.Body) -TaskId ([string]$depId)
            $depApproval = Get-SdlcLatestTaskApproval -Ledger $ledger -TaskId ([string]$depId)
            if ($null -eq $depSection -or (Get-SdlcLogTaskStatus -Section $depSection) -ne 'DONE' -or $null -eq $depApproval -or
                [string]$depApproval.decision -ne 'APPROVED' -or [string]$depApproval.task_section_sha256 -ne (Get-SdlcTaskSectionHash -Section $depSection)) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Dependency ' + $depId + ' needs a current G4 approval before ' + $TaskId + '.')
            }
        }

        $g4SectionHash = Get-SdlcTaskSectionHash -Section $logSection
        $g4Snapshot = Get-SdlcCodeSnapshot -RepoRoot $ctx.RepoRoot -Config $config -BaseSha ([string]$state['base_sha'])
        $previousTask = Get-SdlcLatestTaskApproval -Ledger $ledger -TaskId $TaskId
        if ($null -ne $previousTask -and [string]$previousTask.decision -eq 'APPROVED' -and
            [string]$previousTask.task_section_sha256 -eq $g4SectionHash -and [string]$previousTask.snapshot_id -eq $g4Snapshot.SnapshotId) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('An active G4 approval already exists for ' + $TaskId + ' with this log section and code snapshot.')
        }

        Assert-SdlcCandidatesAuthorized -Config $config -Snapshot $g4Snapshot
        # Changes are attributed by ownership: unowned changes and changes owned by this task belong to this approval.
        $g4Delta = @(Get-SdlcManifestDelta -Ledger $ledger -Snapshot $g4Snapshot)
        $foreignDelta = @($g4Delta | Where-Object { $null -ne $_.owner -and [string]$_.owner -cne $TaskId })
        if ($foreignDelta.Count -gt 0) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Changed paths belong to another approved task. Re-run G4 for the owning task first: ' + (@($foreignDelta | ForEach-Object { $_.path + ' (' + $_.owner + ')' }) -join ', '))
        }
        # Changed code owned by this task after its last approval needs updated retest evidence in its log section.
        $ownDelta = @($g4Delta | Where-Object { [string]$_.owner -ceq $TaskId })
        if ($ownDelta.Count -gt 0 -and $null -ne $previousTask -and [string]$previousTask.decision -eq 'APPROVED' -and
            [string]$previousTask.task_section_sha256 -eq $g4SectionHash) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ($TaskId + ' code changed after its G4 approval. Record new retest evidence in its implementation-log.md section before re-approval.')
        }

        # Revision mode (design section 6.7). A CHANGES_REQUESTED code review or a recorded verification FAIL authorizes re-entry for the tasks it cites.
        $crReview = $state['artifacts']['code-review']['review']
        $verRecord = $state['artifacts']['verification-report']['verification']
        if ($null -ne $crReview -and [string]$crReview['verdict'] -eq 'CHANGES_REQUESTED') {
            $crArtifact = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'code-review'
            if ([string]$crReview['bound_sha256'] -ne $crArtifact.Hash) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The CHANGES_REQUESTED verdict is bound to an older code-review version. Record a new code review first.'
            }
            if ([int]$state['caps']['code_review_rounds_used'] -ge [int]$config.caps.codeReviewRounds) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Code review round cap is exhausted. The run is blocked for escalation.'
            }
            if ($crArtifact.Parsed.Body -cnotmatch ('\b' + [regex]::Escape($TaskId) + '\b')) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Revision re-entry for ' + $TaskId + ' requires code-review.md to cite it.')
            }
            if ($g4Delta.Count -eq 0) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Revision re-entry for ' + $TaskId + ' requires changed code. No changes are pending approval.')
            }
        }
        elseif ($null -ne $verRecord -and [string]$verRecord['result'] -eq 'FAIL') {
            # The FAIL must be bound to the report version on disk. Remediation is capped in record-verification.ps1.
            $verArtifact = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'verification-report'
            if ([string]$verRecord['bound_sha256'] -ne $verArtifact.Hash) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The recorded verification FAIL is bound to an older report version. Record a new verification result first.'
            }
            if ($verArtifact.Parsed.Body -cnotmatch ('\b' + [regex]::Escape($TaskId) + '\b')) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Verification remediation for ' + $TaskId + ' requires verification-report.md to cite it.')
            }
            if ($g4Delta.Count -eq 0) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Verification remediation for ' + $TaskId + ' requires changed code. No changes are pending approval.')
            }
        }
    }

    if ($Checkpoint -eq 'G6') {
        # G6 (design section 6.7): generated tests are approved before they can enter the code snapshot.
        if ([string]$state['current_stage'] -ne 'verification') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G6 requires the run to be in the verification stage.'
        }
        $g6Tests = @(Get-SdlcGeneratedTests -Body ([string]$parsed.Body))
        if ($g6Tests.Count -eq 0) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G6 does not apply: verification-report.md lists no generated tests in section 6.'
        }
        Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage 'implementation'
        $g6Hash = Get-SdlcGeneratedTestHash -Tests $g6Tests
    }

    if ($Checkpoint -eq 'G8') {
        # G8 (design section 6.8). Only the pull request description is approved here; nothing is committed or pushed.
        if ([string]$state['current_stage'] -ne 'pr') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G8 requires the run to be in the pr stage. Run check-entry.ps1 -Stage pull-request -Enter first.'
        }
        Assert-SdlcPullRequestEntry -Ctx $ctx -RunId $RunId
        $preconditionRows = [regex]::Matches([string]$parsed.Body, '(?m)^\|[^|\r\n]+\|\s*YES\s*\|\s*$').Count
        if ($preconditionRows -lt 3 -or ([string]$parsed.Body).Contains('<YES / NO>')) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'pr-description.md section 1 must show YES for all three preconditions, with no placeholders left.'
        }
    }

    if ($Checkpoint -eq 'G7') {
        # G7 (design section 8). The report is accepted only when verification is recorded PASS for this report and snapshot.
        if ([string]$state['current_stage'] -ne 'verification') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G7 requires the run to be in the verification stage.'
        }
        $verResult = $state['artifacts']['verification-report']['verification']
        if ($null -eq $verResult -or [string]$verResult['result'] -ne 'PASS') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'G7 requires a recorded PASS verification result (record-verification.ps1). FAIL, NOT_RUN, and NOT_VERIFIED block approval.'
        }
        if ([string]$verResult['bound_sha256'] -ne $hash) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The verification result covers a different report hash. Record a new verification result.'
        }
        Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage 'verification'
        if ([string]$verResult['snapshot_id'] -ne [string]$state['snapshot']['snapshot_id']) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The verification result is bound to a different code snapshot. Re-run verification on the current snapshot.'
        }
        # G6 applies only when generated tests exist. Then the latest G6 must approve the current test rows.
        $g7Tests = @(Get-SdlcGeneratedTests -Body ([string]$parsed.Body))
        if ($g7Tests.Count -gt 0) {
            $g6Latest = Get-SdlcLatestEntry -Ledger $ledger -Checkpoint 'G6'
            if ($null -eq $g6Latest -or [string]$g6Latest.decision -ne 'APPROVED' -or [string]$g6Latest.test_section_sha256 -ne (Get-SdlcGeneratedTestHash -Tests $g7Tests)) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Generated tests need a current G6 approval for the present test rows before G7.'
            }
        }
    }

    # Interactive confirmation is mandatory. No noninteractive bypass exists. Checked after prerequisites, before any prompt or write.
    if ([Console]::IsInputRedirected) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Approval requires an interactive console. Redirected input is refused.'
    }

    Write-Output '--- Human approval request ---'
    Write-Output ('Run:        ' + $RunId)
    Write-Output ('Artifact:   ' + $Artifact + ' (version ' + $version + ')')
    Write-Output ('Gate:       ' + $Checkpoint)
    if ($Checkpoint -eq 'G4') {
        Write-Output ('Task:       ' + $TaskId)
        Write-Output ('Snapshot:   ' + $g4Snapshot.SnapshotId)
    }
    Write-Output ('SHA-256:    ' + $hash)
    Write-Output 'This is a workflow control. It is not authentication of the operator.'

    $confirmWord = Read-Host 'Type APPROVE to continue (anything else aborts)'
    if ($confirmWord -cne 'APPROVE') {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Approval not confirmed. Nothing was recorded.'
    }

    $prefixLength = [int]$config.gateRecorder.confirmationLength
    $typedPrefix = Read-Host ('Enter the first ' + $prefixLength + ' characters of the SHA-256 above (case-sensitive)')
    if ($typedPrefix -cne $hash.Substring(0, $prefixLength)) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Hash confirmation does not match. Nothing was recorded.'
    }

    # Recompute after prompts so a change made during confirmation is detected.
    $recheck = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path $parsed.Path)
    if ($recheck -ne $hash) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Artifact changed during confirmation. Nothing was recorded.'
    }

    $operator = Read-Host 'Operator role label (default: local-operator; letters, digits, space, _ . -)'
    if ([string]::IsNullOrWhiteSpace($operator)) { $operator = 'local-operator' }
    if ($operator -cnotmatch '^[A-Za-z0-9 _.\-]{1,64}$') {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Operator label contains disallowed characters or is too long.'
    }

    $previousHash = $null
    $entries = New-Object System.Collections.ArrayList
    foreach ($e in @($ledger.entries)) { [void]$entries.Add($e) }
    if ($entries.Count -gt 0) { $previousHash = [string]$entries[$entries.Count - 1].entry_sha256 }

    $entry = [pscustomobject]@{
        checkpoint           = $Checkpoint
        artifact             = $Artifact
        version              = $version
        content_sha256       = $hash
        dependency_hashes    = @($dependencyHashes.ToArray())
        decision             = 'APPROVED'
        decided_at           = Get-SdlcUtcNowString
        operator             = $operator
        previous_entry_sha256 = $previousHash
    }
    if ($Checkpoint -eq 'G4') {
        $entry | Add-Member -NotePropertyName 'task_id' -NotePropertyValue $TaskId
        $entry | Add-Member -NotePropertyName 'task_section_sha256' -NotePropertyValue $g4SectionHash
        $entry | Add-Member -NotePropertyName 'snapshot_id' -NotePropertyValue $g4Snapshot.SnapshotId
        $entry | Add-Member -NotePropertyName 'file_manifest' -NotePropertyValue @($g4Delta | ForEach-Object { [pscustomobject]@{ path = [string]$_.path; state = [string]$_.state } })
    }
    if ($Checkpoint -eq 'G6') {
        $entry | Add-Member -NotePropertyName 'test_section_sha256' -NotePropertyValue $g6Hash
    }
    $entry | Add-Member -NotePropertyName 'entry_sha256' -NotePropertyValue (Get-SdlcEntryHash -Entry $entry)
    [void]$entries.Add($entry)

    $newLedger = [pscustomobject]@{ run_id = $RunId; entries = @($entries.ToArray()) }
    $newFindings = @(Test-SdlcLedger -Config $config -Ledger $newLedger -RunId $RunId | Where-Object { $_.Severity -eq 'FAIL' })
    if ($newFindings.Count -gt 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Appended ledger failed its own consistency checks. Nothing was written.'
    }

    # Ledger first, then run-state. A crash between the two writes is detectable by validate.ps1 (see limitations).
    Write-SdlcJsonFile -Path (Join-Path $runDir 'approvals.json') -Data $newLedger

    if (@('G1', 'G2', 'G3', 'G7', 'G8') -contains $Checkpoint) {
        $state['artifacts'][$Artifact]['approval_status'] = 'APPROVED'
    }
    if ($Checkpoint -eq 'G4') {
        # The latest recorded snapshot is the one code-review entry must match (check-entry.ps1 -Stage code-review).
        $state['snapshot'] = [ordered]@{ snapshot_id = $g4Snapshot.SnapshotId; computed_at = Get-SdlcUtcNowString }
    }
    Add-SdlcTraceEvent -State $state -Event ('approval-recorded:' + $Checkpoint) -Stage ([string]$state['current_stage']) -Artifact $Artifact -Version $version
    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state

    Write-Output ('OK: ' + $Checkpoint + ' approval recorded for ' + $Artifact + ' v' + $version + '.')
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
