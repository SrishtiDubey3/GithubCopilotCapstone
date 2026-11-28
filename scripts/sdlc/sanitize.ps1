[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

try {
    $root = Get-SdlcRepoRoot
    $findings = @(Invoke-SdlcSanitizeScan -RepoRoot $root -RelativePath $Path)

    foreach ($f in $findings) {
        Write-Output ('FINDING rule=' + $f.Rule + ' line=' + $f.Line)
    }
    if ($findings.Count -gt 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Sensitive pattern(s) detected. Matched content is not shown or persisted.'
    }

    Write-Output 'OK: no configured sensitive patterns found. Pattern scanning is not a guarantee of absence.'
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
