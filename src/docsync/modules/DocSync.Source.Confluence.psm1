Set-StrictMode -Version 2.0

$script:DocSyncConfluencePageApiPrefix = '/wiki/api/v2/pages/'

function Get-DocSyncConfluenceSource {
    <#
      Retrieves a Confluence page. The API path prefix is isolated in one
      constant because it is unverified (OQ-002, DR-044).
    #>
    param(
        [Parameter(Mandatory = $true)]$ConfluenceConfig,
        [Parameter(Mandatory = $true)][hashtable]$Headers,
        [int]$TimeoutSeconds = 30,
        [Parameter(Mandatory = $true)][scriptblock]$Transport
    )

    $title = 'Confluence Page ' + $ConfluenceConfig.PageId
    $url = $ConfluenceConfig.BaseUrl + $script:DocSyncConfluencePageApiPrefix + [Uri]::EscapeDataString($ConfluenceConfig.PageId) + '?body-format=storage'

    $result = Invoke-DocSyncRequest -Uri $url -Headers $Headers -TimeoutSeconds $TimeoutSeconds -Transport $Transport
    if (-not $result.Ok) { return New-DocSyncSourceResult -Ok $false -Category $result.Category -Title $title -Body $null }

    $page = $result.Json
    if (-not (Test-DocSyncProperty -Object $page -Name 'id') -or [string]$page.id -cne $ConfluenceConfig.PageId) {
        return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
    }
    if (-not (Test-DocSyncProperty -Object $page -Name 'body') -or $null -eq $page.body -or
        -not (Test-DocSyncProperty -Object $page.body -Name 'storage') -or $null -eq $page.body.storage -or
        $page.body.storage.value -isnot [string]) {
        return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
    }

    $pageTitle = Get-DocSyncOptionalText -Object $page -Name 'title'
    $content = ConvertTo-DocSyncText -Source $page.body.storage.value

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Page: ' + $(if ($pageTitle) { $pageTitle } else { 'Not Available' }))
    [void]$lines.Add('')
    [void]$lines.Add($(if ([string]::IsNullOrWhiteSpace($content)) { 'Not Available' } else { $content }))
    return New-DocSyncSourceResult -Ok $true -Category $null -Title $title -Body ($lines -join "`n")
}
