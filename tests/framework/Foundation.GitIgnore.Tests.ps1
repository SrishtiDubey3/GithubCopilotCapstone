Set-StrictMode -Version Latest

# Git ignore behavior (design §9.4) checked in a disposable repository that holds a copy of the real .gitignore.
# The real repository is only read here (read-only git queries and a hash of .mcp.json); nothing is staged or changed.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:Deliverables = @(
    'requirements.md', 'architecture.md', 'design-review.md', 'impl-plan.md',
    'implementation-log.md', 'code-review.md', 'verification-report.md', 'pr-description.md'
)

$script:InternalPaths = @(
    '.sdlc/runs/20260101-synthetic-run/run-state.json',
    '.sdlc/runs/20260101-synthetic-run/approvals.json',
    '.sdlc/runs/20260101-synthetic-run/history/requirements.v1.md',
    '.sdlc/runs/20260101-synthetic-run/evidence/snapshot-x.manifest',
    '.sdlc/runs/20260101-synthetic-run/evidence/raw/response.json',
    '.sdlc/runs/20260101-synthetic-run/notes.log',
    '.sdlc/runs/20260101-synthetic-run/scratch.tmp',
    '.sdlc/runs/20260101-synthetic-run/backup.bak',
    '.sdlc/local-only/notes.md'
)

function Write-IgnoreFixture {
    param([string]$RepoDir, [string]$RelativePath)
    $full = Join-Path $RepoDir ($RelativePath.Replace('/', '\'))
    New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
    [System.IO.File]::WriteAllText($full, "synthetic`n", (New-Object System.Text.UTF8Encoding($false)))
}

function Test-GitIgnored {
    param([string]$RepoDir, [string]$RelativePath)
    & git -C $RepoDir check-ignore -q -- $RelativePath
    return ($LASTEXITCODE -eq 0)
}

Describe 'Git ignore - deliverables and internal state' {

    It 'keeps all eight deliverables trackable (not ignored) inside a date-prefixed run directory' {
        $repo = New-SdlcTestRepo
        try {
            foreach ($d in $script:Deliverables) {
                $rel = '.sdlc/runs/20260101-synthetic-run/' + $d
                Write-IgnoreFixture -RepoDir $repo -RelativePath $rel
                (Test-GitIgnored -RepoDir $repo -RelativePath $rel) | Should Be $false
            }
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'ignores internal run state, approvals, history, evidence, raw responses, logs, and temporary files' {
        $repo = New-SdlcTestRepo
        try {
            foreach ($p in $script:InternalPaths) {
                Write-IgnoreFixture -RepoDir $repo -RelativePath $p
                (Test-GitIgnored -RepoDir $repo -RelativePath $p) | Should Be $true
            }
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'ignores deliverable filenames outside a date-prefixed run directory' {
        $repo = New-SdlcTestRepo
        try {
            foreach ($rel in @('.sdlc/runs/requirements.md', '.sdlc/runs/sample-run/requirements.md')) {
                Write-IgnoreFixture -RepoDir $repo -RelativePath $rel
                (Test-GitIgnored -RepoDir $repo -RelativePath $rel) | Should Be $true
            }
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'stages only the eight deliverables when all paths are present, without any force-add' {
        $repo = New-SdlcTestRepo
        try {
            $runDir = '.sdlc/runs/20260101-synthetic-run/'
            foreach ($d in $script:Deliverables) { Write-IgnoreFixture -RepoDir $repo -RelativePath ($runDir + $d) }
            foreach ($p in $script:InternalPaths) { Write-IgnoreFixture -RepoDir $repo -RelativePath $p }
            & git -C $repo add -A
            $staged = @(& git -C $repo diff --cached --name-only)
            $stagedRuns = @($staged | Where-Object { $_ -like '.sdlc/runs/*' })
            $stagedRuns.Count | Should Be 8
            foreach ($d in $script:Deliverables) { ($stagedRuns -contains ($runDir + $d)) | Should Be $true }
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}

Describe 'MCP configuration integrity (read-only check of the real repository)' {

    It 'keeps .mcp.json untracked and unmodified (SHA-256 baseline recorded in Batch 1C)' {
        $root = $script:SdlcSourceRoot
        $tracked = & git -C $root ls-files -- .mcp.json
        @($tracked).Count | Should Be 0
        (Get-FileHash -LiteralPath (Join-Path $root '.mcp.json') -Algorithm SHA256).Hash | Should Be 'F57E85D500765A2B5BEDC7510AB0687451DA3A606D63E14F02A3317948C91E6E'
    }
}
