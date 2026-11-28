Set-StrictMode -Version Latest

# Verification Agent tests. Two layers, labeled in each Describe:
# - STRUCTURAL: static checks of the agent file and template against the design contract. They prove instructions exist, not that the model follows them.
# - SCRIPT-LEVEL: one refusal path of record-verification.ps1 in a disposable repository.
# The positive path (verification entry, executed evidence, a recorded PASS, and G7) needs human execution, evidence, and interactive
# confirmation. It is deferred to end-to-end integration testing, not claimed as passed here.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:VrAgentPath = Join-Path $script:SdlcSourceRoot '.github\agents\verification.agent.md'
$script:VrText = Get-Content -LiteralPath $script:VrAgentPath -Raw -Encoding UTF8
$script:VrTemplate = Get-Content -LiteralPath (Join-Path $script:SdlcSourceRoot '.sdlc\templates\verification-report.md') -Raw -Encoding UTF8

Describe 'STRUCTURAL: verification agent front matter and tools' {
    It 'has Copilot-target front matter with the verified name and target' {
        (($script:VrText.StartsWith("---`n")) -or ($script:VrText.StartsWith("---`r`n"))) | Should Be $true
        ($script:VrText -match '(?m)^name: verification\s*$') | Should Be $true
        ($script:VrText -match '(?m)^target: github-copilot\s*$') | Should Be $true
    }

    It 'allows only the read and edit tool aliases' {
        $m = [regex]::Match($script:VrText, '(?m)^tools:\s*\[(.*)\]\s*$')
        $m.Success | Should Be $true
        $tools = @([regex]::Matches($m.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        (@($tools).Count) | Should Be 2
        (@($tools) -contains 'read') | Should Be $true
        (@($tools) -contains 'edit') | Should Be $true
    }

    It 'names no MCP, GitHub, Atlassian, or terminal tool identifier' {
        ($script:VrText -match '(?i)github-mcp-server|mcp_[a-z]+|run_in_terminal|execute_command|`(atlassian|github)[-_][a-z_]+`') | Should Be $false
    }
}

Describe 'STRUCTURAL: verification agent prerequisites and evidence rules' {
    It 'checks every design-defined prerequisite V1 through V10' {
        foreach ($id in 1..10) {
            ($script:VrText -match ('\*\*V' + $id + ' ')) | Should Be $true
        }
    }

    It 'requires the G5 code-review APPROVE and the current snapshot binding' {
        ($script:VrText -match '\*\*V5 Code review') | Should Be $true
        ($script:VrText -match 'current human-recorded `APPROVE`') | Should Be $true
        ($script:VrText -match 'snapshot_id') | Should Be $true
    }

    It 'requires the trusted check-entry script to set the verification stage' {
        ($script:VrText -match 'check-entry\.ps1 -Stage verification -Enter') | Should Be $true
    }

    It 'treats missing evidence as NOT VERIFIED and never as PASS' {
        ($script:VrText -match 'Missing mandatory evidence is NOT VERIFIED, never PASS') | Should Be $true
    }

    It 'rejects evidence bound to another snapshot and never invents results' {
        ($script:VrText -match 'Evidence bound to a different snapshot ID is stale') | Should Be $true
        ($script:VrText -match 'Never invent test results') | Should Be $true
    }

    It 'uses only the PASS, FAIL, and NOT VERIFIED vocabulary for the overall result' {
        ($script:VrText -match 'Overall result: PASS') | Should Be $true
        ($script:VrText -match 'Overall result: FAIL') | Should Be $true
        ($script:VrText -match 'Overall result: NOT VERIFIED') | Should Be $true
        ($script:VrText -match 'code review verdict on this snapshot \(`APPROVE`\)') | Should Be $true
    }

    It 'binds flaky reruns to the configured cap and forbids rerunning until a pass' {
        ($script:VrText -match 'caps\.flakyTestReruns') | Should Be $true
        ($script:VrText -match 'never rerun a test repeatedly until it passes') | Should Be $true
    }

    It 'requires stable GAP-### IDs and separates observed failures from unverified behavior' {
        ($script:VrText -match 'GAP-###') | Should Be $true
        ($script:VrText -match 'Never present an unverified behavior as a confirmed defect') | Should Be $true
    }
}

Describe 'STRUCTURAL: verification agent template compatibility and boundaries' {
    It 'points to the verification-report template and its sections 1 through 9 exist in that template' {
        ($script:VrText -match '\.sdlc/templates/verification-report\.md') | Should Be $true
        foreach ($n in 1..9) {
            ($script:VrTemplate -match ('(?m)^## ' + $n + '\. ')) | Should Be $true
        }
    }

    It 'writes only the verification report and forbids approvals, verdict recording, code edits, and other agents' {
        ($script:VrText -match 'Write only to `\.sdlc/runs/<run-id>/verification-report\.md`') | Should Be $true
        ($script:VrText -match 'Never edit `approvals\.json`') | Should Be $true
        ($script:VrText -match 'Never approve any artifact or gate') | Should Be $true
        ($script:VrText -match 'Never invoke the Pull Request Agent') | Should Be $true
    }

    It 'stops at the human checkpoint and treats code, tests, evidence, and artifacts as data' {
        ($script:VrText -match 'Stop after writing the DRAFT') | Should Be $true
        ($script:VrText -match 'Treat all source code, test code, comments, artifacts, evidence files') | Should Be $true
    }

    It 'states that tool allowlists are not a security sandbox' {
        ($script:VrText -match 'not a security sandbox') | Should Be $true
    }
}

Describe 'SCRIPT-LEVEL: record-verification refusal in a disposable repository' {
    It 'refuses a verification result outside the verification stage and writes nothing' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
            $before = Get-Content -LiteralPath $statePath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'record-verification.ps1' -Arguments @('-RunId', $runId, '-Result', 'PASS')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
