Set-StrictMode -Version 2.0

$script:DocSyncConfigKeyPattern = '(?i)token|password|secret|credential|api[_-]?key'
$script:DocSyncAcFieldPattern = '^[A-Za-z0-9_-]{1,64}$'
$script:DocSyncBaseUrlPattern = '^https://[^/?#@\s]+/?$'
$script:DocSyncOwnerRepoPattern = '^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$'
$script:DocSyncIssueKeyPattern = '^[A-Z][A-Z0-9_]{1,31}-[1-9][0-9]{0,8}$'
$script:DocSyncPageIdPattern = '^[0-9]{1,20}$'

function Test-DocSyncCredentialLikeKey {
    param([Parameter(Mandatory = $true)][AllowNull()]$Node)

    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        foreach ($property in $Node.PSObject.Properties) {
            if ($property.Name -match $script:DocSyncConfigKeyPattern) { return $true }
            if (Test-DocSyncCredentialLikeKey -Node $property.Value) { return $true }
        }
    }
    return $false
}

function Read-DocSyncConfig {
    <#
      Loads and validates a credential-free JSON configuration.
      Throws a [DocSyncException] with Exit 2 (REFUSED) or Category CONFIG_INVALID.
      Returns a normalized [pscustomobject].
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw (New-DocSyncRefusal -Message 'Configuration file was not found.')
    }

    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        $config = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    }
    catch {
        throw (New-DocSyncRefusal -Message 'Configuration file is not valid JSON.')
    }

    if ($null -eq $config -or $config -isnot [System.Management.Automation.PSCustomObject]) {
        throw (New-DocSyncRefusal -Message 'Configuration root must be a JSON object.')
    }
    if (Test-DocSyncCredentialLikeKey -Node $config) {
        throw (New-DocSyncRefusal -Message 'Configuration must not contain credential-like keys.')
    }

    $github = Get-DocSyncSection -Config $config -Name 'github'
    $jira = Get-DocSyncSection -Config $config -Name 'jira'
    $confluence = Get-DocSyncSection -Config $config -Name 'confluence'
    $output = Get-DocSyncSection -Config $config -Name 'output'
    $http = Get-DocSyncOptionalSection -Config $config -Name 'http'

    $owner = Get-DocSyncRequiredString -Section $github -Name 'owner' -Context 'github.owner'
    $repo = Get-DocSyncRequiredString -Section $github -Name 'repo' -Context 'github.repo'
    if ($owner -notmatch $script:DocSyncOwnerRepoPattern -or $owner -eq '.' -or $owner -eq '..') {
        throw (New-DocSyncRefusal -Message 'github.owner is not a valid owner name.')
    }
    if ($repo -notmatch $script:DocSyncOwnerRepoPattern -or $repo -eq '.' -or $repo -eq '..') {
        throw (New-DocSyncRefusal -Message 'github.repo is not a valid repository name.')
    }

    $githubBase = 'https://api.github.com'
    if (Test-DocSyncProperty -Object $github -Name 'baseUrl') {
        $githubBase = Get-DocSyncRequiredString -Section $github -Name 'baseUrl' -Context 'github.baseUrl'
    }
    $jiraBase = Get-DocSyncRequiredString -Section $jira -Name 'baseUrl' -Context 'jira.baseUrl'
    $confBase = Get-DocSyncRequiredString -Section $confluence -Name 'baseUrl' -Context 'confluence.baseUrl'
    foreach ($base in @(@{ Value = $githubBase; Name = 'github.baseUrl' }, @{ Value = $jiraBase; Name = 'jira.baseUrl' }, @{ Value = $confBase; Name = 'confluence.baseUrl' })) {
        if ($base.Value -notmatch $script:DocSyncBaseUrlPattern) {
            throw (New-DocSyncRefusal -Message ($base.Name + ' must be an https origin without path, query or credentials.'))
        }
    }

    $issueKey = Get-DocSyncRequiredString -Section $jira -Name 'issueKey' -Context 'jira.issueKey'
    if ($issueKey -cnotmatch $script:DocSyncIssueKeyPattern) {
        throw (New-DocSyncRefusal -Message 'jira.issueKey is not a valid Jira issue key.')
    }

    $acField = $null
    if (Test-DocSyncProperty -Object $jira -Name 'acField') {
        $acField = Get-DocSyncRequiredString -Section $jira -Name 'acField' -Context 'jira.acField'
        if ($acField -notmatch $script:DocSyncAcFieldPattern) {
            throw (New-DocSyncRefusal -Message 'jira.acField is not a valid field identifier.')
        }
    }

    $pageId = Get-DocSyncPageId -Section $confluence
    $outputPath = Get-DocSyncRequiredString -Section $output -Name 'path' -Context 'output.path'

    $timeout = 30
    if ($null -ne $http -and (Test-DocSyncProperty -Object $http -Name 'timeoutSeconds')) {
        $rawTimeout = $http.timeoutSeconds
        if ($rawTimeout -isnot [int] -and $rawTimeout -isnot [long]) {
            throw (New-DocSyncRefusal -Message 'http.timeoutSeconds must be an integer.')
        }
        $timeout = [int]$rawTimeout
        if ($timeout -lt 5 -or $timeout -gt 120) {
            throw (New-DocSyncRefusal -Message 'http.timeoutSeconds must be between 5 and 120.')
        }
    }

    return [pscustomobject]@{
        GitHub     = [pscustomobject]@{ Owner = $owner; Repo = $repo; BaseUrl = $githubBase.TrimEnd('/') }
        Jira       = [pscustomobject]@{ BaseUrl = $jiraBase.TrimEnd('/'); IssueKey = $issueKey; AcField = $acField }
        Confluence = [pscustomobject]@{ BaseUrl = $confBase.TrimEnd('/'); PageId = $pageId }
        Output     = [pscustomobject]@{ Path = $outputPath }
        TimeoutSeconds = $timeout
    }
}

function New-DocSyncRefusal {
    param([Parameter(Mandatory = $true)][string]$Message)
    return New-Object System.Exception(('REFUSED: ' + $Message))
}

function Test-DocSyncProperty {
    param($Object, [string]$Name)
    return ($null -ne $Object) -and ($Object.PSObject.Properties.Name -contains $Name)
}

function Get-DocSyncSection {
    param($Config, [string]$Name)
    if (-not (Test-DocSyncProperty -Object $Config -Name $Name) -or $Config.$Name -isnot [System.Management.Automation.PSCustomObject]) {
        throw (New-DocSyncRefusal -Message ('Missing required section: ' + $Name + '.'))
    }
    return $Config.$Name
}

function Get-DocSyncOptionalSection {
    param($Config, [string]$Name)
    if (-not (Test-DocSyncProperty -Object $Config -Name $Name)) { return $null }
    if ($Config.$Name -isnot [System.Management.Automation.PSCustomObject]) {
        throw (New-DocSyncRefusal -Message ('Section must be an object: ' + $Name + '.'))
    }
    return $Config.$Name
}

function Get-DocSyncRequiredString {
    param($Section, [string]$Name, [string]$Context)
    if (-not (Test-DocSyncProperty -Object $Section -Name $Name) -or $Section.$Name -isnot [string] -or [string]::IsNullOrWhiteSpace($Section.$Name)) {
        throw (New-DocSyncRefusal -Message ('Missing or empty mandatory value: ' + $Context + '.'))
    }
    return ([string]$Section.$Name).Trim()
}

function Get-DocSyncPageId {
    param($Section)
    if (-not (Test-DocSyncProperty -Object $Section -Name 'pageId')) {
        throw (New-DocSyncRefusal -Message 'Missing mandatory value: confluence.pageId.')
    }
    $value = $Section.pageId
    if ($value -is [int] -or $value -is [long]) {
        $text = [string]$value
    }
    elseif ($value -is [string]) {
        $text = $value.Trim()
    }
    else {
        throw (New-DocSyncRefusal -Message 'confluence.pageId must be a string or integer.')
    }
    if ($text -notmatch $script:DocSyncPageIdPattern) {
        throw (New-DocSyncRefusal -Message 'confluence.pageId is not a valid page identifier.')
    }
    return $text
}
