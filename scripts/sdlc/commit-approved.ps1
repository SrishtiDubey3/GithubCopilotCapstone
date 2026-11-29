[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # Batch 1B supports requirements only. Other artifacts return DEFERRED_NOT_IMPLEMENTED (exit 6).
    [Parameter(Mandatory = $true)]
    [ValidateSet('requirements', 'architecture', 'design-review', 'impl-plan', 'implementation-log', 'code-review', 'verification-report', 'pr-description')]
    [string]$Artifact,

    # Validates every prerequisite and prints the plan. Stages and commits nothing.
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

$tempMessage = $null
try {
    if ($Artifact -ne 'requirements') {
        Stop-Sdlc -Code 'DEFERRED_NOT_IMPLEMENTED' -Message ('Controlled commit for ' + $Artifact + ' is not implemented in Batch 1B.')
    }

    $ctx = Get-SdlcRunContext -RunId $RunId
    $config = $ctx.Config
    $state = $ctx.State
    $runDir = $ctx.RunDirectory
    $repoRoot = $ctx.RepoRoot

    $artifactConfig = Get-SdlcArtifactConfig -Config $config -Name $Artifact
    $relPath = ([string]$config.runs.rootDirectory).TrimEnd('/') + '/' + $RunId + '/' + [string]$artifactConfig.file

    # Gate eligibility: the artifact must be approved at G1 and G1-C for the current version and hash.
    $validation = Invoke-SdlcValidation -RepoRoot $repoRoot -Config $config -RunId $RunId
    if (-not $validation.Pass) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Validation must pass before commit. Run validate.ps1 for details.'
    }

    $parsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$artifactConfig.file))
    $hash = Get-SdlcArtifactHash -Parsed $parsed
    $version = [int]$parsed.FrontMatter['version']
    $stored = $state['artifacts'][$Artifact]
    if ([string]$parsed.FrontMatter['content_sha256'] -ne $hash -or [string]$stored['content_sha256'] -ne $hash -or [int]$stored['version'] -ne $version) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact hash or version does not match run-state. Commit refused.'
    }

    # Fail closed on STALE/DRAFT state or a stale marker. Also catches a ledger approval that run-state never recorded (non-atomic write).
    if ([string]$stored['approval_status'] -ne 'APPROVED' -or $null -ne $stored['stale_root']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact is not in APPROVED state in run-state. Commit refused.'
    }

    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $RunId
    $g1 = Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1' -Artifact $Artifact -Version $version -Hash $hash
    $g1c = Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1-C' -Artifact $Artifact -Version $version -Hash $hash
    if ($null -eq $g1 -or $null -eq $g1c) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Active G1 and G1-C approvals for the current version and hash are required. Stale or missing approvals are refused.'
    }

    # Dependency hashes must still match. Requirements has no dependencies today; the check is generic.
    foreach ($dep in @($artifactConfig.dependsOn)) {
        $depConfig = Get-SdlcArtifactConfig -Config $config -Name ([string]$dep)
        $depHash = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Join-Path $runDir ([string]$depConfig.file)))
        if ([string]$state['artifacts'][[string]$dep]['content_sha256'] -ne $depHash) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Dependency ' + $dep + ' hash is stale. Commit refused.')
        }
    }

    # The artifact must be trackable by policy. An ignored path means the allowlist is broken.
    $ignored = Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('check-ignore', '-q', '--', $relPath)
    if ($ignored.ExitCode -eq 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Artifact path is ignored by .gitignore. Commit refused.'
    }
    if ($ignored.ExitCode -ne 1) {
        Stop-Sdlc -Code 'GIT_ERROR' -Message 'git check-ignore failed.'
    }

    $findings = @(Invoke-SdlcSanitizeScan -RepoRoot $repoRoot -RelativePath $relPath)
    if ($findings.Count -gt 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Sanitizer found sensitive patterns in the artifact. Commit refused. Details were suppressed.'
    }

    # Refuse unrelated staged content so the commit contains only the approved artifact.
    $staged = @(Get-SdlcStagedPaths -RepoRoot $repoRoot)
    if ($staged.Count -gt 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Index already has ' + $staged.Count + ' staged path(s). Unstage them before committing.')
    }

    $subject = 'docs(sdlc): approve requirements for run ' + $RunId
    $messageLines = @(
        $subject,
        '',
        ('Run-ID: ' + $RunId),
        ('Artifact: requirements v' + $version),
        ('Artifact-SHA256: ' + $hash),
        '',
        'Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>'
    )

    if ($DryRun) {
        Write-Output 'DRY RUN: all prerequisites passed. Nothing was staged or committed.'
        Write-Output ('Would stage exactly: ' + $relPath)
        Write-Output ('Commit subject:      ' + $subject)
        Write-Output ('Artifact SHA-256:    ' + $hash)
        exit 0
    }

    # Real path. Not executed during Batch 1B.
    $addResult = Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('add', '--', $relPath)
    if ($addResult.ExitCode -ne 0) {
        Stop-Sdlc -Code 'GIT_ERROR' -Message 'git add failed.'
    }
    $cached = @(Get-SdlcStagedPaths -RepoRoot $repoRoot)
    if ($cached.Count -ne 1 -or $cached[0] -ne $relPath) {
        Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('reset', '-q', '--', $relPath) | Out-Null
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Staged content differs from the approved path. Unstaged.'
    }

    $tempMessage = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($tempMessage, (($messageLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))

    $commitResult = Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('commit', '-F', $tempMessage)
    if ($commitResult.ExitCode -ne 0) {
        Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('reset', '-q', '--', $relPath) | Out-Null
        Stop-Sdlc -Code 'GIT_ERROR' -Message 'git commit failed. Artifact unstaged; no commit was created.'
    }

    $shown = @((Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('show', '--name-only', '--format=', 'HEAD')).Stdout -split "`r?`n" | Where-Object { $_ -ne '' })
    $sha = (Invoke-SdlcGit -RepoRoot $repoRoot -Arguments @('rev-parse', 'HEAD')).Stdout.Trim()
    if ($shown.Count -ne 1 -or $shown[0] -ne $relPath) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Commit ' + $sha + ' contents differ from the approved path. Manual review required; nothing was pushed.')
    }

    $state['commit'] = [ordered]@{ status = 'COMMITTED'; sha = $sha }
    Add-SdlcTraceEvent -State $state -Event 'commit-recorded' -Stage ([string]$state['current_stage']) -Artifact $Artifact -Version $version
    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state

    Write-Output ('OK: committed ' + $relPath + ' as ' + $sha + '. Not pushed.')
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
finally {
    if ($null -ne $tempMessage -and (Test-Path -LiteralPath $tempMessage)) {
        Remove-Item -LiteralPath $tempMessage
    }
}
