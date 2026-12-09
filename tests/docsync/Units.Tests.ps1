BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')

    function Get-AcItems {
        param([string]$Text)
        return @(Get-DocSyncJiraAcceptanceCriteria -DescriptionText $Text)
    }

    function Write-TestConfig {
        param([hashtable]$Overrides = @{})
        $base = [ordered]@{
            github     = [ordered]@{ owner = 'SrishtiDubey3'; repo = 'GithubCopilotCapstone' }
            jira       = [ordered]@{ baseUrl = 'https://example.atlassian.net'; issueKey = 'KAN-4' }
            confluence = [ordered]@{ baseUrl = 'https://example.atlassian.net'; pageId = '655361' }
            output     = [ordered]@{ path = 'output/project-documentation.md' }
        }
        foreach ($key in $Overrides.Keys) { $base[$key] = $Overrides[$key] }
        [IO.File]::WriteAllText($script:CfgPath, (ConvertTo-Json -InputObject $base -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    }
}

Describe 'Jira acceptance-criteria extraction (DR-058, JF-1 and JF-2)' {
    It 'extracts AC-001 to AC-015 in source order from the Markdown-style description (JF-1)' {
        $text = ConvertTo-DocSyncText -Source (Read-DocSyncFixture -RelativePath 'jira\kan-4-jf1-markdown.txt')
        $items = Get-AcItems -Text $text
        $items.Count | Should -Be 15
        for ($i = 0; $i -lt 15; $i++) {
            $items[$i] | Should -Match ('^AC-{0:D3}:' -f ($i + 1))
        }
    }

    It 'extracts AC-001 to AC-015 in source order from the Jira wiki description (JF-2)' {
        $text = ConvertTo-DocSyncText -Source (Read-DocSyncFixture -RelativePath 'jira\kan-4-jf2-wiki.txt')
        $items = Get-AcItems -Text $text
        $items.Count | Should -Be 15
        for ($i = 0; $i -lt 15; $i++) {
            $items[$i] | Should -Match ('^AC-{0:D3}:' -f ($i + 1))
        }
    }

    It 'excludes product-owner clarifications and functional or non-functional requirement prose' {
        $text = ConvertTo-DocSyncText -Source (Read-DocSyncFixture -RelativePath 'jira\kan-4-jf1-markdown.txt')
        $items = Get-AcItems -Text $text
        $joined = $items -join "`n"
        $joined | Should -Not -Match 'Q-\d{3}'
        foreach ($item in $items) {
            $item | Should -Not -Match '^(N?FR-\d|Q-\d|Product owner)'
        }
    }

    It 'returns no items when the description has no acceptance-criteria heading' {
        $items = Get-AcItems -Text "Plain description with no criteria.`n`n- A bullet that is not under a heading"
        $items.Count | Should -Be 0
    }

    It 'returns null for an empty dedicated acceptance-criteria field so the heading rule applies' {
        Get-DocSyncJiraFieldAcceptanceCriteria -Value '   ' | Should -BeNull
    }

    It 'rejects a non-string dedicated acceptance-criteria field as an unusable value' {
        { Get-DocSyncJiraFieldAcceptanceCriteria -Value @{ type = 'adf' } } | Should -Throw
    }
}

Describe 'Confluence and GitHub source normalization' {
    It 'renders an empty Confluence body as Not Available' {
        $body = Format-DocSyncBody -Body ''
        $body | Should -Be 'Not Available'
    }

    It 'treats a decodable README with whitespace-only content as Not Available' {
        $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('   '))
        $decoded = ConvertFrom-DocSyncReadmeContent -Encoded $encoded
        $decoded.Trim() | Should -Be ''
    }

    It 'returns null for README content that is not valid base64' {
        ConvertFrom-DocSyncReadmeContent -Encoded '%%%not-base64%%%' | Should -BeNull
    }
}

Describe 'Credential protection (DR-075)' {
    It 'redacts the user, token, raw pair, encoded pair and Authorization values' {
        $user = 'tester@example.com'
        $token = 'ATATT_TEST_0001'
        $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($user):$($token)"))
        $secrets = @(Get-DocSyncSecretValues -Credentials @{ AtlassianUser = $user; AtlassianApiToken = $token })
        $text = "user=$user token=$token pair=$($user):$($token) encoded=$encoded Authorization: Basic $encoded"
        $clean = Remove-DocSyncSecrets -Text $text -SecretValues $secrets
        $clean | Should -Not -Match ([regex]::Escape($user))
        $clean | Should -Not -Match ([regex]::Escape($token))
        $clean | Should -Not -Match ([regex]::Escape($encoded))
    }

    It 'preserves ordinary prose containing Basic or Bearer' {
        $text = 'Basic usage and Bearer token guide. Basic setup is simple.'
        Remove-DocSyncSecrets -Text $text -SecretValues @() | Should -Be $text
    }

    It 'redacts credential-shaped Bearer and Basic values without literal knowledge' {
        $bearer = 'ghp_0123456789abcdefghijKLMNOP'
        $basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('someone@example.com:ATATT0123456789abcdef'))
        $clean = Remove-DocSyncSecrets -Text "Authorization header uses Bearer $bearer and Basic $basic" -SecretValues @()
        $clean | Should -Not -Match ([regex]::Escape($bearer))
        $clean | Should -Not -Match ([regex]::Escape($basic))
        $clean | Should -Match 'Bearer \[REDACTED\]'
        $clean | Should -Match 'Basic \[REDACTED\]'
    }
}

Describe 'HTTP status and transport mapping (401, 403, 404, timeout)' {
    It 'maps HTTP 401 to AUTH_FAILED' {
        $r = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 401; Content = ''; TransportCategory = $null } }
        $r.Ok | Should -BeFalse
        $r.Category | Should -Be 'AUTH_FAILED'
        $r.StatusCode | Should -Be 401
    }

    It 'maps HTTP 403 to AUTH_FAILED' {
        $r = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 403; Content = ''; TransportCategory = $null } }
        $r.Category | Should -Be 'AUTH_FAILED'
        $r.StatusCode | Should -Be 403
    }

    It 'maps HTTP 404 to NOT_FOUND' {
        $r = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 404; Content = ''; TransportCategory = $null } }
        $r.Category | Should -Be 'NOT_FOUND'
    }

    It 'maps a transport timeout to TIMEOUT with no status code' {
        $r = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'TIMEOUT' } }
        $r.Ok | Should -BeFalse
        $r.Category | Should -Be 'TIMEOUT'
        $r.StatusCode | Should -Be 0
    }

    It 'maps other HTTP errors to API_ERROR and a network failure to NETWORK_ERROR' {
        $server = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 500; Content = ''; TransportCategory = $null } }
        $server.Category | Should -Be 'API_ERROR'
        $network = Invoke-DocSyncRequest -Uri 'https://x/a' -Transport { param($u, $h, $t) [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'NETWORK_ERROR' } }
        $network.Category | Should -Be 'NETWORK_ERROR'
    }

    It 'passes the configured timeout to the transport' {
        $seen = @{}
        $null = Invoke-DocSyncRequest -Uri 'https://x/a' -TimeoutSeconds 7 -Transport { param($u, $h, $t) $seen['t'] = $t; [pscustomobject]@{ StatusCode = 200; Content = '{}'; TransportCategory = $null } }
        $seen['t'] | Should -Be 7
    }

    It 'decodes UTF-8 response bodies even when Windows PowerShell mislabels the charset (em dash)' {
        $body = [Text.Encoding]::UTF8.GetBytes('{"title":"DocSync ' + [char]0x2014 + ' Project"}')
        $stream = New-Object System.IO.MemoryStream(, $body)
        $response = [pscustomobject]@{ RawContentStream = $stream; Content = [Text.Encoding]::GetEncoding('iso-8859-1').GetString($body) }
        ConvertTo-DocSyncResponseText -Response $response | Should -Be ('{"title":"DocSync ' + [char]0x2014 + ' Project"}')
    }

    It 'strips a leading UTF-8 byte order mark so the body still parses as JSON' {
        $body = [byte[]](0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes('{"ok":true}')
        $stream = New-Object System.IO.MemoryStream(, $body)
        $response = [pscustomobject]@{ RawContentStream = $stream; Content = $null }
        (ConvertTo-DocSyncResponseText -Response $response | ConvertFrom-Json).ok | Should -BeTrue
    }
}

Describe 'Configuration validation (REFUSED exit paths)' {
    BeforeEach {
        $script:CfgRoot = New-DocSyncTempRoot
        $script:CfgPath = Join-Path $script:CfgRoot 'docsync.config.json'
    }

    It 'loads a valid configuration' {
        Write-TestConfig
        $config = Read-DocSyncConfig -Path $script:CfgPath
        $config.Jira.IssueKey | Should -Be 'KAN-4'
        $config.Output.Path | Should -Be 'output/project-documentation.md'
    }

    It 'defaults the HTTP timeout to 30 seconds when it is omitted (AC-013)' {
        Write-TestConfig
        (Read-DocSyncConfig -Path $script:CfgPath).TimeoutSeconds | Should -Be 30
    }

    It 'refuses a configuration that omits a mandatory source identifier (AC-013)' {
        Write-TestConfig -Overrides @{ confluence = [ordered]@{ baseUrl = 'https://example.atlassian.net' } }
        { Read-DocSyncConfig -Path $script:CfgPath } | Should -Throw '*REFUSED*'
    }

    It 'refuses a credential-like key inside the configuration file' {
        Write-TestConfig -Overrides @{ apiToken = 'x' }
        { Read-DocSyncConfig -Path $script:CfgPath } | Should -Throw '*REFUSED*'
    }

    It 'refuses a Jira issue key that is not in the approved format' {
        Write-TestConfig -Overrides @{ jira = [ordered]@{ baseUrl = 'https://example.atlassian.net'; issueKey = 'KAN-4/../x' } }
        { Read-DocSyncConfig -Path $script:CfgPath } | Should -Throw '*REFUSED*'
    }

    It 'refuses a Confluence page ID that contains path characters' {
        Write-TestConfig -Overrides @{ confluence = [ordered]@{ baseUrl = 'https://example.atlassian.net'; pageId = '../655361' } }
        { Read-DocSyncConfig -Path $script:CfgPath } | Should -Throw '*REFUSED*'
    }

    It 'refuses a base URL that carries a path' {
        Write-TestConfig -Overrides @{ jira = [ordered]@{ baseUrl = 'https://example.atlassian.net/wiki'; issueKey = 'KAN-4' } }
        { Read-DocSyncConfig -Path $script:CfgPath } | Should -Throw '*REFUSED*'
    }

    It 'refuses an output path other than output\project-documentation.md' {
        $root = New-DocSyncTempRoot
        { Resolve-DocSyncOutputPath -RootDirectory $root -OutputPath 'output/other.md' } | Should -Throw '*REFUSED*'
        { Resolve-DocSyncOutputPath -RootDirectory $root -OutputPath 'C:\Windows\project-documentation.md' } | Should -Throw '*REFUSED*'
    }
}
