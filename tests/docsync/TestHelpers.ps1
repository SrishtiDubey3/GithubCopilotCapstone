Set-StrictMode -Version 2.0

$script:DocSyncRoot = Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\..')
$script:DocSyncSrc = Join-Path -Path $script:DocSyncRoot -ChildPath 'src\docsync'
$script:DocSyncFixtures = Join-Path -Path $PSScriptRoot -ChildPath 'fixtures'

. (Join-Path -Path $script:DocSyncSrc -ChildPath 'modules\Import-DocSyncModules.ps1')

function Get-DocSyncFixturePath {
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    return Join-Path -Path $script:DocSyncFixtures -ChildPath $RelativePath
}

function Read-DocSyncFixture {
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    $path = Get-DocSyncFixturePath -RelativePath $RelativePath
    return [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
}

function New-DocSyncFakeTransport {
    <#
      Returns a scriptblock transport. $Responses maps a URL substring to a
      response object {StatusCode; Content; TransportCategory}. The hashtable
      $Counter (shared by reference) records the number of calls made.
    #>
    param(
        [Parameter(Mandatory = $true)][hashtable]$Responses,
        [Parameter(Mandatory = $true)][hashtable]$Counter
    )
    $Counter['Calls'] = 0
    $Counter['Urls'] = New-Object System.Collections.ArrayList
    return {
        param($Uri, $Headers, $TimeoutSeconds)
        $Counter['Calls'] = [int]$Counter['Calls'] + 1
        [void]$Counter['Urls'].Add($Uri)
        $best = $null
        foreach ($key in $Responses.Keys) {
            if ($Uri.Contains($key) -and ($null -eq $best -or $key.Length -gt $best.Length)) {
                $best = $key
            }
        }
        if ($null -ne $best) {
            return $Responses[$best]
        }
        return [pscustomobject]@{ StatusCode = 0; Content = ''; TransportCategory = 'NETWORK_ERROR' }
    }.GetNewClosure()
}

function New-DocSyncTempRoot {
    $base = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('docsync-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    return $base
}
