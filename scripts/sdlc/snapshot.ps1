[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # Writes the manifest to the run evidence directory. Without this switch the script is read-only.
    [switch]$Record
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $root = $ctx.RepoRoot
    $config = $ctx.Config
    $baseSha = [string]$ctx.State['base_sha']

    # Candidate set and manifest rules live in Get-SdlcCodeSnapshot (design section 7.5).
    $snap = Get-SdlcCodeSnapshot -RepoRoot $root -Config $config -BaseSha $baseSha
    $manifest = $snap.Manifest
    $snapshotId = $snap.SnapshotId

    Write-Output ('snapshot_id ' + $snapshotId)
    Write-Output ('present ' + $snap.PresentCount + ' deleted ' + $snap.DeletedCount)
    Write-Output ('head_sha (informational) ' + (Invoke-SdlcGit -RepoRoot $root -Arguments @('rev-parse', 'HEAD')).Stdout.Trim())

    if ($Record) {
        $evidence = Join-Path $ctx.RunDirectory 'evidence'
        $target = Join-Path $evidence ('snapshot-' + $snapshotId + '.manifest')
        Write-SdlcTextAtomic -Path $target -Text $manifest
        Write-Output ('recorded ' + (Split-Path -Leaf $target))
    }
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
