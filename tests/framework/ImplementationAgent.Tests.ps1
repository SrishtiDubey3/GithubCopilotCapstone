Set-StrictMode -Version Latest

# Implementation Agent tests. STRUCTURAL only: static checks of the agent file, the log template, and config.
# These prove the instructions exist and match the design contract. They do NOT prove the model follows them.
# Runtime task execution, protected-path behavior, and G4 review are deferred to end-to-end integration testing.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:ImpAgentPath = Join-Path $script:SdlcSourceRoot '.github\agents\implementation.agent.md'
$script:ImpText = Get-Content -LiteralPath $script:ImpAgentPath -Raw -Encoding UTF8
$script:ImpLogTemplate = Get-Content -LiteralPath (Join-Path $script:SdlcSourceRoot '.sdlc\templates\implementation-log.md') -Raw -Encoding UTF8
$script:ImpConfig = Get-Content -LiteralPath (Join-Path $script:SdlcSourceRoot '.sdlc\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json

Describe 'STRUCTURAL: implementation agent front matter and tools' {
    It 'has Copilot-target front matter with the verified name and target' {
        (($script:ImpText.StartsWith("---`n")) -or ($script:ImpText.StartsWith("---`r`n"))) | Should Be $true
        ($script:ImpText -match '(?m)^name: implementation\s*$') | Should Be $true
        ($script:ImpText -match '(?m)^target: github-copilot\s*$') | Should Be $true
    }

    It 'allows only the verified tool aliases read and edit' {
        $m = [regex]::Match($script:ImpText, '(?m)^tools:\s*\[(.*)\]\s*$')
        $m.Success | Should Be $true
        $tools = @($m.Groups[1].Value.Split(',') | ForEach-Object { $_.Trim().Trim("'").Trim('"') })
        (@($tools).Count) | Should Be 2
        (@($tools) -contains 'read') | Should Be $true
        (@($tools) -contains 'edit') | Should Be $true
    }

    It 'names no MCP, GitHub, Atlassian, or terminal tool identifier' {
        $forbidden = @('getJiraIssue', 'searchJiraIssuesUsingJql', 'getConfluenceContent', 'searchConfluence', 'get_me', 'pull_request_read', 'atlassian', 'github-mcp', 'run_in_terminal')
        foreach ($f in $forbidden) {
            ($script:ImpText.IndexOf($f, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) | Should Be $false
        }
    }

    It 'states it is reusable and independent of the capstone user story' {
        ($script:ImpText -match 'Reusable across runs') | Should Be $true
        ($script:ImpText -match 'Do not assume any capstone user story') | Should Be $true
    }
}

Describe 'STRUCTURAL: implementation input and prerequisite contracts' {
    It 'checks every prerequisite P1 through P7' {
        foreach ($p in @('P1 Initialized run', 'P2 Requirements', 'P3 Architecture', 'P4 Design review', 'P5 Implementation plan', 'P6 Stale or inconsistent state', 'P7 Task readiness')) {
            $script:ImpText.Contains($p) | Should Be $true
        }
    }

    It 'requires the G3 approval and PASS verdict binding for the implementation plan' {
        ($script:ImpText -match 'active G3 entry') | Should Be $true
        ($script:ImpText -match 'PASS verdict bound to the current architecture hash') | Should Be $true
    }

    It 'refuses on any prerequisite failure and forbids stamping' {
        ($script:ImpText -match 'refuse, and make no writes') | Should Be $true
        ($script:ImpText -match 'Do not run `validate\.ps1 -Apply`') | Should Be $true
        ($script:ImpText -match 'scripts\\sdlc\\validate\.ps1 -RunId') | Should Be $true
    }
}

Describe 'STRUCTURAL: implementation execution and task dependency order' {
    It 'executes one task per invocation' {
        ($script:ImpText -match 'one task per invocation') | Should Be $true
        ($script:ImpText -match 'Do not start the next task') | Should Be $true
    }

    It 'requires dependency order and DONE dependencies before a task starts' {
        ($script:ImpText -match 'dependency order') | Should Be $true
        ($script:ImpText -match 'its listed dependencies are DONE') | Should Be $true
    }
}

Describe 'STRUCTURAL: human authorization boundaries' {
    It 'stops at the per-task G4 checkpoint and never approves' {
        ($script:ImpText -match 'Request G4 review from the human') | Should Be $true
        ($script:ImpText -match 'Never approve any artifact or gate') | Should Be $true
    }

    It 'forbids running or typing answers for approve.ps1 and invoking the next agent' {
        ($script:ImpText -match 'never run or suggest typed answers for `approve\.ps1`') | Should Be $true
        ($script:ImpText -match 'Never invoke the Code Review Agent') | Should Be $true
    }

    It 'forbids staging, committing, pushing, and branch switching' {
        ($script:ImpText -match 'Never stage, commit, push, or switch branches') | Should Be $true
    }

    It 'records G4 as PENDING in the log template and states the agent cannot record approval' {
        ($script:ImpLogTemplate -match '\| G4 \| Per-task log acceptance \| PENDING \|') | Should Be $true
        ($script:ImpLogTemplate -match 'Agents must not record approval here') | Should Be $true
    }
}

Describe 'STRUCTURAL: protected path restrictions' {
    It 'lists the protected framework, ledger, and run-state paths as never-write' {
        foreach ($p in @('.sdlc/runs/**', 'approvals.json', 'run-state.json', 'scripts/**', '.sdlc/schemas/**', '.sdlc/templates/**', '.sdlc/config.json', '.github/agents/**', '.mcp.json', '.vscode/**', '.gitignore', 'docs/agent-framework-design.md')) {
            $script:ImpText.Contains($p) | Should Be $true
        }
    }

    It 'restricts writes to the run log and configured allowed paths' {
        ($script:ImpText -match 'implementation-log\.md`, and \(b\)') | Should Be $true
        ($script:ImpText -match 'paths\.implementationAllowed') | Should Be $true
    }

    It 'configures no implementation paths by default, so every source write is refused' {
        @($script:ImpConfig.paths.implementationAllowed).Count | Should Be 0
        ($script:ImpText -match 'If `paths\.implementationAllowed` is empty, refuse every source write') | Should Be $true
    }
}

Describe 'STRUCTURAL: requirement and test traceability' {
    It 'maps work to FR, NFR, AC, and TC identifiers' {
        foreach ($id in @('FR', 'NFR', 'AC', 'TC-###')) {
            $script:ImpText.Contains($id) | Should Be $true
        }
    }

    It 'requires planned unit, integration, negative, and security tests' {
        ($script:ImpText -match 'planned unit, integration, and negative-scenario tests') | Should Be $true
        ($script:ImpText -match 'security requirements') | Should Be $true
    }
}

Describe 'STRUCTURAL: implementation log compatibility' {
    It 'writes to implementation-log.md and uses the template task fields' {
        ($script:ImpText -match 'implementation-log\.md') | Should Be $true
        foreach ($field in @('Task status', 'Snapshot base', 'Files changed', 'Planned tests run', 'Commands run', 'Sanitized result')) {
            $script:ImpLogTemplate.Contains($field) | Should Be $true
        }
        ($script:ImpText -match 'task ID, status') | Should Be $true
    }

    It 'uses the template DONE and BLOCKED task statuses' {
        ($script:ImpLogTemplate -match 'DONE / BLOCKED') | Should Be $true
        ($script:ImpText -match 'DONE` or `BLOCKED') | Should Be $true
    }
}

Describe 'STRUCTURAL: honest test execution reporting' {
    It 'marks unexecuted tests NOT RUN and forbids claiming PASS without evidence' {
        ($script:ImpText -match 'NOT RUN') | Should Be $true
        ($script:ImpText -match 'Never write PASS for a test that was not executed') | Should Be $true
    }

    It 'treats any FAIL or NOT RUN planned test as not DONE' {
        ($script:ImpText -match 'A task is `DONE` only when every planned test for it is PASS') | Should Be $true
        ($script:ImpLogTemplate -match 'A task is not DONE while any planned test for it fails') | Should Be $true
    }
}
