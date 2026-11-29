Set-StrictMode -Version 2.0

function Get-DocSyncSecretValues {
    <#
      Returns every sensitive literal that must never appear in output.
      Credentials is a hashtable with optional GitHubToken, AtlassianUser and
      AtlassianApiToken entries.
    #>
    param([hashtable]$Credentials)

    $values = New-Object System.Collections.ArrayList
    if ($null -eq $Credentials) { return ,@() }

    foreach ($name in @('GitHubToken', 'AtlassianUser', 'AtlassianApiToken')) {
        if ($Credentials.ContainsKey($name) -and -not [string]::IsNullOrEmpty([string]$Credentials[$name])) {
            [void]$values.Add([string]$Credentials[$name])
        }
    }

    if ($Credentials.ContainsKey('AtlassianUser') -and $Credentials.ContainsKey('AtlassianApiToken') -and
        -not [string]::IsNullOrEmpty([string]$Credentials['AtlassianUser']) -and
        -not [string]::IsNullOrEmpty([string]$Credentials['AtlassianApiToken'])) {
        $pair = [string]$Credentials['AtlassianUser'] + ':' + [string]$Credentials['AtlassianApiToken']
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pair))
        [void]$values.Add($encoded)
    }

    return [string[]]$values.ToArray()
}

function Remove-DocSyncSecrets {
    <#
      Replaces known secret literals and authorization header values in text.
      Literals are replaced longest first so that a value containing another
      value is fully covered.
    #>
    param(
        [AllowNull()][string]$Text,
        [string[]]$SecretValues = @()
    )

    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    $result = $Text
    $ordered = @($SecretValues | Where-Object { -not [string]::IsNullOrEmpty($_) } | Sort-Object -Property Length -Descending)
    foreach ($secret in $ordered) {
        $result = $result.Replace($secret, '[REDACTED]')
    }

    $result = [regex]::Replace($result, '(?i)(Authorization\s*[:=]\s*)[^\r\n"]+', '$1[REDACTED]')
    # Minimum length keeps ordinary prose such as "Basic usage" unchanged.
    $result = [regex]::Replace($result, '(?i)\bBearer\s+[A-Za-z0-9\-._~+/]{16,}=*', 'Bearer [REDACTED]')
    $result = [regex]::Replace($result, '(?i)\bBasic\s+[A-Za-z0-9+/]{16,}=*', 'Basic [REDACTED]')
    return $result
}
