Set-StrictMode -Version 2.0

function New-DocSyncSummary {
    <#
      Builds the sanitized summary object. Sources is an ordered hashtable of
      name to @{ Status; Category }.
    #>
    param(
        [Parameter(Mandatory = $true)][System.Collections.Specialized.OrderedDictionary]$Sources,
        [Parameter(Mandatory = $true)][bool]$OutputWritten,
        [Parameter(Mandatory = $true)][int]$ExitCode
    )

    $sourceObjects = [ordered]@{}
    foreach ($name in $Sources.Keys) {
        $sourceObjects[$name] = [pscustomobject]@{
            status   = $Sources[$name].Status
            category = $Sources[$name].Category
        }
    }
    $summary = [pscustomobject]@{
        sources       = [pscustomobject]$sourceObjects
        outputWritten = $OutputWritten
        exitCode      = $ExitCode
    }
    return ConvertTo-Json -InputObject $summary -Depth 5 -Compress
}
