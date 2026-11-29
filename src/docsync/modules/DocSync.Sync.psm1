Set-StrictMode -Version 2.0

function Invoke-DocSyncRun {
    <#
      Runs one synchronization. Returns [pscustomobject]{ ExitCode, Summary, Notices }.
      Transport is injectable so tests can supply mocked responses.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ConfigPath,
        [Parameter(Mandatory = $true)][string]$RootDirectory,
        [scriptblock]$Transport = $null
    )

    if ($null -eq $Transport) {
        $Transport = { param($Uri, $Headers, $TimeoutSeconds) Invoke-DocSyncTransport -Uri $Uri -Headers $Headers -TimeoutSeconds $TimeoutSeconds }
    }

    $notices = New-Object System.Collections.ArrayList
    $sources = New-Object System.Collections.Specialized.OrderedDictionary
    $sources['github'] = @{ Status = 'NOT_ATTEMPTED'; Category = $null }
    $sources['jira'] = @{ Status = 'NOT_ATTEMPTED'; Category = $null }
    $sources['confluence'] = @{ Status = 'NOT_ATTEMPTED'; Category = $null }

    try {
        $config = Read-DocSyncConfig -Path $ConfigPath
        $target = Resolve-DocSyncOutputPath -RootDirectory $RootDirectory -OutputPath $config.Output.Path
        Test-DocSyncPreflight -TargetPath $target
    }
    catch {
        [void]$notices.Add($_.Exception.Message)
        return New-DocSyncRunResult -ExitCode 2 -Sources $sources -OutputWritten $false -Notices $notices
    }

    $credentials = Get-DocSyncCredentials
    $secrets = Get-DocSyncSecretValues -Credentials $credentials
    $timeout = $config.TimeoutSeconds

    $results = @{}
    $githubHeaders = New-DocSyncAuthHeaders -Source GitHub -Credentials $credentials
    $atlassianHeaders = New-DocSyncAuthHeaders -Source Atlassian -Credentials $credentials

    $results['github'] = if ($null -eq $githubHeaders) {
        New-DocSyncSourceResult -Ok $false -Category 'AUTH_CREDENTIAL_MISSING' -Title 'GitHub Repository' -Body $null
    } else {
        Get-DocSyncGitHubSource -GitHubConfig $config.GitHub -Headers $githubHeaders -TimeoutSeconds $timeout -Transport $Transport
    }
    $results['jira'] = if ($null -eq $atlassianHeaders) {
        New-DocSyncSourceResult -Ok $false -Category 'AUTH_CREDENTIAL_MISSING' -Title 'Jira Issue' -Body $null
    } else {
        Get-DocSyncJiraSource -JiraConfig $config.Jira -Headers $atlassianHeaders -TimeoutSeconds $timeout -Transport $Transport
    }
    $results['confluence'] = if ($null -eq $atlassianHeaders) {
        New-DocSyncSourceResult -Ok $false -Category 'AUTH_CREDENTIAL_MISSING' -Title 'Confluence Page' -Body $null
    } else {
        Get-DocSyncConfluenceSource -ConfluenceConfig $config.Confluence -Headers $atlassianHeaders -TimeoutSeconds $timeout -Transport $Transport
    }

    $okCount = 0
    foreach ($name in @('github', 'jira', 'confluence')) {
        if ($results[$name].Ok) {
            $sources[$name] = @{ Status = 'OK'; Category = $null }
            $okCount++
        }
        else {
            $sources[$name] = @{ Status = 'FAILED'; Category = $results[$name].Category }
        }
    }

    $existing = Read-DocSyncExistingDocument -TargetPath $target
    if ($existing.Status -eq 'Invalid') { [void]$notices.Add('EXISTING_OUTPUT_UNRECOGNIZED') }

    if ($okCount -eq 0) {
        [void]$notices.Add('EXISTING_OUTPUT_PRESERVED')
        return New-DocSyncRunResult -ExitCode 4 -Sources $sources -OutputWritten $false -Notices $notices -Secrets $secrets
    }

    $bodies = @{}
    foreach ($name in @('github', 'jira', 'confluence')) {
        if ($results[$name].Ok) {
            $bodies[$name] = $results[$name].Body
        }
        elseif ($existing.Status -eq 'Valid') {
            $bodies[$name] = $existing.Bodies[$name]
        }
        else {
            $bodies[$name] = 'Source unavailable'
        }
    }

    $document = Remove-DocSyncSecrets -Text (New-DocSyncDocument -Bodies $bodies) -SecretValues $secrets
    $write = Write-DocSyncDocument -TargetPath $target -Content $document -ExistingStatus $existing.Status
    foreach ($notice in $write.Notices) { [void]$notices.Add($notice) }

    if ($null -ne $write.Error) {
        return New-DocSyncRunResult -ExitCode 1 -Sources $sources -OutputWritten $false -Notices $notices -Secrets $secrets
    }

    $exitCode = if ($okCount -eq 3) { 0 } else { 3 }
    return New-DocSyncRunResult -ExitCode $exitCode -Sources $sources -OutputWritten $write.Written -Notices $notices -Secrets $secrets
}

function New-DocSyncRunResult {
    param(
        [int]$ExitCode,
        [System.Collections.Specialized.OrderedDictionary]$Sources,
        [bool]$OutputWritten,
        [System.Collections.ArrayList]$Notices,
        [string[]]$Secrets = @()
    )

    $safeNotices = @($Notices | ForEach-Object { Remove-DocSyncSecrets -Text ([string]$_) -SecretValues $Secrets })
    $summary = New-DocSyncSummary -Sources $Sources -OutputWritten $OutputWritten -ExitCode $ExitCode
    return [pscustomobject]@{
        ExitCode = $ExitCode
        Summary  = (Remove-DocSyncSecrets -Text $summary -SecretValues $Secrets)
        Notices  = $safeNotices
    }
}
