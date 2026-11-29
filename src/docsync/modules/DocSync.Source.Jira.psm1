Set-StrictMode -Version 2.0

function Get-DocSyncJiraSource {
    <#
      Retrieves a Jira issue and derives its acceptance criteria (Section 6.4).
      The configured dedicated field takes precedence when it has text.
    #>
    param(
        [Parameter(Mandatory = $true)]$JiraConfig,
        [Parameter(Mandatory = $true)][hashtable]$Headers,
        [int]$TimeoutSeconds = 30,
        [Parameter(Mandatory = $true)][scriptblock]$Transport
    )

    $title = 'Jira Issue ' + $JiraConfig.IssueKey
    $fields = 'summary,status,description'
    if ($null -ne $JiraConfig.AcField) { $fields = $fields + ',' + $JiraConfig.AcField }
    $url = $JiraConfig.BaseUrl + '/rest/api/2/issue/' + [Uri]::EscapeDataString($JiraConfig.IssueKey) + '?fields=' + $fields

    $result = Invoke-DocSyncRequest -Uri $url -Headers $Headers -TimeoutSeconds $TimeoutSeconds -Transport $Transport
    if (-not $result.Ok) { return New-DocSyncSourceResult -Ok $false -Category $result.Category -Title $title -Body $null }

    $issue = $result.Json
    if (-not (Test-DocSyncProperty -Object $issue -Name 'key') -or [string]$issue.key -cne $JiraConfig.IssueKey -or
        -not (Test-DocSyncProperty -Object $issue -Name 'fields') -or $null -eq $issue.fields) {
        return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
    }
    $f = $issue.fields

    $summary = Get-DocSyncOptionalText -Object $f -Name 'summary'
    $status = $null
    if ((Test-DocSyncProperty -Object $f -Name 'status') -and $null -ne $f.status) {
        $status = Get-DocSyncOptionalText -Object $f.status -Name 'name'
    }

    $description = $null
    if (Test-DocSyncProperty -Object $f -Name 'description') {
        if ($null -ne $f.description -and $f.description -isnot [string]) {
            return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
        }
        $description = ConvertTo-DocSyncText -Source ([string]$f.description)
    }

    $fieldText = $null
    if ($null -ne $JiraConfig.AcField -and (Test-DocSyncProperty -Object $f -Name $JiraConfig.AcField)) {
        try {
            $fieldText = Get-DocSyncJiraFieldAcceptanceCriteria -Value $f.($JiraConfig.AcField)
        }
        catch {
            return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($fieldText)) {
        $criteria = @($fieldText -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
    }
    else {
        $criteria = Get-DocSyncJiraAcceptanceCriteria -DescriptionText $description
    }

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Issue: ' + $JiraConfig.IssueKey)
    [void]$lines.Add('Summary: ' + $(if ($summary) { $summary } else { 'Not Available' }))
    [void]$lines.Add('Status: ' + $(if ($status) { $status } else { 'Not Available' }))
    [void]$lines.Add('')
    [void]$lines.Add('### Acceptance criteria')
    [void]$lines.Add('')
    if ($criteria.Count -eq 0) {
        [void]$lines.Add('Not Available')
    }
    else {
        foreach ($item in $criteria) { [void]$lines.Add('- ' + $item) }
    }
    [void]$lines.Add('')
    [void]$lines.Add('### Description')
    [void]$lines.Add('')
    [void]$lines.Add($(if ([string]::IsNullOrWhiteSpace($description)) { 'Not Available' } else { $description }))
    return New-DocSyncSourceResult -Ok $true -Category $null -Title $title -Body ($lines -join "`n")
}
