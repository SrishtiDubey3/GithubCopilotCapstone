[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    $root = Get-SdlcRepoRoot
    $config = Confirm-SdlcConfig -RepoRoot $root
    Confirm-SdlcRunId -Config $config -RunId $RunId
    $runDir = Get-SdlcRunDirectory -RepoRoot $root -Config $config -RunId $RunId

    if (Test-Path -LiteralPath $runDir) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Run directory already exists. Existing runs are never overwritten.'
    }

    $head = Invoke-SdlcGit -RepoRoot $root -Arguments @('rev-parse', 'HEAD')
    $baseSha = $head.Stdout.Trim()
    if ($head.ExitCode -ne 0 -or $baseSha -notmatch '^[0-9a-f]{40}$') {
        Stop-Sdlc -Code 'GIT_ERROR' -Message 'Could not resolve the base commit SHA.'
    }

    $state = New-SdlcRunState -Config $config -RunId $RunId -BaseSha $baseSha

    New-Item -ItemType Directory -Path $runDir | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $runDir 'history') | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $runDir 'evidence') | Out-Null
    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state

    Write-Output ('OK: initialized run ' + $RunId + ' at base ' + $baseSha)
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
