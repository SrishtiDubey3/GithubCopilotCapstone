[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    [Parameter(Mandatory = $true)]
    [ValidateSet('implementation', 'code-review', 'verification', 'pull-request')]
    [string]$Stage,

    # Without this switch the script only checks prerequisites and writes nothing.
    [switch]$Enter
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $state = $ctx.State
    $config = $ctx.Config

    if ($Stage -eq 'pull-request') {
        Assert-SdlcPullRequestEntry -Ctx $ctx -RunId $RunId
    }
    else {
        Assert-SdlcImplementationEntry -Ctx $ctx -RunId $RunId -Stage $Stage
    }

    if (-not $Enter) {
        Write-Output ('Prerequisites for ' + $Stage + ' are satisfied. Nothing was written. Re-run with -Enter to enter the stage.')
        exit 0
    }

    if ($Stage -eq 'implementation') {
        # Implementation entry is first-entry only. Revisions re-enter through G4 without re-entering the stage.
        if ([string]$state['current_stage'] -ne 'impl-plan') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Implementation entry requires current_stage impl-plan. Current stage is ' + $state['current_stage'] + '.')
        }
        if ($null -ne $state['snapshot']['snapshot_id']) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation has already been entered for this run. Revisions proceed through G4.'
        }
        $snap = Get-SdlcCodeSnapshot -RepoRoot $ctx.RepoRoot -Config $config -BaseSha ([string]$state['base_sha'])
        if ($snap.PresentCount -ne 0 -or $snap.DeletedCount -ne 0) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The in-scope baseline is not clean. Commit or revert changes in the implementation scope before entering implementation.'
        }
        $state['snapshot'] = [ordered]@{ snapshot_id = $snap.SnapshotId; computed_at = Get-SdlcUtcNowString }
        $state['current_stage'] = 'implementation'
        $state['run_status'] = 'IN_PROGRESS'
        Add-SdlcTraceEvent -State $state -Event 'implementation-entered' -Stage 'implementation'
        Write-Output ('Entered implementation. Baseline snapshot ' + $snap.SnapshotId)
    }
    elseif ($Stage -eq 'code-review') {
        if ([string]$state['current_stage'] -ne 'implementation') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Code review requires current_stage implementation. Current stage is ' + $state['current_stage'] + '.')
        }
        $state['current_stage'] = 'code-review'
        $state['run_status'] = 'IN_PROGRESS'
        Add-SdlcTraceEvent -State $state -Event 'code-review-entered' -Stage 'code-review'
        Write-Output 'Entered code-review.'
    }
    elseif ($Stage -eq 'verification') {
        if ([string]$state['current_stage'] -ne 'code-review') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Verification requires current_stage code-review. Current stage is ' + $state['current_stage'] + '.')
        }
        $state['current_stage'] = 'verification'
        $state['run_status'] = 'IN_PROGRESS'
        Add-SdlcTraceEvent -State $state -Event 'verification-entered' -Stage 'verification'
        Write-Output 'Entered verification.'
    }
    if ($Stage -eq 'pull-request') {
        if ([string]$state['current_stage'] -ne 'verification') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Pull request stage requires current_stage verification. Current stage is ' + $state['current_stage'] + '.')
        }
        $state['current_stage'] = 'pr'
        $state['run_status'] = 'IN_PROGRESS'
        Add-SdlcTraceEvent -State $state -Event 'pr-entered' -Stage 'pr'
        Write-Output 'Entered pull-request stage.'
    }

    Write-SdlcJsonFile -Path (Join-Path $ctx.RunDirectory 'run-state.json') -Data $state
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
