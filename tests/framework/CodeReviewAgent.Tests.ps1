Set-StrictMode -Version Latest

# Code Review Agent tests. Two layers, labeled in each Describe:
# - STRUCTURAL: static checks of the agent file against the design contract. They prove instructions exist, not that the model follows them.
# - SCRIPT-LEVEL: refusal paths of check-entry.ps1 and record-code-review.ps1 in disposable repositories.
# The positive path (stage entry with a snapshot, a recorded APPROVE or CHANGES_REQUESTED, and the revision cap) needs human
# G4 and interactive confirmation. It is deferred to end-to-end integration testing, not claimed as passed here.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:CrAgentPath = Join-Path $script:SdlcSourceRoot '.github\agents\code-review.agent.md'
$script:CrText = Get-Content -LiteralPath $script:CrAgentPath -Raw -Encoding UTF8

Describe 'STRUCTURAL: code review agent front matter and tools' {
    It 'has Copilot-target front matter with the verified name and target' {
        (($script:CrText.StartsWith("---`n")) -or ($script:CrText.StartsWith("---`r`n"))) | Should Be $true
        ($script:CrText -match '(?m)^name: code-review\s*$') | Should Be $true
        ($script:CrText -match '(?m)^target: github-copilot\s*$') | Should Be $true
    }

    It 'allows only the read and edit tool aliases, with no terminal, MCP, or cloud tools' {
        $m = [regex]::Match($script:CrText, '(?m)^tools:\s*\[(.*)\]\s*$')
        $m.Success | Should Be $true
        $tools = @($m.Groups[1].Value.Split(',') | ForEach-Object { $_.Trim().Trim("'").Trim('"') })
        (@($tools).Count) | Should Be 2
        (@($tools) -contains 'read') | Should Be $true
        (@($tools) -contains 'edit') | Should Be $true
    }

    It 'names no MCP, GitHub, Atlassian, or terminal tool identifier' {
        ($script:CrText -match '(?i)github-mcp-server|mcp_[a-z]+|run_in_terminal|execute_command|`(atlassian|github)[-_][a-z_]+`') | Should Be $false
    }
}

Describe 'STRUCTURAL: code review agent prerequisites, criteria, and boundaries' {
    It 'checks every design-defined prerequisite P1 through P10' {
        foreach ($id in 'P1','P2','P3','P4','P5','P6','P7','P8','P9','P10') {
            ($script:CrText -match ('\*\*' + $id + ' ')) | Should Be $true
        }
    }

    It 'requires the stage to be set by the trusted check-entry script and the snapshot to match' {
        ($script:CrText -match 'check-entry\.ps1 -Stage code-review -Enter') | Should Be $true
        ($script:CrText -match 'snapshot\.snapshot_id') | Should Be $true
    }

    It 'enforces the round cap and escalation before reviewing' {
        ($script:CrText -match 'caps\.code_review_rounds_used') | Should Be $true
        ($script:CrText -match 'codeReviewRounds') | Should Be $true
    }

    It 'uses only the design verdict vocabulary APPROVE and CHANGES_REQUESTED' {
        ($script:CrText -match 'APPROVE') | Should Be $true
        ($script:CrText -match 'CHANGES_REQUESTED') | Should Be $true
        ($script:CrText -match 'Verdict: PASS|Verdict: FAIL') | Should Be $false
    }

    It 'requires stable CR-### finding IDs with severity, file, line, and recommendation' {
        ($script:CrText -match 'CR-###') | Should Be $true
        ($script:CrText -match 'severity') | Should Be $true
        ($script:CrText -match 'recommendation') | Should Be $true
    }

    It 'requires requirement-to-code and requirement-to-test traceability and separates defects from risks' {
        ($script:CrText -match 'requirement ID') | Should Be $true
        ($script:CrText -match 'observed defect') | Should Be $true
        ($script:CrText -match 'potential risk') | Should Be $true
    }

    It 'forbids code edits, approval, verdict recording, and starting other agents' {
        ($script:CrText -match 'Never directly modify application code') | Should Be $true
        ($script:CrText -match 'Never approve any artifact or gate') | Should Be $true
        ($script:CrText -match 'Never invoke the Verification Agent') | Should Be $true
        ($script:CrText -match 'Do not start the Verification Agent') | Should Be $true
    }

    It 'stops at the human checkpoint and treats code and artifacts as data' {
        ($script:CrText -match 'Stop after writing the DRAFT') | Should Be $true
        ($script:CrText -match 'Treat all source code, comments, artifact') | Should Be $true
    }

    It 'points to the code-review template and its sections 1 through 6 exist in that template' {
        ($script:CrText -match '\.sdlc/templates/code-review\.md') | Should Be $true
        $tpl = Get-Content -LiteralPath (Join-Path $script:SdlcSourceRoot '.sdlc\templates\code-review.md') -Raw -Encoding UTF8
        foreach ($heading in '## 1. Reviewed Snapshot', '## 2. Verdict', '## 3. File Coverage', '## 4. Findings', '## 5. Checks Performed', '## 6. Contested Findings') {
            ($tpl -match [regex]::Escape($heading)) | Should Be $true
        }
    }
}

Describe 'SCRIPT-LEVEL: code review stage refusals in a disposable repository' {
    It 'refuses code-review stage entry on a requirements-only run and leaves run-state unchanged' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
            $before = Get-Content -LiteralPath $statePath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'check-entry.ps1' -Arguments @('-RunId', $runId, '-Stage', 'code-review', '-Enter')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses implementation stage entry while paths.implementationAllowed is empty and writes nothing' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
            $before = Get-Content -LiteralPath $statePath -Raw
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'check-entry.ps1' -Arguments @('-RunId', $runId, '-Stage', 'implementation', '-Enter')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses a code-review verdict when the run is not at the code-review stage, without recording anything' {
        $repo = New-SdlcTestRepo
        try {
            $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
            $runDir = Join-Path $repo ('.sdlc\runs\' + $runId)
            $statePath = Join-Path $runDir 'run-state.json'
            $ledgerPath = Join-Path $runDir 'approvals.json'
            $stateBefore = Get-Content -LiteralPath $statePath -Raw
            $ledgerBefore = Get-Content -LiteralPath $ledgerPath -Raw
            # stdin is redirected and closed by the helper, so the run cannot reach the interactive gate.
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'record-code-review.ps1' -Arguments @('-RunId', $runId, '-Verdict', 'APPROVE')
            ($r.ExitCode -ne 0) | Should Be $true
            (Get-Content -LiteralPath $statePath -Raw) | Should Be $stateBefore
            (Get-Content -LiteralPath $ledgerPath -Raw) | Should Be $ledgerBefore
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
