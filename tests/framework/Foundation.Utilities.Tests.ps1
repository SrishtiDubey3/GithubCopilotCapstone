. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')
Import-Module (Join-Path $script:SdlcSourceRoot 'scripts\sdlc\sdlc-common.psm1') -Force

$script:Config = Read-SdlcJsonFile -Path (Join-Path $script:SdlcSourceRoot '.sdlc\config.json')

Describe 'Run ID validation' {
    It 'accepts a synthetic run ID that matches the configured pattern' {
        { Confirm-SdlcRunId -Config $script:Config -RunId '20260101-synthetic-run' } | Should Not Throw
    }
    It 'rejects empty, uppercase, traversal, whitespace, and over-length run IDs' {
        $bad = @('', 'NOT-VALID-ID', '20260101', '../escape', '20260101-has space', ('20260101-' + ('a' * 40)))
        foreach ($id in $bad) {
            { Confirm-SdlcRunId -Config $script:Config -RunId $id } | Should Throw
        }
    }
}

Describe 'Relative path safety' {
    It 'accepts a plain relative path inside the repository' {
        { Assert-SdlcRelativePath -RelativePath 'docs\synthetic.md' } | Should Not Throw
    }
    It 'rejects traversal, drive-rooted, and UNC paths' {
        $bad = @('..\outside.txt', 'docs\..\..\outside.txt', 'C:\Windows\win.ini', '\\server\share\file.txt')
        foreach ($p in $bad) {
            { Assert-SdlcRelativePath -RelativePath $p } | Should Throw
        }
    }
    It 'refuses a junction inside the base directory that points outside it' {
        $base = Join-Path $script:SdlcTempPrefix ('sdlc-test-' + [guid]::NewGuid().ToString('N'))
        $outside = Join-Path $script:SdlcTempPrefix ('sdlc-test-outside-' + [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $base | Out-Null
            New-Item -ItemType Directory -Path $outside | Out-Null
            Set-Content -LiteralPath (Join-Path $outside 'secret-free.txt') -Value 'synthetic'
            & cmd.exe /c ('mklink /J "' + (Join-Path $base 'link') + '" "' + $outside + '"') | Out-Null
            { Resolve-SdlcSafePath -BaseDirectory $base -RelativePath 'link\secret-free.txt' } | Should Throw
        }
        finally {
            if (Test-Path -LiteralPath (Join-Path $base 'link')) { cmd.exe /c ('rmdir "' + (Join-Path $base 'link') + '"') | Out-Null }
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $outside -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Protected path glob matching' {
    It 'matches a directory glob for files beneath it' {
        Test-SdlcAnyGlob -Path '.vscode/settings.json' -Globs @('.vscode/**') | Should Be $true
    }
    It 'does not match a similar-prefix sibling directory' {
        Test-SdlcAnyGlob -Path '.vscode-extra/settings.json' -Globs @('.vscode/**') | Should Be $false
    }
    It 'matches an exact protected file only, not a longer name' {
        Test-SdlcAnyGlob -Path 'docs/agent-framework-design.md' -Globs @('docs/agent-framework-design.md') | Should Be $true
        Test-SdlcAnyGlob -Path 'docs/agent-framework-design.md.bak' -Globs @('docs/agent-framework-design.md') | Should Be $false
    }
    It 'matches the run directory tree for any run' {
        Test-SdlcAnyGlob -Path '.sdlc/runs/20260101-x/evidence/a.txt' -Globs @('.sdlc/runs/**') | Should Be $true
    }
}

Describe 'Hashing and canonicalization' {
    It 'produces the known SHA-256 of the empty string' {
        Get-SdlcTextSha256 -Text '' | Should Be 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
    }
    It 'is deterministic and changes when content changes' {
        (Get-SdlcTextSha256 -Text 'synthetic line') | Should Be (Get-SdlcTextSha256 -Text 'synthetic line')
        (Get-SdlcTextSha256 -Text 'synthetic line') | Should Not Be (Get-SdlcTextSha256 -Text 'synthetic line.')
    }
    It 'canonical JSON is independent of property order' {
        $a = [pscustomobject]@{ alpha = 1; beta = 'two' }
        $b = [pscustomobject]@{ beta = 'two'; alpha = 1 }
        (ConvertTo-SdlcCanonicalJson -Value $a) | Should Be (ConvertTo-SdlcCanonicalJson -Value $b)
    }
    It 'excludes the named key from canonical JSON, so entry hashes do not include themselves' {
        $a = [pscustomobject]@{ x = 1; entry_sha256 = 'aaa' }
        $b = [pscustomobject]@{ x = 1; entry_sha256 = 'bbb' }
        (ConvertTo-SdlcCanonicalJson -Value $a -ExcludeKey 'entry_sha256') | Should Be (ConvertTo-SdlcCanonicalJson -Value $b -ExcludeKey 'entry_sha256')
    }
}

Describe 'Artifact canonical hash' {
    $dir = Join-Path $script:SdlcTempPrefix ('sdlc-test-artifact-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    $enc = New-Object System.Text.UTF8Encoding($false)
    function script:Write-SyntheticArtifact([string]$Name, [string]$Text) {
        $p = Join-Path $dir $Name
        [System.IO.File]::WriteAllText($p, $Text, $enc)
        return $p
    }
    $front = "artifact: `"requirements`"`nrun_id: `"20260101-synthetic-run`"`nversion: 1`ncontent_sha256: `"`"`n"
    $blank = "---`n" + $front + "---`nSynthetic body line.`n"
    $stamped = "---`n" + $front.Replace('content_sha256: ""', 'content_sha256: "0000000000000000000000000000000000000000000000000000000000000000"') + "---`nSynthetic body line.`n"

    It 'excludes content_sha256 from its own hash' {
        $h1 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'a1.md' $blank))
        $h2 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'a2.md' $stamped))
        $h1 | Should Be $h2
    }
    It 'changes when body content changes' {
        $h1 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'b1.md' $blank))
        $h2 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'b2.md' ($blank + 'Extra.')))
        $h1 | Should Not Be $h2
    }
    It 'normalizes CRLF and LF line endings to the same hash' {
        $h1 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'c1.md' $blank))
        $h2 = Get-SdlcArtifactHash -Parsed (Read-SdlcArtifact -Path (Write-SyntheticArtifact 'c2.md' ($blank.Replace("`n", "`r`n"))))
        $h1 | Should Be $h2
    }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'PowerShell 5.1 JSON round trip' {
    $tmp = Join-Path $script:SdlcTempPrefix ('sdlc-test-json-' + [guid]::NewGuid().ToString('N') + '.json')
    $data = [pscustomobject]@{
        empty  = @()
        single = @('only')
        multi  = @('a', 'b', 'c')
        nested = [pscustomobject]@{ inner = @(1, 2); flag = $true; none = $null }
        text   = 'synthetic caf' + [char]0x00E9 + ' ' + [char]0x2713
    }
    Write-SdlcJsonFile -Path $tmp -Data $data
    $back = Read-SdlcJsonFile -Path $tmp

    It 'keeps an empty array as an empty array' {
        @($back.empty).Count | Should Be 0
    }
    It 'keeps a single-element array as an array' {
        @($back.single).Count | Should Be 1
        $back.single[0] | Should Be 'only'
    }
    It 'keeps a multi-element array with all elements' {
        @($back.multi).Count | Should Be 3
        ($back.multi -join ',') | Should Be 'a,b,c'
    }
    It 'keeps nested objects, booleans and nulls' {
        @($back.nested.inner).Count | Should Be 2
        $back.nested.flag | Should Be $true
        $back.nested.none | Should Be $null
    }
    It 'round-trips non-ASCII text as UTF-8' {
        $back.text | Should Be $data.text
        $bytes = [System.IO.File]::ReadAllBytes($tmp)
        $decoded = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
        $decoded.Contains($data.text) | Should Be $true
    }
    It 'serializes an empty array as [] rather than null' {
        # PS 5.1 pretty-prints empty arrays across lines, so the check tolerates whitespace.
        $raw = [System.IO.File]::ReadAllText($tmp)
        ($raw -match '"empty":\s*\[\s*\]') | Should Be $true
        ($raw -match '"empty":\s*null') | Should Be $false
    }
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
}

Describe 'Git changed-path listing (path-list regression)' {
    $repo = New-SdlcTestRepo
    try {
        Import-SdlcTestModule -RepoDir $repo
        It 'returns zero paths when nothing has changed' {
            @(Get-SdlcGitChangedPaths -RepoRoot $repo).Count | Should Be 0
        }
        It 'returns each of several untracked paths as a separate string' {
            Set-Content -LiteralPath (Join-Path $repo 'alpha.txt') -Value 'synthetic'
            Set-Content -LiteralPath (Join-Path $repo 'beta.txt') -Value 'synthetic'
            $paths = @(Get-SdlcGitChangedPaths -RepoRoot $repo)
            $paths.Count | Should Be 2
            $paths[0] | Should BeOfType ([string])
            ($paths -join ',') | Should Be 'alpha.txt,beta.txt'
        }
        It 'lists staged paths as separate strings' {
            & git -C $repo add -A
            $staged = @(Get-SdlcStagedPaths -RepoRoot $repo)
            $staged.Count | Should Be 2
            $staged[0] | Should BeOfType ([string])
        }
    }
    finally { Remove-SdlcTestRepo -Dir $repo }
}
