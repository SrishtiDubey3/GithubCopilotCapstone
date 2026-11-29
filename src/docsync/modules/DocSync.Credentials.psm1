Set-StrictMode -Version 2.0

function Get-DocSyncCredentials {
    <#
      Reads credentials from environment variables only. Values are returned
      in a hashtable and must never be written to output, logs or fixtures.
    #>
    $github = [Environment]::GetEnvironmentVariable('DOCSYNC_GITHUB_TOKEN')
    $user = [Environment]::GetEnvironmentVariable('DOCSYNC_ATLASSIAN_USER')
    $apiToken = [Environment]::GetEnvironmentVariable('DOCSYNC_ATLASSIAN_API_TOKEN')

    return @{
        GitHubToken       = if ([string]::IsNullOrWhiteSpace($github)) { $null } else { $github }
        AtlassianUser     = if ([string]::IsNullOrWhiteSpace($user)) { $null } else { $user }
        AtlassianApiToken = if ([string]::IsNullOrWhiteSpace($apiToken)) { $null } else { $apiToken }
    }
}

function New-DocSyncAuthHeaders {
    <#
      Builds per-source request headers. Returns $null when a required
      credential is missing, so the caller can report AUTH_CREDENTIAL_MISSING
      without making a network call.
    #>
    param(
        [Parameter(Mandatory = $true)][ValidateSet('GitHub', 'Atlassian')][string]$Source,
        [Parameter(Mandatory = $true)][hashtable]$Credentials
    )

    if ($Source -eq 'GitHub') {
        if ($null -eq $Credentials.GitHubToken) { return $null }
        return @{
            'Authorization' = 'Bearer ' + $Credentials.GitHubToken
            'User-Agent'    = 'DocSync'
            'Accept'        = 'application/vnd.github+json'
        }
    }

    if ($null -eq $Credentials.AtlassianUser -or $null -eq $Credentials.AtlassianApiToken) { return $null }
    $pair = $Credentials.AtlassianUser + ':' + $Credentials.AtlassianApiToken
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pair))
    return @{
        'Authorization' = 'Basic ' + $encoded
        'Accept'        = 'application/json'
    }
}
