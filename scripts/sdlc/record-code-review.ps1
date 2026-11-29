[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # The verdict must match the Verdict line in code-review.md. Agents never call this script.
    [Parameter(Mandatory = $true)]
    [ValidateSet('APPROVE', 'CHANGES_REQUESTED')]
    [string]$Verdict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

function Get-CodeReviewFields {
    param([Parameter(Mandatory = $true)][string]$Body)

    $snapMatch = [regex]::Match($Body, '(?m)^\|\s*Snapshot ID\s*\|\s*([0-9a-f]{64})\s*\|')
    $baseMatch = [regex]::Match($Body, '(?m)^\|\s*Base SHA\s*\|\s*([0-9a-f]{40})\s*\|')
    $roundMatch = [regex]::Match($Body, '(?m)^\|\s*Review round\s*\|\s*(\d+)\s+of\s+(\d+)\s*\|')
    $verdictMatch = [regex]::Match($Body, '(?m)^Verdict:\s*(APPROVE|CHANGES_REQUESTED)\s*$')
    if (-not ($snapMatch.Success -and $baseMatch.Success -and $roundMatch.Success -and $verdictMatch.Success)) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'code-review.md is missing the snapshot rows, the review round, or an APPROVE or CHANGES_REQUESTED verdict line.'
    }

    $openCount = 0
    foreach ($line in ($Body -split '\r?\n')) {
        if ($line -notmatch '^\|\s*CR-\d+\s*\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -ne 7 -or $cells[1] -cnotmatch '^(HIGH|MEDIUM|LOW)$' -or $cells[6] -cnotmatch '^(OPEN|RESOLVED)$' -or [string]::IsNullOrEmpty($cells[5])) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('code-review.md has a malformed findings row: ' + $cells[0])
        }
        if ($cells[6] -eq 'OPEN') { $openCount++ }
    }

    return [pscustomobject]@{
        SnapshotId = $snapMatch.Groups[1].Value
        BaseSha    = $baseMatch.Groups[1].Value
        Round      = [int]$roundMatch.Groups[1].Value
        RoundCap   = [int]$roundMatch.Groups[2].Value
        Verdict    = $verdictMatch.Groups[1].Value
        OpenCount  = $openCount
    }
}

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $config = $ctx.Config
    $state = $ctx.State
    $runDir = $ctx.RunDirectory

    if ([string]$state['current_stage'] -ne 'code-review') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('A code-review verdict requires current_stage code-review. Current stage is ' + $state['current_stage'] + '.')
    }
    Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage 'code-review'

    $review = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'code-review'
    Assert-SdlcStoredArtifactMatches -State $state -Current $review
    $reviewState = $state['artifacts']['code-review']
    $fields = Get-CodeReviewFields -Body ([string]$review.Parsed.Body)

    if ($fields.SnapshotId -ne [string]$state['snapshot']['snapshot_id']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'code-review.md covers a different snapshot than the current implementation snapshot. The review is stale.'
    }
    if ($fields.BaseSha -ne [string]$state['base_sha']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'code-review.md Base SHA does not match the run base SHA.'
    }
    $cap = [int]$config.caps.codeReviewRounds
    $used = [int]$state['caps']['code_review_rounds_used']
    if ($fields.RoundCap -ne $cap -or $fields.Round -ne ($used + 1)) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('code-review.md must state review round ' + ($used + 1) + ' of ' + $cap + '.')
    }
    if ($fields.Verdict -ne $Verdict) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('code-review.md states ' + $fields.Verdict + ' but -Verdict is ' + $Verdict + '. Nothing was recorded.')
    }
    if ($Verdict -eq 'APPROVE' -and $fields.OpenCount -gt 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('APPROVE contradicts ' + $fields.OpenCount + ' OPEN finding(s). Nothing was recorded.')
    }
    if ($Verdict -eq 'CHANGES_REQUESTED' -and $fields.OpenCount -eq 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'CHANGES_REQUESTED requires at least one OPEN finding. Nothing was recorded.'
    }

    $existing = $reviewState['review']
    if ($null -ne $existing -and [string]$existing['verdict'] -ne 'NOT_RUN' -and [string]$existing['bound_sha256'] -eq $review.Hash -and [string]$existing['snapshot_id'] -eq $fields.SnapshotId) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'A verdict is already recorded for this code-review hash and snapshot.'
    }

    # Checked after all refusals above, so no write can happen without an interactive operator.
    if ([Console]::IsInputRedirected) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Recording a code-review verdict requires an interactive console. Redirected input is refused.'
    }

    Write-Output '--- Code review verdict request ---'
    Write-Output ('Run:                ' + $RunId)
    Write-Output ('Snapshot ID:        ' + $fields.SnapshotId)
    Write-Output ('Code review:        version ' + $reviewState['version'] + ', SHA-256 ' + $review.Hash)
    Write-Output ('Round:              ' + $fields.Round + ' of ' + $cap)
    Write-Output ('Verdict to record:  ' + $Verdict)
    Write-Output 'A verdict is a human-recorded review result. A current APPROVE verdict is the G5 checkpoint for verification entry.'

    $typedVerdict = Read-Host ('Type ' + $Verdict + ' to record this verdict (anything else aborts)')
    if ($typedVerdict -cne $Verdict) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Verdict not confirmed. Nothing was recorded.'
    }

    $prefixLength = [int]$config.gateRecorder.confirmationLength
    $typedPrefix = Read-Host ('Enter the first ' + $prefixLength + ' characters of the snapshot ID above (case-sensitive)')
    if ($typedPrefix -cne $fields.SnapshotId.Substring(0, $prefixLength)) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Snapshot confirmation does not match. Nothing was recorded.'
    }

    $reviewRecheck = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path $review.Parsed.Path)
    $snapRecheck = (Get-SdlcCodeSnapshot -RepoRoot $ctx.RepoRoot -Config $config -BaseSha ([string]$state['base_sha'])).SnapshotId
    if ($reviewRecheck -ne $review.Hash -or $snapRecheck -ne $fields.SnapshotId) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'The code-review artifact or the code snapshot changed during confirmation. Nothing was recorded.'
    }

    $reviewState['review'] = [ordered]@{
        verdict      = $Verdict
        rounds_used  = $fields.Round
        bound_sha256 = $review.Hash
        snapshot_id  = $fields.SnapshotId
    }
    $state['caps']['code_review_rounds_used'] = $used + 1
    Add-SdlcTraceEvent -State $state -Event ('code-review-recorded:' + $Verdict) -Stage 'code-review' -Artifact 'code-review' -Version ([int]$reviewState['version'])

    if ($Verdict -eq 'APPROVE') {
        $state['run_status'] = 'AWAITING_APPROVAL'
        Write-Output 'Recorded APPROVE. The code review is ready for human review (G5).'
    }
    elseif (($used + 1) -ge $cap) {
        # Escalation at the cap (design 6.6). Stored as BLOCKED with error_code CAP_CODE_REVIEW_ROUNDS.
        $state['run_status'] = 'BLOCKED'
        $state['blocked'] = [ordered]@{
            reason      = 'Code review CHANGES_REQUESTED at the round cap. Escalate to the human operator (design section 6.6).'
            stage       = 'code-review'
            error_code  = 'CAP_CODE_REVIEW_ROUNDS'
            recorded_at = Get-SdlcUtcNowString
        }
        Write-Output 'Recorded CHANGES_REQUESTED. The round cap is reached; the run is BLOCKED for escalation.'
    }
    else {
        $state['current_stage'] = 'implementation'
        $state['run_status'] = 'IN_PROGRESS'
        $reviewState['approval_status'] = 'REVISION_REQUESTED'
        Write-Output ('Recorded CHANGES_REQUESTED. Implementation revision for round ' + ($used + 2) + ' of ' + $cap + ' is required. Each revised task needs a new G4 approval.')
    }

    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
