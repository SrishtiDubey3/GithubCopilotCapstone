[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunId,

    # The verdict must match the Verdict line in design-review.md. Agents never call this script.
    [Parameter(Mandatory = $true)]
    [ValidateSet('PASS', 'FAIL')]
    [string]$Verdict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'sdlc-common.psm1') -Force

function Get-DesignReviewFields {
    param([Parameter(Mandatory = $true)][string]$Body)

    $versionMatch = [regex]::Match($Body, '(?m)^\|\s*Architecture version\s*\|\s*(\d+)\s*\|')
    $hashMatch = [regex]::Match($Body, '(?m)^\|\s*Architecture content SHA-256\s*\|\s*([0-9a-f]{64})\s*\|')
    $verdictMatch = [regex]::Match($Body, '(?m)^Verdict:\s*(PASS|FAIL)\s*$')
    if (-not ($versionMatch.Success -and $hashMatch.Success -and $verdictMatch.Success)) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'design-review.md is missing the architecture binding rows or a PASS or FAIL verdict line.'
    }

    $openHigh = 0
    foreach ($line in ($Body -split '\r?\n')) {
        if ($line -notmatch '^\|\s*DR-\d+\s*\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -ne 6 -or $cells[1] -cnotmatch '^(HIGH|MEDIUM|LOW)$' -or [string]::IsNullOrEmpty($cells[5])) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('design-review.md has a malformed findings row: ' + $cells[0])
        }
        if ($cells[1] -eq 'HIGH' -and $cells[5] -eq 'OPEN') { $openHigh++ }
    }

    return [pscustomobject]@{
        Version  = [int]$versionMatch.Groups[1].Value
        Hash     = $hashMatch.Groups[1].Value
        Verdict  = $verdictMatch.Groups[1].Value
        OpenHigh = $openHigh
    }
}

try {
    $ctx = Get-SdlcRunContext -RunId $RunId
    $config = $ctx.Config
    $state = $ctx.State
    $runDir = $ctx.RunDirectory

    if ([string]$state['run_status'] -eq 'BLOCKED') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The run is BLOCKED. Resolve the block before recording a review.'
    }

    $validation = Invoke-SdlcValidation -RepoRoot $ctx.RepoRoot -Config $config -RunId $RunId
    if (-not $validation.Pass) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Validation must pass before recording a review. Run validate.ps1 for details.'
    }

    $archConfig = Get-SdlcArtifactConfig -Config $config -Name 'architecture'
    $reviewConfig = Get-SdlcArtifactConfig -Config $config -Name 'design-review'
    $archParsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$archConfig.file))
    $reviewParsed = Read-SdlcArtifact -Path (Join-Path $runDir ([string]$reviewConfig.file))
    $archHash = Get-SdlcArtifactHash -Parsed $archParsed
    $reviewHash = Get-SdlcArtifactHash -Parsed $reviewParsed
    $archState = $state['artifacts']['architecture']
    $reviewState = $state['artifacts']['design-review']

    if ([string]$archParsed.FrontMatter['content_sha256'] -ne $archHash -or [string]$archState['content_sha256'] -ne $archHash -or [int]$archParsed.FrontMatter['version'] -ne [int]$archState['version']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Architecture hash or version does not match run-state. Re-stamp with validate.ps1 -Apply after review.'
    }
    if (@('DRAFT', 'PENDING_APPROVAL', 'REVISION_REQUESTED') -notcontains [string]$archState['approval_status']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Architecture is ' + $archState['approval_status'] + ' and cannot receive a review verdict.')
    }

    if ([string]$reviewParsed.FrontMatter['content_sha256'] -ne $reviewHash -or [string]$reviewState['content_sha256'] -ne $reviewHash -or [int]$reviewParsed.FrontMatter['version'] -ne [int]$reviewState['version']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Design-review hash or version does not match run-state. Re-stamp with validate.ps1 -Apply after review.'
    }
    if (@('STALE', 'SUPERSEDED') -contains [string]$reviewState['approval_status']) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Design review is ' + $reviewState['approval_status'] + '. Re-run the Design Review Agent.')
    }
    $archDeps = @(@($reviewParsed.FrontMatter['depends_on']) | Where-Object { $null -ne $_ -and [string]$_['artifact'] -eq 'architecture' })
    $bindingCurrent = ($archDeps.Count -eq 1) -and ([int]$archDeps[0]['version'] -eq [int]$archState['version']) -and ([string]$archDeps[0]['content_sha256'] -eq $archHash)
    if (-not $bindingCurrent) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'design-review.md does not declare the current architecture version and hash. The review is stale.'
    }

    $fields = Get-DesignReviewFields -Body ([string]$reviewParsed.Body)
    if ($fields.Version -ne [int]$archState['version'] -or $fields.Hash -ne $archHash) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'design-review.md covers a different architecture version or hash. Re-run the Design Review Agent.'
    }
    if ($fields.Verdict -ne $Verdict) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('design-review.md states ' + $fields.Verdict + ' but -Verdict is ' + $Verdict + '. Nothing was recorded.')
    }
    if ($Verdict -eq 'PASS' -and $fields.OpenHigh -gt 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('PASS contradicts ' + $fields.OpenHigh + ' open HIGH finding(s). Nothing was recorded.')
    }

    $existing = $archState['review']
    if ($null -ne $existing -and [string]$existing['verdict'] -ne 'NOT_RUN' -and [string]$existing['bound_sha256'] -eq $archHash -and [string]$existing['review_sha256'] -eq $reviewHash) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'A verdict is already recorded for this architecture and design-review hash.'
    }

    # Checked after all refusals above, so no write can happen without an interactive operator.
    if ([Console]::IsInputRedirected) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Recording a review verdict requires an interactive console. Redirected input is refused.'
    }

    Write-Output '--- Review verdict request ---'
    Write-Output ('Run:                ' + $RunId)
    Write-Output ('Architecture:       version ' + $archState['version'] + ', SHA-256 ' + $archHash)
    Write-Output ('Design review:      SHA-256 ' + $reviewHash)
    Write-Output ('Verdict to record:  ' + $Verdict)
    Write-Output 'A verdict is a review result, not a human approval. G2 approval is separate.'

    $typedVerdict = Read-Host ('Type ' + $Verdict + ' to record this verdict (anything else aborts)')
    if ($typedVerdict -cne $Verdict) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Verdict not confirmed. Nothing was recorded.'
    }

    $prefixLength = [int]$config.gateRecorder.confirmationLength
    $typedPrefix = Read-Host ('Enter the first ' + $prefixLength + ' characters of the architecture SHA-256 above (case-sensitive)')
    if ($typedPrefix -cne $archHash.Substring(0, $prefixLength)) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'Hash confirmation does not match. Nothing was recorded.'
    }

    $archRecheck = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path $archParsed.Path)
    $reviewRecheck = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path $reviewParsed.Path)
    if ($archRecheck -ne $archHash -or $reviewRecheck -ne $reviewHash) {
        Stop-Sdlc -Code 'HUMAN_CONFIRMATION_FAILED' -Message 'An artifact changed during confirmation. Nothing was recorded.'
    }

    $priorRounds = 0
    if ($null -ne $existing -and $null -ne $existing['rounds_used']) { $priorRounds = [int]$existing['rounds_used'] }
    $archState['review'] = [ordered]@{
        verdict       = $Verdict
        rounds_used   = $priorRounds + 1
        bound_sha256  = $archHash
        review_sha256 = $reviewHash
    }
    Add-SdlcTraceEvent -State $state -Event ('review-recorded:' + $Verdict) -Stage ([string]$state['current_stage']) -Artifact 'architecture' -Version ([int]$archState['version'])

    if ($Verdict -eq 'PASS') {
        $state['run_status'] = 'AWAITING_APPROVAL'
        Write-Output 'Recorded PASS. Architecture is ready for G2 human approval.'
    }
    else {
        $used = [int]$state['caps']['design_revisions_used']
        $cap = [int]$config.caps.designRevisions
        if ($used -ge $cap) {
            # BLOCKED_ESCALATED (design 5.3) is stored as BLOCKED with error_code CAP_DESIGN_REVISIONS.
            $state['run_status'] = 'BLOCKED'
            $state['blocked'] = [ordered]@{
                reason      = 'Design review FAIL at the revision cap. Escalate: change requirements, write a new architecture draft, or abandon the run (design section 5.3).'
                stage       = 'design-review'
                error_code  = 'CAP_DESIGN_REVISIONS'
                recorded_at = Get-SdlcUtcNowString
            }
            Add-SdlcTraceEvent -State $state -Event 'review-cap-reached' -Stage ([string]$state['current_stage']) -Artifact 'architecture' -Version ([int]$archState['version'])
            Write-Output 'Recorded FAIL. The revision cap is reached; the run is BLOCKED for escalation.'
        }
        else {
            $state['caps']['design_revisions_used'] = $used + 1
            $state['current_stage'] = 'architecture'
            $state['run_status'] = 'IN_PROGRESS'
            $archState['approval_status'] = 'REVISION_REQUESTED'
            Write-Output ('Recorded FAIL. Architecture revision ' + ($used + 1) + ' of ' + $cap + ' is required. Use the revision instructions in design-review.md.')
        }
    }

    Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state
    exit 0
}
catch {
    exit (Resolve-SdlcExitCode -ErrorRecord $_)
}
