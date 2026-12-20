<#
.SYNOPSIS
Runs every automated test suite in this repository.

.DESCRIPTION
tests\framework (SDLC framework) is written in Pester 3.x syntax ("Should Be").
tests\docsync (DocSync) is written in Pester 5.x syntax ("Should -Be").
The two suites cannot share one Pester session, so each runs in its own child process.
Exit code is 0 only when both suites pass.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('All', 'Framework', 'DocSync')]
    [string]$Suite = 'All'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$exe = (Get-Process -Id $PID).Path

$suites = @(
    @{ Name = 'Framework'; Path = Join-Path $PSScriptRoot 'framework'; Version = '3.4.0'; Mode = 'v3' },
    @{ Name = 'DocSync'; Path = Join-Path $PSScriptRoot 'docsync'; Version = '5.7.1'; Mode = 'v5' }
)

$failed = 0
foreach ($s in $suites) {
    if ($Suite -ne 'All' -and $Suite -ne $s.Name) { continue }

    $run = if ($s.Mode -eq 'v3') {
        "Import-Module Pester -RequiredVersion $($s.Version) -ErrorAction Stop; `$r = Invoke-Pester -Path '$($s.Path)' -PassThru"
    }
    else {
        "Import-Module Pester -RequiredVersion $($s.Version) -ErrorAction Stop; `$r = Invoke-Pester -Path '$($s.Path)' -Output Minimal -PassThru"
    }
    $command = "$run; if (`$r.FailedCount -gt 0) { exit 1 } else { exit 0 }"

    Write-Host "=== $($s.Name) suite (Pester $($s.Version)) ===" -ForegroundColor Cyan
    & $exe -NoProfile -ExecutionPolicy Bypass -Command $command
    if ($LASTEXITCODE -ne 0) {
        Write-Host "$($s.Name) suite FAILED" -ForegroundColor Red
        $failed++
    }
}

exit $failed
