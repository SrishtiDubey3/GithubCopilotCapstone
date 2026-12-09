[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # Stamps unstamped artifacts and marks stale dependents in run-state.json only. Never writes approvals.json.
    [switch]$Apply
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $result = Invoke-SdlcValidation -RepoRoot $ctx.RepoRoot -Config $ctx.Config -RunId $RunId -Apply:$Apply

    foreach ($f in @($result.Findings)) {
        Write-Output ($f.Severity + ' ' + $f.Code + ' [' + $f.Artifact + '] ' + $f.Message)
    }

    if (-not $result.Pass) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Validation failed. See FAIL findings above.'
    }
    Write-Output 'OK: validation passed (no FAIL findings).'
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
