Set-StrictMode -Version 2.0

$script:DocSyncReadmeNamePattern = '(?i)^readme(\.[a-z0-9]+)?$'

function New-DocSyncSourceResult {
    param(
        [bool]$Ok,
        [AllowNull()][string]$Category,
        [AllowNull()][string]$Title,
        [AllowNull()][string]$Body
    )
    return [pscustomobject]@{ Ok = $Ok; Category = $Category; Title = $Title; Body = $Body }
}

function Get-DocSyncOptionalText {
    param($Object, [string]$Name)
    if (-not (Test-DocSyncProperty -Object $Object -Name $Name)) { return $null }
    $value = $Object.$Name
    if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value)) { return $null }
    return ($value -replace '\s*\r?\n\s*', ' ').Trim()
}

function ConvertFrom-DocSyncReadmeContent {
    <#
      Decodes GitHub base64 README content as strict UTF-8. Returns the
      normalized text, $null for a malformed payload, or an empty string for
      genuinely empty content (represented as Not Available by the caller).
    #>
    param([string]$Encoded)

    try {
        $clean = $Encoded -replace '\s', ''
        if ($clean.Length -eq 0) { return '' }
        $bytes = [Convert]::FromBase64String($clean)
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        $decoded = $strict.GetString($bytes)
    }
    catch {
        return $null
    }
    if ([string]::IsNullOrWhiteSpace($decoded)) { return '' }
    return (ConvertTo-DocSyncText -Source $decoded)
}

function Get-DocSyncGitHubSource {
    <#
      Retrieves repository metadata and README content. Optional README content
      becomes Not Available only when the repository root listing confirms that
      no README entry exists (Q-004, DD-6).
    #>
    param(
        [Parameter(Mandatory = $true)]$GitHubConfig,
        [Parameter(Mandatory = $true)][hashtable]$Headers,
        [int]$TimeoutSeconds = 30,
        [Parameter(Mandatory = $true)][scriptblock]$Transport
    )

    $repoUrl = $GitHubConfig.BaseUrl + '/repos/' + [Uri]::EscapeDataString($GitHubConfig.Owner) + '/' + [Uri]::EscapeDataString($GitHubConfig.Repo)
    $title = 'GitHub Repository'

    $repo = Invoke-DocSyncRequest -Uri $repoUrl -Headers $Headers -TimeoutSeconds $TimeoutSeconds -Transport $Transport
    if (-not $repo.Ok) { return New-DocSyncSourceResult -Ok $false -Category $repo.Category -Title $title -Body $null }

    $description = Get-DocSyncOptionalText -Object $repo.Json -Name 'description'
    $branch = Get-DocSyncOptionalText -Object $repo.Json -Name 'default_branch'

    $readmeText = $null
    $readme = Invoke-DocSyncRequest -Uri ($repoUrl + '/readme') -Headers $Headers -TimeoutSeconds $TimeoutSeconds -Transport $Transport
    if ($readme.Ok) {
        if (-not (Test-DocSyncProperty -Object $readme.Json -Name 'content') -or $readme.Json.content -isnot [string]) {
            return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
        }
        $readmeText = ConvertFrom-DocSyncReadmeContent -Encoded $readme.Json.content
        if ($null -eq $readmeText) {
            return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null
        }
    }
    elseif ($readme.Category -eq 'NOT_FOUND') {
        $listing = Invoke-DocSyncRequest -Uri ($repoUrl + '/contents') -Headers $Headers -TimeoutSeconds $TimeoutSeconds -Transport $Transport
        if (-not $listing.Ok) { return New-DocSyncSourceResult -Ok $false -Category $listing.Category -Title $title -Body $null }
        if ($listing.Json -isnot [System.Array]) { return New-DocSyncSourceResult -Ok $false -Category 'UNUSABLE_RESPONSE' -Title $title -Body $null }
        foreach ($entry in $listing.Json) {
            if ((Test-DocSyncProperty -Object $entry -Name 'name') -and ([string]$entry.name) -match $script:DocSyncReadmeNamePattern) {
                return New-DocSyncSourceResult -Ok $false -Category 'NOT_FOUND' -Title $title -Body $null
            }
        }
    }
    else {
        return New-DocSyncSourceResult -Ok $false -Category $readme.Category -Title $title -Body $null
    }

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Repository: ' + $GitHubConfig.Owner + '/' + $GitHubConfig.Repo)
    [void]$lines.Add('Description: ' + $(if ($description) { $description } else { 'Not Available' }))
    [void]$lines.Add('Default branch: ' + $(if ($branch) { $branch } else { 'Not Available' }))
    [void]$lines.Add('')
    [void]$lines.Add('### README')
    [void]$lines.Add('')
    [void]$lines.Add($(if ($readmeText) { $readmeText } else { 'Not Available' }))
    return New-DocSyncSourceResult -Ok $true -Category $null -Title $title -Body ($lines -join "`n")
}
