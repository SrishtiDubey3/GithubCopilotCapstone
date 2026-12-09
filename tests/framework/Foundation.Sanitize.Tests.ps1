Set-StrictMode -Version Latest

# Sensitive-pattern DETECTION (sanitize.ps1). Detection is not redaction and is not a guarantee of absence.
# All secret-shaped samples are synthetic, assembled from fragments at test time, and written only into disposable repositories.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:SanitizeCases = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\fixtures\sanitize-cases.json') -Raw -Encoding UTF8 | ConvertFrom-Json

function Write-SanitizeFixture {
    param([string]$RepoDir, [string]$RelativePath, [string]$Text)
    $full = Join-Path $RepoDir $RelativePath
    New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
    [System.IO.File]::WriteAllText($full, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

Describe 'Sanitize detection - synthetic sensitive patterns' {

    It 'flags every configured synthetic pattern with its rule name and line, without echoing the matched value' {
        $repo = New-SdlcTestRepo
        try {
            $failures = @()
            foreach ($case in $script:SanitizeCases.detect) {
                $secret = -join $case.parts
                $tail = $case.parts[-1]
                $rel = 'scratch\' + $case.rule + '.txt'
                Write-SanitizeFixture -RepoDir $repo -RelativePath $rel -Text ("harmless context line`n" + $secret + "`n")
                $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', $rel)
                if ($r.ExitCode -ne 3) { $failures += ($case.rule + ': expected exit 3, got ' + $r.ExitCode); continue }
                if ($r.Output -notmatch ('FINDING rule=' + [regex]::Escape($case.rule) + ' line=2')) { $failures += ($case.rule + ': expected FINDING on line 2'); continue }
                if ($r.Output.Contains($tail)) { $failures += ($case.rule + ': output echoed the matched value') }
            }
            (@($failures).Count) | Should Be 0
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'accepts benign diagnostic text and keeps it usable (no findings, exit 0)' {
        $repo = New-SdlcTestRepo
        try {
            Write-SanitizeFixture -RepoDir $repo -RelativePath 'scratch\benign.txt' -Text (($script:SanitizeCases.benign -join "`n") + "`n")
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', 'scratch\benign.txt')
            $r.ExitCode | Should Be 0
            ($r.Output -match 'OK: no configured sensitive patterns found') | Should Be $true
            ($r.Output -match 'FINDING') | Should Be $false
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'documents a known false negative: a high-entropy token without a configured prefix is not flagged' {
        $repo = New-SdlcTestRepo
        try {
            Write-SanitizeFixture -RepoDir $repo -RelativePath 'scratch\unprefixed.txt' -Text "value Zq8Wv3Lp0Xr7Tn2Ms9Kb4Hc6 end`n"
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', 'scratch\unprefixed.txt')
            $r.ExitCode | Should Be 0
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'does not modify the scanned file' {
        $repo = New-SdlcTestRepo
        try {
            $secret = -join $script:SanitizeCases.detect[0].parts
            Write-SanitizeFixture -RepoDir $repo -RelativePath 'scratch\unchanged.txt' -Text ($secret + "`n")
            $target = Join-Path $repo 'scratch\unchanged.txt'
            $before = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
            $r = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', 'scratch\unchanged.txt')
            $r.ExitCode | Should Be 3
            $after = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
            $after | Should Be $before
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }

    It 'refuses absolute paths and traversal outside the repository (exit 3)' {
        $repo = New-SdlcTestRepo
        try {
            $abs = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', 'C:\Windows\win.ini')
            $abs.ExitCode | Should Be 3
            $trav = Invoke-SdlcTestScript -RepoDir $repo -Script 'sanitize.ps1' -Arguments @('-Path', '..\..\outside.txt')
            $trav.ExitCode | Should Be 3
        } finally { Remove-SdlcTestRepo -Dir $repo }
    }
}
