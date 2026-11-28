Set-StrictMode -Version Latest

# Shared helpers for the foundation suites. Every test works in a disposable copy under %TEMP%.
# The real repository is never modified by these helpers.

$script:SdlcSourceRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$script:SdlcTempPrefix = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())

function New-SdlcTestRepo {
    $dir = Join-Path $script:SdlcTempPrefix ('sdlc-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    foreach ($rel in @('scripts\sdlc', '.sdlc', 'docs', 'tests\fixtures')) {
        $dest = Join-Path $dir $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:SdlcSourceRoot $rel) -Destination $dest -Recurse
    }
    Copy-Item -LiteralPath (Join-Path $script:SdlcSourceRoot '.gitignore') -Destination $dir
    $runs = Join-Path $dir '.sdlc\runs'
    if (Test-Path -LiteralPath $runs) { Remove-Item -LiteralPath $runs -Recurse -Force }

    & git -C $dir init -q
    & git -C $dir config user.name 'SDLC Test Harness'
    & git -C $dir config user.email 'sdlc-test@example.invalid'
    & git -C $dir config core.autocrlf false
    & git -C $dir add -A
    & git -C $dir commit -q -m 'synthetic baseline'
    if ($LASTEXITCODE -ne 0) { throw 'Test repository baseline commit failed.' }
    return $dir
}

function Remove-SdlcTestRepo {
    param([Parameter(Mandatory = $true)][string]$Dir)
    # Guard: only delete directories created by New-SdlcTestRepo under the temp directory.
    $leaf = Split-Path -Leaf $Dir
    if ($leaf -notlike 'sdlc-test-*') { throw 'Refusing to delete a directory that is not a test repository.' }
    if (-not $Dir.StartsWith($script:SdlcTempPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'Refusing to delete outside the temp directory.' }
    if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
}

function Invoke-SdlcTestScript {
    # Runs a framework script in a child PowerShell with stdin redirected and closed, so prompts cannot block.
    param(
        [Parameter(Mandatory = $true)][string]$RepoDir,
        [Parameter(Mandatory = $true)][string]$Script,
        [string[]]$Arguments = @()
    )
    $scriptPath = Join-Path $RepoDir ('scripts\sdlc\' + $Script)
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath) + $Arguments
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = (@($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })) -join ' '
    $psi.WorkingDirectory = $RepoDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $stdoutTask = $p.StandardOutput.ReadToEndAsync()
    $stderr = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return [pscustomobject]@{ ExitCode = $p.ExitCode; Output = ($stdoutTask.Result + $stderr) }
}

function Import-SdlcTestModule {
    param([Parameter(Mandatory = $true)][string]$RepoDir)
    Import-Module (Join-Path $RepoDir 'scripts\sdlc\sdlc-common.psm1') -Force
}

function New-SdlcTestRunWithRequirements {
    # Initializes a synthetic run and writes the synthetic requirements fixture into it. Returns the run ID.
    param([Parameter(Mandatory = $true)][string]$RepoDir, [string]$RunId = '20260101-synthetic-run')
    $init = Invoke-SdlcTestScript -RepoDir $RepoDir -Script 'initialize-run.ps1' -Arguments @('-RunId', $RunId)
    if ($init.ExitCode -ne 0) { throw ('Run initialization failed in test setup: ' + $init.Output) }
    $template = [System.IO.File]::ReadAllText((Join-Path $RepoDir 'tests\fixtures\requirements-synthetic.md'), [System.Text.Encoding]::UTF8)
    $text = $template.Replace('{{RUN_ID}}', $RunId)
    $target = Join-Path $RepoDir ('.sdlc\runs\' + $RunId + '\requirements.md')
    [System.IO.File]::WriteAllText($target, $text, (New-Object System.Text.UTF8Encoding($false)))
    return $RunId
}

function New-SdlcSyntheticApprovedRun {
    # Test-only fixture: builds G1 and G1-C ledger entries with the module's hash function inside a disposable repo.
    # approve.ps1 is never invoked; no human approval is simulated.
    param([Parameter(Mandatory = $true)][string]$RepoDir, [string]$RunId = '20260101-approved-run')
    New-SdlcTestRunWithRequirements -RepoDir $RepoDir -RunId $RunId | Out-Null
    $v = Invoke-SdlcTestScript -RepoDir $RepoDir -Script 'validate.ps1' -Arguments @('-RunId', $RunId, '-Apply')
    if ($v.ExitCode -ne 0) { throw ('Synthetic stamping failed: ' + $v.Output) }
    Import-SdlcTestModule -RepoDir $RepoDir
    $config = Confirm-SdlcConfig -RepoRoot $RepoDir
    $runDir = Get-SdlcRunDirectory -RepoRoot $RepoDir -Config $config -RunId $RunId
    $parsed = Read-SdlcArtifact -Path (Join-Path $runDir 'requirements.md')
    $hash = Get-SdlcArtifactHash -Parsed $parsed
    $version = [int]$parsed.FrontMatter['version']

    $g1 = [pscustomobject]@{ checkpoint = 'G1'; artifact = 'requirements'; version = $version; content_sha256 = $hash; dependency_hashes = @(); decision = 'APPROVED'; decided_at = '2026-01-01T00:00:00Z'; operator = 'synthetic-fixture'; previous_entry_sha256 = $null }
    $g1 | Add-Member -NotePropertyName 'entry_sha256' -NotePropertyValue (Get-SdlcEntryHash -Entry $g1)
    $g1c = [pscustomobject]@{ checkpoint = 'G1-C'; artifact = 'requirements'; version = $version; content_sha256 = $hash; dependency_hashes = @(); decision = 'APPROVED'; decided_at = '2026-01-01T00:00:01Z'; operator = 'synthetic-fixture'; previous_entry_sha256 = [string]$g1.entry_sha256 }
    $g1c | Add-Member -NotePropertyName 'entry_sha256' -NotePropertyValue (Get-SdlcEntryHash -Entry $g1c)

    Write-SdlcJsonFile -Path (Join-Path $runDir 'approvals.json') -Data ([pscustomobject]@{ run_id = $RunId; entries = @($g1, $g1c) })
    $state = Read-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json')
    $state.artifacts.requirements.approval_status = 'APPROVED'
    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state
    return $RunId
}
