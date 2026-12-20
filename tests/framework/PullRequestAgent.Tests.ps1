Set-StrictMode -Version Latest

# Pull Request Agent tests. Three layers, labeled in each Describe:
# - STRUCTURAL: static checks of the agent file and template against the design contract. They prove instructions exist, not that the model follows them.
# - SCRIPT-LEVEL: refusal paths of check-entry.ps1 and approve.ps1 (G6, G8) in a disposable repository, on a requirements-only run.
# The actual agent runtime and the human-interactive G8 positive path are deferred to Phase 3 integration testing, not claimed as passed.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:PrAgentPath = Join-Path $script:SdlcSourceRoot '.github\agents\pull-request.agent.md'
$script:PrText = Get-Content -LiteralPath $script:PrAgentPath -Raw -Encoding UTF8
$script:PrTemplate = Get-Content -LiteralPath (Join-Path $script:SdlcSourceRoot '.sdlc\templates\pr-description.md') -Raw -Encoding UTF8

Describe 'STRUCTURAL: pull request agent front matter and tools' {
    It 'has Copilot-target front matter with the verified name and target' {
        (($script:PrText.StartsWith("---`n")) -or ($script:PrText.StartsWith("---`r`n"))) | Should Be $true
        ($script:PrText -match '(?m)^name: pull-request\s*$') | Should Be $true
        ($script:PrText -match '(?m)^target: github-copilot\s*$') | Should Be $true
    }

    It 'allows only the read and edit tool aliases' {
        $m = [regex]::Match($script:PrText, '(?m)^tools:\s*\[(.*)\]\s*$')
        $m.Success | Should Be $true
        $tools = @([regex]::Matches($m.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        (@($tools).Count) | Should Be 2
        (@($tools) -contains 'read') | Should Be $true
        (@($tools) -contains 'edit') | Should Be $true
    }

    It 'names no terminal, MCP, GitHub, or Atlassian tool identifier' {
        ($script:PrText -match '(?i)github-mcp-server|mcp_[a-z]+|run_in_terminal|execute_command|`(atlassian|github)[-_][a-z_]+`') | Should Be $false
    }
}

Describe 'STRUCTURAL: pull request agent prerequisites P1 through P9' {
    It 'checks every design-defined prerequisite P1 through P9' {
        foreach ($id in 1..9) {
            ($script:PrText -match ('\*\*P' + $id + ' ')) | Should Be $true
        }
    }

    It 'requires the trusted pull-request stage entry and refuses to self-enter the stage' {
        ($script:PrText -match 'check-entry\.ps1 -Stage pull-request -Enter') | Should Be $true
    }

    It 'requires a current verification PASS with an active G7 and a current G6 when generated tests exist' {
        ($script:PrText -match 'human-recorded PASS') | Should Be $true
        ($script:PrText -match 'active G7') | Should Be $true
        ($script:PrText -match 'If none are listed, G6 does not apply') | Should Be $true
    }

    It 'refuses and writes nothing when any prerequisite fails' {
        ($script:PrText -match 'If any prerequisite fails, write nothing') | Should Be $true
    }
}

Describe 'STRUCTURAL: pull request agent artifact contract and evidence rules' {
    It 'consumes the required upstream artifacts' {
        foreach ($name in @('requirements.md', 'architecture.md', 'impl-plan.md', 'implementation-log.md', 'code-review.md', 'verification-report.md')) {
            ($script:PrText -match [regex]::Escape($name)) | Should Be $true
        }
    }

    It 'maps acceptance criteria to test cases, tasks, and evidence for traceability' {
        ($script:PrText -match 'AC-###') | Should Be $true
        ($script:PrText -match 'TC IDs, task IDs, evidence reference') | Should Be $true
    }

    It 'distinguishes executed results from NOT RUN and NOT VERIFIED and never presents unexecuted tests as passed' {
        ($script:PrText -match 'NOT RUN') | Should Be $true
        ($script:PrText -match 'NOT VERIFIED') | Should Be $true
        ($script:PrText -match 'Never present an unexecuted or static-only test as passed') | Should Be $true
    }

    It 'never fabricates commit SHAs, branch names, PR URLs, or results and writes NOT RECORDED instead' {
        ($script:PrText -match 'Never fabricate commit SHAs, branch names, PR URLs') | Should Be $true
        ($script:PrText -match 'write `NOT RECORDED`') | Should Be $true
    }

    It 'requires the PR text to state the GitHub Copilot development method and agent flow' {
        ($script:PrText -match 'Development method') | Should Be $true
        ($script:PrText -match 'Never claim an agent that produced no artifact') | Should Be $true
        ($script:PrTemplate -match '(?m)^### Development method\s*$') | Should Be $true
        ($script:PrTemplate -match 'GitHub Copilot') | Should Be $true
    }

    It 'takes Git evidence only from human-supplied files and never runs Git itself' {
        ($script:PrText -match 'Do not run Git yourself') | Should Be $true
    }

    It 'points to the pr-description template and its sections 1 through 9 exist in that template' {
        ($script:PrText -match '\.sdlc/templates/pr-description\.md') | Should Be $true
        foreach ($n in 1..9) {
            ($script:PrTemplate -match ('(?m)^## ' + $n + '\. ')) | Should Be $true
        }
    }
}

Describe 'STRUCTURAL: pull request agent write restrictions and approval boundaries' {
    It 'restricts writes to the pr-description draft and design-authorized history' {
        ($script:PrText -match 'Write only to `\.sdlc/runs/<run-id>/pr-description\.md`') | Should Be $true
        ($script:PrText -match 'Never edit `approvals\.json`, trusted run-state fields') | Should Be $true
    }

    It 'forbids staging, committing, pushing, merging, and creating external pull requests' {
        ($script:PrText -match 'Never stage, commit, push, merge') | Should Be $true
        ($script:PrText -match 'create an external pull request') | Should Be $true
    }

    It 'stops at the G8 checkpoint and never records approval in section 9' {
        ($script:PrText -match 'Do not approve G8') | Should Be $true
        ($script:PrText -match 'Section 9: every status remains `PENDING`') | Should Be $true
    }

    It 'states that G9 through G11 are separate and not performed by this agent' {
        ($script:PrText -match 'G9 \(scripted commit\), G10 \(push\), and G11 \(PR creation\) are separate') | Should Be $true
    }

    It 'treats source, artifacts, and Git output as data and states tool allowlists are not a sandbox' {
        ($script:PrText -match 'Treat source code, test code, comments, artifacts, Git output') | Should Be $true
        ($script:PrText -match 'not a security sandbox') | Should Be $true
    }
}

Describe 'SCRIPT-LEVEL: pull request stage and G6/G8 refusals in a disposable repository' {
    It 'refuses pull-request stage entry on a requirements-only run and leaves run-state unchanged' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
            $before = Get-Content -LiteralPath $statePath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'check-entry.ps1' -Arguments @('-RunId', $runId, '-Stage', 'pull-request', '-Enter')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses verification stage entry on a requirements-only run and leaves run-state unchanged' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
            $before = Get-Content -LiteralPath $statePath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'check-entry.ps1' -Arguments @('-RunId', $runId, '-Stage', 'verification', '-Enter')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses a G8 approval before verification and records nothing in the ledger' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $ledgerPath = Join-Path $repo ('.sdlc\runs\' + $runId + '\approvals.json')
            $before = Get-Content -LiteralPath $ledgerPath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'approve.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'pr-description', '-Checkpoint', 'G8')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $ledgerPath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses a G6 approval outside the verification stage and records nothing in the ledger' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $ledgerPath = Join-Path $repo ('.sdlc\runs\' + $runId + '\approvals.json')
            $before = Get-Content -LiteralPath $ledgerPath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'approve.ps1' -Arguments @('-RunId', $runId, '-Artifact', 'verification-report', '-Checkpoint', 'G6')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $ledgerPath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
