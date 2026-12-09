[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath '..\..\docsync.config.json')
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'modules\Import-DocSyncModules.ps1')

$rootDirectory = [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))

try {
    $result = Invoke-DocSyncRun -ConfigPath $ConfigPath -RootDirectory $rootDirectory
}
catch {
    [Console]::Error.WriteLine('INTERNAL_ERROR')
    $result = [pscustomobject]@{
        ExitCode = 1
        Summary  = '{"sources":{},"outputWritten":false,"exitCode":1}'
        Notices  = @()
    }
}

foreach ($notice in $result.Notices) {
    [Console]::Error.WriteLine([string]$notice)
}
[Console]::Out.WriteLine($result.Summary)
exit $result.ExitCode
