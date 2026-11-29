[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # The result must match the Overall result line in verification-report.md. Agents never call this script.
    [Parameter(Mandatory = $true)]
    [ValidateSet('PASS', 'FAIL', 'NOT VERIFIED')]
    [string]$Result
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

function Get-VerificationFields {
    param([Parameter(Mandatory = $true)][string]$Body)

    $snapMatch = [regex]::Match($Body, '(?m)^\|\s*Snapshot ID\s*\|\s*([0-9a-f]{64})\s*\|')
    $verdictMatch = [regex]::Match($Body, '(?m)^\|\s*Code review verdict on this snapshot\s*\|\s*(APPROVE|CHANGES_REQUESTED)\s*\|')
    $overallMatch = [regex]::Match($Body, '(?m)^\|\s*Overall result\s*\|\s*(PASS|FAIL|NOT VERIFIED)\s*\|')
    if (-not ($snapMatch.Success -and $verdictMatch.Success -and $overallMatch.Success)) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'verification-report.md is missing the Snapshot ID, code review verdict, or Overall result rows.'
    }

    $evidencePattern = '^evidence/[A-Za-z0-9._\-/]+$'

    $commands = New-Object System.Collections.ArrayList
    $commandsSection = [regex]::Match($Body, '(?ms)^## 2\. Commands Executed\r?\n(.*?)(?=^## \d|\z)')
    foreach ($line in ($commandsSection.Groups[1].Value -split '\r?\n')) {
        if ($line -notmatch '^\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -ne 4 -or $cells[0] -in @('Command', '---', '')) { continue }
        if ($cells[2] -cnotmatch '^\d+$' -or $cells[3] -cnotmatch $evidencePattern) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('verification-report.md has a malformed command row: ' + $cells[0])
        }
        [void]$commands.Add([pscustomobject]@{ Command = $cells[0]; ExitCode = [int]$cells[2] })
    }

    $rows = @{}
    $matrixSection = [regex]::Match($Body, '(?ms)^## 3\. AC-to-Evidence Matrix\r?\n(.*?)(?=^## \d|\z)')
    foreach ($line in ($matrixSection.Groups[1].Value -split '\r?\n')) {
        if ($line -cnotmatch '^\|\s*AC-\d{3}\s*\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -ne 4 -or $cells[3] -cnotmatch '^(PASS|FAIL|NOT VERIFIED)$') {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('verification-report.md has a malformed AC row: ' + $cells[0])
        }
        if ($rows.ContainsKey($cells[0])) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('verification-report.md lists ' + $cells[0] + ' more than once.')
        }
        $rows[$cells[0]] = [pscustomobject]@{ TestIds = $cells[1]; Evidence = $cells[2]; Result = $cells[3] }
    }

    $flakyFailures = 0
    $flakySection = [regex]::Match($Body, '(?ms)^## 7\. Flaky Tests\r?\n(.*?)(?=^## \d|\z)')
    foreach ($line in ($flakySection.Groups[1].Value -split '\r?\n')) {
        if ($line -notmatch '^\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -eq 4 -and ($cells[1] -eq 'FAIL' -or $cells[2] -eq 'FAIL')) { $flakyFailures++ }
    }

    return [pscustomobject]@{
        SnapshotId      = $snapMatch.Groups[1].Value
        Verdict         = $verdictMatch.Groups[1].Value
        Overall         = $overallMatch.Groups[1].Value
        Commands        = @($commands.ToArray())
        Rows            = $rows
        FlakyFailures   = $flakyFailures
        EvidencePattern = $evidencePattern
    }
}

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $config = $ctx.Config
    $state = $ctx.State
    $runDir = $ctx.RunDirectory

    if ([string]$state['current_stage'] -ne 'verification') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('A verification result requires current_stage verification. Current stage is ' + $state['current_stage'] + '.')
    }
    Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage 'verification'

    $requirements = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'requirements'
    $requiredAcIds = @([regex]::Matches([string]$requirements.Parsed.Body, '(?m)^\|\s*(AC-\d{3})\s*\|[^\r\n]*\|\s*ACTIVE\s*\|') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    if ($requiredAcIds.Count -eq 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'requirements.md has no ACTIVE acceptance criteria. Verification cannot be recorded.'
    }

    $report = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'verification-report'
    Assert-SdlcStoredArtifactMatches -State $state -Current $report
    $reportState = $state['artifacts']['verification-report']
    $fields = Get-VerificationFields -Body ([string]$report.Parsed.Body)

    if ($fields.SnapshotId -ne [string]$state['snapshot']['snapshot_id']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'verification-report.md covers a different snapshot than the current implementation snapshot. The report is stale.'
    }
    if ($fields.Verdict -ne 'APPROVE') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Verification requires a current APPROVE code review verdict.'
    }
    if ($fields.Overall -ne $Result) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('verification-report.md states ' + $fields.Overall + ' but -Result is ' + $Result + '. Nothing was recorded.')
    }

    $failedRows = @($fields.Rows.Values | Where-Object { $_.Result -eq 'FAIL' }).Count
    $unverifiedRows = @($fields.Rows.Values | Where-Object { $_.Result -eq 'NOT VERIFIED' }).Count
    $nonZeroCommands = @($fields.Commands | Where-Object { $_.ExitCode -ne 0 }).Count

    if ($Result -eq 'PASS') {
        # PASS needs observed passing evidence for every ACTIVE AC, every command exit 0, and no failed flaky run hidden as PASS.
        if ($fields.Commands.Count -eq 0) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'PASS requires at least one executed command with evidence.'
        }
        if ($nonZeroCommands -gt 0 -or $fields.FlakyFailures -gt 0) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'PASS contradicts a non-zero command exit or a failed test run. Nothing was recorded.'
        }
        foreach ($acId in $requiredAcIds) {
            if (-not $fields.Rows.ContainsKey($acId)) {
                Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('PASS requires a row for required AC ' + $acId + '. Missing evidence is NOT VERIFIED, not PASS.')
            }
            $row = $fields.Rows[$acId]
            if ($row.Result -ne 'PASS' -or $row.TestIds -eq '' -or $row.Evidence -cnotmatch $fields.EvidencePattern) {
                Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('PASS requires observed PASS evidence for ' + $acId + '. Nothing was recorded.')
            }
        }
    }
    elseif ($Result -eq 'FAIL') {
        if ($failedRows -eq 0 -and $nonZeroCommands -eq 0 -and $fields.FlakyFailures -eq 0) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'FAIL contradicts the report: no failed AC row, non-zero command, or failed test run is listed.'
        }
    }
    else {
        if ($failedRows -eq 0 -and $unverifiedRows -eq 0 -and $nonZeroCommands -eq 0) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'NOT VERIFIED contradicts the report: no unverified AC row or missing command evidence is listed.'
        }
    }

    $existing = $reportState['verification']
    if ($null -ne $existing -and [string]$existing['result'] -ne 'NOT_RUN' -and [string]$existing['bound_sha256'] -eq $report.Hash -and [string]$existing['snapshot_id'] -eq $fields.SnapshotId) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'A verification result is already recorded for this report hash and snapshot.'
    }

    # Checked after all refusals above, so no write can happen without an interactive operator.
    if ([Console]::IsInputRedirected) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Recording a verification result requires an interactive console. Redirected input is refused.'
    }

    Write-Output '--- Verification result request ---'
    Write-Output ('Run:                ' + $RunId)
    Write-Output ('Snapshot ID:        ' + $fields.SnapshotId)
    Write-Output ('Report:             version ' + $reportState['version'] + ', SHA-256 ' + $report.Hash)
    Write-Output ('Result to record:   ' + $Result)
    Write-Output 'This records an execution result for human review. It does not accept the report. G7 is a separate approval.'

    $typedResult = Read-Host ('Type ' + $Result + ' to record this result (anything else aborts)')
    if ($typedResult -cne $Result) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Result not confirmed. Nothing was recorded.'
    }

    $prefixLength = [int]$config.gateRecorder.confirmationLength
    $typedPrefix = Read-Host ('Enter the first ' + $prefixLength + ' characters of the snapshot ID above (case-sensitive)')
    if ($typedPrefix -cne $fields.SnapshotId.Substring(0, $prefixLength)) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Snapshot confirmation does not match. Nothing was recorded.'
    }

    $reportRecheck = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path $report.Parsed.Path)
    $snapRecheck = (Get-SdlcCodeSnapshot -RepoRoot $ctx.RepoRoot -Config $config -BaseSha ([string]$state['base_sha'])).SnapshotId
    if ($reportRecheck -ne $report.Hash -or $snapRecheck -ne $fields.SnapshotId) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'The verification report or the code snapshot changed during confirmation. Nothing was recorded.'
    }

    $reportState['verification'] = [ordered]@{
        result       = $Result.Replace(' ', '_')
        bound_sha256 = $report.Hash
        snapshot_id  = $fields.SnapshotId
    }
    Add-SdlcTraceEvent -State $state -Event ('verification-recorded:' + $Result) -Stage 'verification' -Artifact 'verification-report' -Version ([int]$reportState['version'])

    if ($Result -eq 'PASS') {
        $state['run_status'] = 'AWAITING_APPROVAL'
        Write-Output 'Recorded PASS. The verification report is ready for human acceptance (G7).'
    }
    elseif ($Result -eq 'FAIL') {
        # Design section 6.8: a verification FAIL returns to implementation. Each distinct FAIL (report hash + snapshot)
        # counts once toward the verification remediation cap. The FAIL that would exceed the cap blocks the run.
        $failKey = $report.Hash + ':' + $fields.SnapshotId
        $remUsed = [int]$state['caps']['verification_remediation_cycles_used']
        $remCap = if ($null -ne $state['caps']['verification_remediation_cycles']) { [int]$state['caps']['verification_remediation_cycles'] } else { [int]$config.caps.verificationRemediationCycles }
        $remKeys = @($state['caps']['verification_remediation_keys'])
        if ($remKeys -contains $failKey) {
            Write-Output 'Recorded FAIL. This FAIL is already counted toward the remediation cap.'
        }
        elseif ($remUsed -ge $remCap) {
            $state['run_status'] = 'BLOCKED'
            $state['current_stage'] = 'verification'
            $state['blocked'] = [ordered]@{
                reason      = 'Verification FAIL after the remediation cap was exhausted. Human intervention is required before any further remediation.'
                stage       = 'verification'
                error_code  = 'CAP_VERIFICATION_REMEDIATION'
                recorded_at = Get-SdlcUtcNowString
            }
            Add-SdlcTraceEvent -State $state -Event 'verification-cap-reached' -Stage 'verification' -Artifact 'verification-report' -Version ([int]$reportState['version'])
            Write-Output 'Recorded FAIL. The verification remediation cap is exhausted; the run is BLOCKED for human intervention.'
        }
        else {
            $state['caps']['verification_remediation_cycles_used'] = $remUsed + 1
            $state['caps']['verification_remediation_keys'] = @($remKeys + $failKey)
            $state['current_stage'] = 'implementation'
            $state['run_status'] = 'IN_PROGRESS'
            Write-Output ('Recorded FAIL. Verification remediation ' + ($remUsed + 1) + ' of ' + $remCap + ' starts. Changed tasks need new G4 approvals, a new code review, and G5 before verification.')
        }
    }
    else {
        $state['run_status'] = 'IN_PROGRESS'
        Write-Output 'Recorded NOT VERIFIED. Supply the missing evidence and re-run verification.'
    }

    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
