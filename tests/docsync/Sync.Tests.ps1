BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')

    $script:TestGitHubToken = 'ghp_TESTTOKEN_0001'
    $script:TestAtlassianUser = 'tester@example.com'
    $script:TestAtlassianToken = 'ATATT_TEST_0001'

    function New-JsonResponse {
        param($Object)
        return [pscustomobject]@{ StatusCode = 200; Content = (ConvertTo-Json -InputObject $Object -Depth 6); TransportCategory = $null }
    }

    function New-StatusResponse {
        param([int]$Code)
        return [pscustomobject]@{ StatusCode = $Code; Content = ''; TransportCategory = $null }
    }

    function New-TestProject {
        $root = New-DocSyncTempRoot
        New-Item -ItemType Directory -Path (Join-Path $root 'output') -Force | Out-Null
        $config = @'
{
  "github": { "owner": "SrishtiDubey3", "repo": "GithubCopilotCapstone" },
  "jira": { "baseUrl": "https://example.atlassian.net", "issueKey": "KAN-4" },
  "confluence": { "baseUrl": "https://example.atlassian.net", "pageId": "655361" },
  "output": { "path": "output/project-documentation.md" },
  "http": { "timeoutSeconds": 30 }
}
'@
        $configPath = Join-Path $root 'docsync.config.json'
        [System.IO.File]::WriteAllText($configPath, $config, (New-Object System.Text.UTF8Encoding($false)))
        return [pscustomobject]@{ Root = $root; ConfigPath = $configPath; Output = (Join-Path $root 'output\project-documentation.md') }
    }

    function New-HappyResponses {
        $jiraText = Read-DocSyncFixture -RelativePath 'jira\kan-4-jf1-markdown.txt'
        $readmeB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('# Demo readme'))
        return @{
            '/repos/SrishtiDubey3/GithubCopilotCapstone/readme' = New-JsonResponse @{ content = $readmeB64; encoding = 'base64' }
            '/repos/SrishtiDubey3/GithubCopilotCapstone' = New-JsonResponse @{ description = 'Demo repo'; default_branch = 'main' }
            '/rest/api/2/issue/KAN-4' = New-JsonResponse @{ key = 'KAN-4'; fields = @{ summary = 'Sync task'; status = @{ name = 'To Do' }; description = $jiraText } }
            '/wiki/api/v2/pages/655361' = New-JsonResponse @{ id = '655361'; title = 'Project Page'; body = @{ storage = @{ value = '<p>Hello from Confluence</p>' } } }
        }
    }

    function Invoke-TestRun {
        param($Project, [hashtable]$Responses)
        $counter = @{}
        $transport = New-DocSyncFakeTransport -Responses $Responses -Counter $counter
        $result = Invoke-DocSyncRun -ConfigPath $Project.ConfigPath -RootDirectory $Project.Root -Transport $transport
        return [pscustomobject]@{ Result = $result; Counter = $counter }
    }

    function Get-SummaryObject {
        param($Result)
        return ConvertFrom-Json -InputObject $Result.Summary
    }

    $script:SavedEnv = @{}
    foreach ($name in @('DOCSYNC_GITHUB_TOKEN', 'DOCSYNC_ATLASSIAN_USER', 'DOCSYNC_ATLASSIAN_API_TOKEN')) {
        $script:SavedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $env:DOCSYNC_GITHUB_TOKEN = $script:TestGitHubToken
    $env:DOCSYNC_ATLASSIAN_USER = $script:TestAtlassianUser
    $env:DOCSYNC_ATLASSIAN_API_TOKEN = $script:TestAtlassianToken
}

AfterAll {
    foreach ($name in $script:SavedEnv.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:SavedEnv[$name], 'Process')
    }
}

Describe 'Write-DocSyncDocument backup handling' {
    It 'fails without overwriting anything when the timestamped backup name already exists' {
        $project = New-TestProject
        [IO.File]::WriteAllText($project.Output, 'hand-written notes', (New-Object System.Text.UTF8Encoding($false)))
        $collide = $project.Output + '.FIXEDSTAMP.docsync-backup'
        [IO.File]::WriteAllText($collide, 'earlier backup', (New-Object System.Text.UTF8Encoding($false)))
        $result = Write-DocSyncDocument -TargetPath $project.Output -Content '# Project Documentation' -ExistingStatus 'Invalid' -BackupStamp 'FIXEDSTAMP'
        $result.Written | Should -BeFalse
        $result.Error | Should -Be 'INTERNAL_ERROR'
        [IO.File]::ReadAllText($collide) | Should -Be 'earlier backup'
        [IO.File]::ReadAllText($project.Output) | Should -Be 'hand-written notes'
        Test-Path -LiteralPath ($project.Output + '.docsync-tmp') | Should -BeFalse
    }
}

Describe 'Source content in the generated document (AC-009, AC-010, AC-014)' {
    BeforeAll {
        $script:ContentProject = New-TestProject
        $script:ContentRun = Invoke-TestRun -Project $script:ContentProject -Responses (New-HappyResponses)
        $script:ContentText = [IO.File]::ReadAllText($script:ContentProject.Output)
    }

    It 'includes the GitHub repository, description, default branch and README (AC-009)' {
        $script:ContentText | Should -Match '(?m)^Repository: SrishtiDubey3/GithubCopilotCapstone$'
        $script:ContentText | Should -Match '(?m)^Description: Demo repo$'
        $script:ContentText | Should -Match '(?m)^Default branch: main$'
        $script:ContentText | Should -Match '# Demo readme'
    }

    It 'includes the Confluence page title and documentation content (AC-010)' {
        $script:ContentText | Should -Match '(?m)^Page: Project Page$'
        $script:ContentText | Should -Match 'Hello from Confluence'
    }

    It 'includes the Jira key, summary, status, description and acceptance criteria (AC-014)' {
        $script:ContentText | Should -Match '(?m)^Issue: KAN-4$'
        $script:ContentText | Should -Match '(?m)^Summary: Sync task$'
        $script:ContentText | Should -Match '(?m)^Status: To Do$'
        $script:ContentText | Should -Match '### Description'
        $criteriaSection = [regex]::Match($script:ContentText, '(?s)### Acceptance criteria\r?\n(.*?)\r?\n### Description').Groups[1].Value
        @([regex]::Matches($criteriaSection, '(?m)^- AC-\d{3}: ')).Count | Should -Be 15
        $criteriaSection | Should -Match '(?m)^- AC-001: '
        $criteriaSection | Should -Match '(?m)^- AC-015: '
    }
}

Describe 'Source failure outcomes reach the summary (401, 403, timeout)' {
    It 'reports HTTP 403 from Jira as AUTH_FAILED and keeps the run going' {
        $project = New-TestProject
        $responses = New-HappyResponses
        $responses['/rest/api/2/issue/KAN-4'] = New-StatusResponse -Code 403
        $run = Invoke-TestRun -Project $project -Responses $responses
        $run.Result.ExitCode | Should -Be 3
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.jira.category | Should -Be 'AUTH_FAILED'
        $summary.sources.github.status | Should -Be 'OK'
    }

    It 'reports a Confluence transport timeout as TIMEOUT and keeps the other sources' {
        $project = New-TestProject
        $responses = New-HappyResponses
        $responses['/wiki/api/v2/pages/655361'] = [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'TIMEOUT' }
        $run = Invoke-TestRun -Project $project -Responses $responses
        $run.Result.ExitCode | Should -Be 3
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.confluence.category | Should -Be 'TIMEOUT'
        $summary.sources.jira.status | Should -Be 'OK'
    }
}

Describe 'Invoke-DocSyncRun synchronization scenarios' {
    It 'writes the full document and exits 0 when all sources succeed' {
        $project = New-TestProject
        $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $run.Result.ExitCode | Should -Be 0
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.github.status | Should -Be 'OK'
        $summary.sources.jira.status | Should -Be 'OK'
        $summary.sources.confluence.status | Should -Be 'OK'
        $summary.outputWritten | Should -BeTrue
        $text = [IO.File]::ReadAllText($project.Output)
        $text | Should -Match '# Project Documentation'
        $text | Should -Match 'Hello from Confluence'
        $text | Should -Match '# Demo readme'
    }

    It 'creates a missing output directory and writes the document (exit 0)' {
        $project = New-TestProject
        Remove-Item -LiteralPath (Join-Path $project.Root 'output') -Recurse -Force
        $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $run.Result.ExitCode | Should -Be 0
        (Get-SummaryObject -Result $run.Result).outputWritten | Should -BeTrue
        [IO.File]::ReadAllText($project.Output) | Should -Match 'Hello from Confluence'
    }

    It 'does not rewrite unchanged content on a repeated run' {
        $project = New-TestProject
        $null = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $second = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $second.Result.ExitCode | Should -Be 0
        (Get-SummaryObject -Result $second.Result).outputWritten | Should -BeFalse
    }

    It 'rewrites the document when source content changes' {
        $project = New-TestProject
        $null = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $changed = New-HappyResponses
        $changed['/wiki/api/v2/pages/655361'] = New-JsonResponse @{ id = '655361'; title = 'Project Page'; body = @{ storage = @{ value = '<p>Changed text</p>' } } }
        $second = Invoke-TestRun -Project $project -Responses $changed
        (Get-SummaryObject -Result $second.Result).outputWritten | Should -BeTrue
        [IO.File]::ReadAllText($project.Output) | Should -Match 'Changed text'
    }

    It 'exits 3 and keeps the previous Jira body when Jira returns Not Found' {
        $project = New-TestProject
        $null = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $previous = [IO.File]::ReadAllText($project.Output)
        $partial = New-HappyResponses
        $partial['/rest/api/2/issue/KAN-4'] = New-StatusResponse -Code 404
        $run = Invoke-TestRun -Project $project -Responses $partial
        $run.Result.ExitCode | Should -Be 3
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.jira.status | Should -Be 'FAILED'
        $summary.sources.jira.category | Should -Be 'NOT_FOUND'
        $summary.sources.github.status | Should -Be 'OK'
        [IO.File]::ReadAllText($project.Output) | Should -Be $previous
    }

    It 'updates the successful source and keeps the previous content of a failed source (AC-012)' {
        $project = New-TestProject
        $null = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $mixed = New-HappyResponses
        $mixed['/repos/SrishtiDubey3/GithubCopilotCapstone'] = New-JsonResponse @{ description = 'Changed repo description'; default_branch = 'main' }
        $mixed['/rest/api/2/issue/KAN-4'] = New-StatusResponse -Code 500
        $run = Invoke-TestRun -Project $project -Responses $mixed
        $run.Result.ExitCode | Should -Be 3
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.github.status | Should -Be 'OK'
        $summary.sources.jira.status | Should -Be 'FAILED'
        $summary.sources.jira.category | Should -Be 'API_ERROR'
        $text = [IO.File]::ReadAllText($project.Output)
        $text | Should -Match 'Changed repo description'
        $text | Should -Match 'Summary: Sync task'
        $text | Should -Match 'Hello from Confluence'
    }

    It 'uses Source unavailable for a failed source when no valid existing document exists' {
        $project = New-TestProject
        $partial = New-HappyResponses
        $partial['/wiki/api/v2/pages/655361'] = New-StatusResponse -Code 401
        $run = Invoke-TestRun -Project $project -Responses $partial
        $run.Result.ExitCode | Should -Be 3
        (Get-SummaryObject -Result $run.Result).sources.confluence.category | Should -Be 'AUTH_FAILED'
        [IO.File]::ReadAllText($project.Output) | Should -Match 'Source unavailable'
    }

    It 'exits 4 and leaves an existing document untouched when every source fails' {
        $project = New-TestProject
        $null = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $previous = [IO.File]::ReadAllText($project.Output)
        $allFail = @{
            '/repos/' = New-StatusResponse -Code 500
            '/rest/api/2/issue/' = New-StatusResponse -Code 500
            '/wiki/api/v2/pages/' = New-StatusResponse -Code 500
        }
        $run = Invoke-TestRun -Project $project -Responses $allFail
        $run.Result.ExitCode | Should -Be 4
        (Get-SummaryObject -Result $run.Result).outputWritten | Should -BeFalse
        [IO.File]::ReadAllText($project.Output) | Should -Be $previous
    }

    It 'exits 4 without creating a document when every source fails on a first run' {
        $project = New-TestProject
        $run = Invoke-TestRun -Project $project -Responses @{}
        $run.Result.ExitCode | Should -Be 4
        Test-Path -LiteralPath $project.Output | Should -BeFalse
    }

    It 'reports AUTH_CREDENTIAL_MISSING without a GitHub network call when the token is absent' {
        $project = New-TestProject
        $saved = $env:DOCSYNC_GITHUB_TOKEN
        try {
            $env:DOCSYNC_GITHUB_TOKEN = ''
            $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        }
        finally {
            $env:DOCSYNC_GITHUB_TOKEN = $saved
        }
        $run.Result.ExitCode | Should -Be 3
        $summary = Get-SummaryObject -Result $run.Result
        $summary.sources.github.category | Should -Be 'AUTH_CREDENTIAL_MISSING'
        $summary.sources.jira.status | Should -Be 'OK'
        @($run.Counter['Urls'] | Where-Object { $_ -like '*api.github.com*' }).Count | Should -Be 0
    }

    It 'does not surface a credential echoed in a failing response body (redaction)' {
        $project = New-TestProject
        $leaky = New-HappyResponses
        $leaky['/rest/api/2/issue/KAN-4'] = [pscustomobject]@{ StatusCode = 500; Content = "server echo $($script:TestGitHubToken)"; TransportCategory = $null }
        $run = Invoke-TestRun -Project $project -Responses $leaky
        $run.Result.ExitCode | Should -Be 3
        (ConvertTo-Json -InputObject $run.Result -Depth 8) | Should -Not -Match ([regex]::Escape($script:TestGitHubToken))
        if (Test-Path -LiteralPath $project.Output) {
            [IO.File]::ReadAllText($project.Output) | Should -Not -Match ([regex]::Escape($script:TestGitHubToken))
        }
    }

    It 'never writes credential values into the document, summary or notices' {
        $project = New-TestProject
        $responses = New-HappyResponses
        $leak = "<p>leak $($script:TestGitHubToken) $($script:TestAtlassianToken) $($script:TestAtlassianUser)</p>"
        $responses['/wiki/api/v2/pages/655361'] = New-JsonResponse @{ id = '655361'; title = 'Leak'; body = @{ storage = @{ value = $leak } } }
        $run = Invoke-TestRun -Project $project -Responses $responses
        $document = [IO.File]::ReadAllText($project.Output)
        $all = $document + $run.Result.Summary + ($run.Result.Notices -join "`n")
        $all | Should -Not -Match ([regex]::Escape($script:TestGitHubToken))
        $all | Should -Not -Match ([regex]::Escape($script:TestAtlassianToken))
        $all | Should -Not -Match ([regex]::Escape($script:TestAtlassianUser))
    }

    It 'exits 2 without any network call for an invalid configuration' {
        $project = New-TestProject
        $bad = Get-Content -LiteralPath $project.ConfigPath -Raw
        $bad = $bad.Replace('"KAN-4"', '"kan-4"')
        [IO.File]::WriteAllText($project.ConfigPath, $bad, (New-Object System.Text.UTF8Encoding($false)))
        $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $run.Result.ExitCode | Should -Be 2
        $run.Counter['Calls'] | Should -Be 0
        (Get-SummaryObject -Result $run.Result).sources.jira.status | Should -Be 'NOT_ATTEMPTED'
    }

    It 'does not block a run on a fixed-name backup file and leaves that file untouched' {
        $project = New-TestProject
        $backup = $project.Output + '.docsync-backup'
        [IO.File]::WriteAllText($backup, 'user data', (New-Object System.Text.UTF8Encoding($false)))
        $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $run.Result.ExitCode | Should -Be 0
        [IO.File]::ReadAllText($backup) | Should -Be 'user data'
    }

    It 'retains a timestamped backup of an unrecognized existing document after replacing it' {
        $project = New-TestProject
        [IO.File]::WriteAllText($project.Output, 'hand-written notes', (New-Object System.Text.UTF8Encoding($false)))
        $run = Invoke-TestRun -Project $project -Responses (New-HappyResponses)
        $run.Result.ExitCode | Should -Be 0
        $run.Result.Notices | Should -Contain 'EXISTING_OUTPUT_UNRECOGNIZED'
        $run.Result.Notices | Should -Contain 'EXISTING_OUTPUT_BACKED_UP'
        [IO.File]::ReadAllText($project.Output) | Should -Match '# Project Documentation'
        $backups = @(Get-ChildItem -LiteralPath (Split-Path -Parent $project.Output) -Filter 'project-documentation.md.*.docsync-backup')
        $backups.Count | Should -Be 1
        [IO.File]::ReadAllText($backups[0].FullName) | Should -Be 'hand-written notes'
    }

    It 'treats a README 404 with an empty root listing as optional and Not Available' {
        $project = New-TestProject
        $responses = New-HappyResponses
        $responses['/repos/SrishtiDubey3/GithubCopilotCapstone/readme'] = New-StatusResponse -Code 404
        $responses['/repos/SrishtiDubey3/GithubCopilotCapstone/contents'] = New-JsonResponse @(@{ name = 'src' })
        $run = Invoke-TestRun -Project $project -Responses $responses
        $run.Result.ExitCode | Should -Be 0
        (Get-SummaryObject -Result $run.Result).sources.github.status | Should -Be 'OK'
        [IO.File]::ReadAllText($project.Output) | Should -Match 'Not Available'
    }

    It 'fails GitHub with NOT_FOUND when a README 404 contradicts the root listing' {
        $project = New-TestProject
        $responses = New-HappyResponses
        $responses['/repos/SrishtiDubey3/GithubCopilotCapstone/readme'] = New-StatusResponse -Code 404
        $responses['/repos/SrishtiDubey3/GithubCopilotCapstone/contents'] = New-JsonResponse @(@{ name = 'README.md' })
        $run = Invoke-TestRun -Project $project -Responses $responses
        $run.Result.ExitCode | Should -Be 3
        (Get-SummaryObject -Result $run.Result).sources.github.category | Should -Be 'NOT_FOUND'
    }
}
