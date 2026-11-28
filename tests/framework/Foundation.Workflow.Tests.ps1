. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

Describe 'Run initialization' {
    $repo = New-SdlcTestRepo
    try {
        $runId = '20260101-init-check'
        $init = Invoke-SdlcTestScript -RepoDir $repo -Script 'initialize-run.ps1' -Arguments @('-RunId', $runId)
        $runDir = Join-Path $repo ('.sdlc\runs\' + $runId)

        It 'succeeds for a valid synthetic run ID' {
            $init.ExitCode | Should Be 0
        }
        It 'creates the run directory with history and evidence folders' {
            Test-Path -LiteralPath (Join-Path $runDir 'history') -PathType Container | Should Be $true
            Test-Path -LiteralPath (Join-Path $runDir 'evidence') -PathType Container | Should Be $true
        }
        It 'writes a run-state with the run ID, HEAD base SHA, and no approved artifacts' {
            $state = Read-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json')
            $state.run_id | Should Be $runId
            $head = (& git -C $repo rev-parse HEAD).Trim()
            $state.base_sha | Should Be $head
            $state.artifacts.requirements.approval_status | Should Not Be 'APPROVED'
        }
        It 'does not fabricate an approval ledger entry' {
            $ledgerPath = Join-Path $runDir 'approvals.json'
            if (Test-Path -LiteralPath $ledgerPath) {
                $ledger = Read-SdlcJsonFile -Path $ledgerPath
                @($ledger.entries).Count | Should Be 0
            }
        }
        It 'rejects an invalid run ID without creating a directory' {
            $bad = Invoke-SdlcTestScript -RepoDir $repo -Script 'initialize-run.ps1' -Arguments @('-RunId', 'NOT-VALID')
            $bad.ExitCode | Should Be 2
            Test-Path -LiteralPath (Join-Path $repo '.sdlc\runs\NOT-VALID') | Should Be $false
        }
        It 'rejects a duplicate run ID and leaves the existing run-state unchanged' {
            $statePath = Join-Path $runDir 'run-state.json'
            $before = Get-SdlcFileSha256 -Path $statePath
            $dup = Invoke-SdlcTestScript -RepoDir $repo -Script 'initialize-run.ps1' -Arguments @('-RunId', $runId)
            $dup.ExitCode | Should Be 3
            (Get-SdlcFileSha256 -Path $statePath) | Should Be $before
        }
    }
    finally { Remove-SdlcTestRepo -Dir $repo }
}

Describe 'Artifact validation' {
    $repo = New-SdlcTestRepo
    try {
        $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo
        $runDir = Join-Path $repo ('.sdlc\runs\' + $runId)
        $artifact = Join-Path $runDir 'requirements.md'

        It 'accepts a stamped synthetic artifact with exit 0' {
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
            $v.ExitCode | Should Be 0
        }
        It 'validation-only mode leaves the artifact and run-state byte-identical' {
            $statePath = Join-Path $runDir 'run-state.json'
            $a = Get-SdlcFileSha256 -Path $artifact
            $s = Get-SdlcFileSha256 -Path $statePath
            Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId) | Out-Null
            (Get-SdlcFileSha256 -Path $artifact) | Should Be $a
            (Get-SdlcFileSha256 -Path $statePath) | Should Be $s
        }
        It 'rejects an artifact whose body changed after stamping (modified approved artifact)' {
            $text = [System.IO.File]::ReadAllText($artifact)
            [System.IO.File]::WriteAllText($artifact, ($text + "`nSynthetic tampering line.`n"), (New-Object System.Text.UTF8Encoding($false)))
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
            $v.ExitCode | Should Be 1
            ($v.Output -match 'FAIL ARTIFACT_MODIFIED') | Should Be $true
        }
        It 'rejects an unfilled template whose front matter still holds the <run-id> placeholder' {
            $tplRepo = New-SdlcTestRepo
            try {
                $tplRunId = New-SdlcSyntheticApprovedRun -RepoDir $tplRepo
                $tplArtifact = Join-Path $tplRepo ('.sdlc\runs\' + $tplRunId + '\requirements.md')
                $text = [System.IO.File]::ReadAllText($tplArtifact)
                $unfilled = $text.Replace(('run_id: "' + $tplRunId + '"'), 'run_id: "<run-id>"')
                [System.IO.File]::WriteAllText($tplArtifact, $unfilled, (New-Object System.Text.UTF8Encoding($false)))
                $v = Invoke-SdlcTestScript -RepoDir $tplRepo -Script 'validate.ps1' -Arguments @('-RunId', $tplRunId)
                $v.ExitCode | Should Be 1
                ($v.Output -match 'FAIL FM_RUN_ID') | Should Be $true
            }
            finally { Remove-SdlcTestRepo -Dir $tplRepo }
        }
        It 'rejects a missing artifact that run-state records as present' {
            $backup = Join-Path $env:TEMP ('sdlc-backup-' + [guid]::NewGuid().ToString('N') + '.md')
            Copy-Item -LiteralPath $artifact -Destination $backup
            Remove-Item -LiteralPath $artifact -Force
            try {
                $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
                $v.ExitCode | Should Not Be 0
                ($v.Output -match 'ARTIFACT_MISSING') | Should Be $true
            }
            finally { Copy-Item -LiteralPath $backup -Destination $artifact -Force; Remove-Item -LiteralPath $backup -Force }
        }
        It 'rejects approval-status APPROVED without a matching active ledger entry' {
            $statePath = Join-Path $runDir 'run-state.json'
            $ledgerPath = Join-Path $runDir 'approvals.json'
            $ledgerBackup = Get-Content -Raw -LiteralPath $ledgerPath
            Write-SdlcJsonFile -Path $ledgerPath -Data ([pscustomobject]@{ run_id = $runId; entries = @() })
            try {
                $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
                $v.ExitCode | Should Be 1
                ($v.Output -match 'FAIL APPROVAL_MISSING') | Should Be $true
            }
            finally { [System.IO.File]::WriteAllText($ledgerPath, $ledgerBackup, (New-Object System.Text.UTF8Encoding($false))) }
        }
        It 'rejects malformed run-state JSON without a stack trace' {
            $statePath = Join-Path $runDir 'run-state.json'
            $good = Get-Content -Raw -LiteralPath $statePath
            Copy-Item -LiteralPath (Join-Path $script:SdlcSourceRoot 'tests\fixtures\malformed\run-state-truncated.json') -Destination $statePath -Force
            try {
                $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
                $v.ExitCode | Should Not Be 0
                ($v.Output -match 'Exception|At line') | Should Be $false
            }
            finally { [System.IO.File]::WriteAllText($statePath, $good, (New-Object System.Text.UTF8Encoding($false))) }
        }
    }
    finally { Remove-SdlcTestRepo -Dir $repo }
}

Describe 'Protected-path exemption boundaries' {
    $repo = New-SdlcTestRepo
    try {
        $runId = New-SdlcSyntheticApprovedRun -RepoDir $repo -RunId '20260101-protected-check'
        $statePath = Join-Path $repo ('.sdlc\runs\' + $runId + '\run-state.json')
        $state = Read-SdlcJsonFile -Path $statePath
        $state.current_stage = 'implementation'
        Write-SdlcJsonFile -Path $statePath -Data $state

        It 'exempts only the current run deliverables after implementation has started' {
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
            ($v.Output -match 'PROTECTED_PATH_CHANGED') | Should Be $false
        }
        It 'still fails when another run deliverable is untracked and changed' {
            $otherDir = Join-Path $repo '.sdlc\runs\20260101-other-run'
            New-Item -ItemType Directory -Path $otherDir | Out-Null
            Set-Content -LiteralPath (Join-Path $otherDir 'requirements.md') -Value 'synthetic other run'
            $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
            $v.ExitCode | Should Be 1
            ($v.Output -match 'PROTECTED_PATH_CHANGED') | Should Be $true
        }
        It 'still fails when a protected tracked file is changed' {
            $cfg = Join-Path $repo '.sdlc\config.json'
            $orig = [System.IO.File]::ReadAllText($cfg)
            [System.IO.File]::WriteAllText($cfg, $orig + "`n", (New-Object System.Text.UTF8Encoding($false)))
            try {
                $v = Invoke-SdlcTestScript -RepoDir $repo -Script 'validate.ps1' -Arguments @('-RunId', $runId)
                $v.ExitCode | Should Be 1
                ($v.Output -match 'PROTECTED_PATH_CHANGED') | Should Be $true
            }
            finally { [System.IO.File]::WriteAllText($cfg, $orig, (New-Object System.Text.UTF8Encoding($false))) }
        }
    }
    finally { Remove-SdlcTestRepo -Dir $repo }
}
