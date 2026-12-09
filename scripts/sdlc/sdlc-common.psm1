#Requires -Version 5.1
# Shared utilities for the Agentic SDLC framework (Batch 1B).
# Contracts: docs/agent-framework-design.md sections 7, 8, 9. Configuration: .sdlc/config.json.
# Scripts that import this module must call Resolve-SdlcExitCode in their top-level catch block.

Set-StrictMode -Version Latest

$script:ModuleDirectory = $PSScriptRoot
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:ExitCodes = @{
    OK                        = 0
    CONTRACT_FAILED           = 1
    INVALID_INPUT             = 2
    UNSAFE_REFUSED            = 3
    GIT_ERROR                 = 4
    HUMAN_CONFIRMATION_FAILED = 5
    DEFERRED_NOT_IMPLEMENTED  = 6
    INTERNAL_ERROR            = 9
}

# Pattern-based sanitization rules. Matches are reported by rule name and line number only.
# These rules cannot guarantee removal of every possible secret (design section 10.4).
$script:SensitivePatterns = @(
    @{ Name = 'email-address';            Pattern = '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' },
    @{ Name = 'bearer-token';             Pattern = '\bBearer\s+[A-Za-z0-9._~+/-]{8,}=*' },
    @{ Name = 'authorization-header';     Pattern = '\bAuthorization\s*:' },
    @{ Name = 'github-token';             Pattern = '\bgh[pousr]_[A-Za-z0-9]{20,}' },
    @{ Name = 'github-fine-grained-token'; Pattern = '\bgithub_pat_[A-Za-z0-9_]{20,}' },
    @{ Name = 'secret-key-prefix';        Pattern = '\bsk-[A-Za-z0-9_-]{20,}' },
    @{ Name = 'aws-access-key-id';        Pattern = '\bAKIA[0-9A-Z]{16}\b' },
    @{ Name = 'slack-token';              Pattern = '\bxox[abposr]-[A-Za-z0-9-]{10,}' },
    @{ Name = 'private-key-block';        Pattern = '-----BEGIN [A-Z ]*PRIVATE KEY-----' },
    @{ Name = 'credentials-in-url';       Pattern = '[A-Za-z][A-Za-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@' },
    @{ Name = 'credential-assignment';    Pattern = '\b(password|passwd|secret|api[_-]?key|access[_-]?token|token)\s*[:=]\s*[^\s<]{4,}' },
    @{ Name = 'uuid-identifier';          Pattern = '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b' }
)

function Get-SdlcExitCode {
    param([Parameter(Mandatory = $true)][string]$Name)
    if ($script:ExitCodes.ContainsKey($Name)) { return [int]$script:ExitCodes[$Name] }
    return [int]$script:ExitCodes['INTERNAL_ERROR']
}

function New-SdlcFailure {
    param([Parameter(Mandatory = $true)][string]$Code, [Parameter(Mandatory = $true)][string]$Message)
    $ex = New-Object System.InvalidOperationException($Message)
    $ex.Data['SdlcCode'] = $Code
    return $ex
}

function Stop-Sdlc {
    param([Parameter(Mandatory = $true)][string]$Code, [Parameter(Mandatory = $true)][string]$Message)
    throw (New-SdlcFailure -Code $Code -Message $Message)
}

function Resolve-SdlcExitCode {
    # Writes a sanitized one-line message and returns the exit code. Unknown exceptions are not echoed.
    param([Parameter(Mandatory = $true)]$ErrorRecord)
    $ex = $ErrorRecord.Exception
    $code = 'INTERNAL_ERROR'
    $message = 'Unexpected internal error. Details were suppressed to avoid logging sensitive data.'
    if ($ex.Data.Contains('SdlcCode')) {
        $code = [string]$ex.Data['SdlcCode']
        $message = $ex.Message
    }
    [Console]::Error.WriteLine("SDLC $code`: $message")
    return (Get-SdlcExitCode -Name $code)
}

function Test-SdlcSamePath {
    param([string]$First, [string]$Second)
    $a = [System.IO.Path]::GetFullPath($First).TrimEnd('\')
    $b = [System.IO.Path]::GetFullPath($Second).TrimEnd('\')
    return [string]::Equals($a, $b, [System.StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-SdlcProcessArgument {
    param([string]$Argument)
    if ($Argument -eq '' -or $Argument -match '[\s"]') {
        return '"' + $Argument.Replace('"', '\"') + '"'
    }
    return $Argument
}

function Invoke-SdlcGit {
    # Runs git with an argument array. Returns ExitCode, Stdout, and Stderr. Stderr is never logged.
    param([Parameter(Mandatory = $true)][string]$RepoRoot, [Parameter(Mandatory = $true)][string[]]$Arguments)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'git'
    $psi.Arguments = (@($Arguments | ForEach-Object { ConvertTo-SdlcProcessArgument -Argument ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $RepoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git executable could not be started.'
    }
    $errTask = $proc.StandardError.ReadToEndAsync()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $stderr = $errTask.Result
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; Stdout = $stdout; Stderr = $stderr }
}

function Get-SdlcRepoRoot {
    # The module lives at <root>\scripts\sdlc. The root must match the Git top-level directory.
    $root = [System.IO.Path]::GetFullPath((Join-Path $script:ModuleDirectory '..\..'))
    $top = Invoke-SdlcGit -RepoRoot $root -Arguments @('rev-parse', '--show-toplevel')
    if ($top.ExitCode -ne 0) { Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git repository root could not be resolved.' }
    $gitRoot = [System.IO.Path]::GetFullPath($top.Stdout.Trim().Replace('/', '\'))
    if (-not (Test-SdlcSamePath -First $root -Second $gitRoot)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Script location does not match the Git repository root.'
    }
    return $root
}

function Assert-SdlcRelativePath {
    param([AllowNull()][string]$RelativePath)
    if ([string]::IsNullOrWhiteSpace($RelativePath)) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Path is empty.' }
    $control = [char[]]@(0..31 | ForEach-Object { [char]$_ })
    if ($RelativePath.IndexOfAny($control) -ge 0) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Path contains control characters.' }
    if ($RelativePath -match '^[A-Za-z]:' -or $RelativePath.StartsWith('\') -or $RelativePath.StartsWith('/')) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Absolute or drive-relative paths are refused.'
    }
    foreach ($segment in ($RelativePath -split '[\\/]')) {
        if ($segment -eq '' -or $segment -eq '.' -or $segment -eq '..') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Empty, current-directory, or parent-directory segments are refused.'
        }
        if ($segment -match '[:*?"<>|]') { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Path contains invalid characters.' }
        if ($segment.EndsWith('.') -or $segment.EndsWith(' ')) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Segments ending in dot or space are refused.' }
        if ($segment -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Reserved device names are refused.'
        }
    }
}

function Resolve-SdlcSafePath {
    # Returns the full path only if it stays inside BaseDirectory and contains no reparse points.
    param([Parameter(Mandatory = $true)][string]$BaseDirectory, [Parameter(Mandatory = $true)][string]$RelativePath)
    Assert-SdlcRelativePath -RelativePath $RelativePath
    $base = [System.IO.Path]::GetFullPath($BaseDirectory).TrimEnd('\')
    $rel = $RelativePath.Replace('/', '\')
    $full = [System.IO.Path]::GetFullPath((Join-Path $base $rel))
    if (-not $full.StartsWith($base + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Path resolves outside the authorized directory.'
    }
    $current = $base
    foreach ($segment in $rel.Split('\')) {
        $current = Join-Path $current $segment
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Reparse points and symbolic links are refused.'
            }
        }
    }
    return $full
}

function Get-SdlcRelativeGitPath {
    # Converts a repository-relative path with backslashes to the forward-slash form used by Git and config globs.
    param([string]$RelativePath)
    return $RelativePath.Replace('\', '/')
}

function ConvertFrom-SdlcGlob {
    # Converts a simple glob (*, **, ?) to an anchored regex that uses forward slashes.
    param([Parameter(Mandatory = $true)][string]$Glob)
    $g = $Glob.Replace('\', '/')
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('^')
    $i = 0
    while ($i -lt $g.Length) {
        $c = $g[$i]
        if ($c -eq '*') {
            if (($i + 1) -lt $g.Length -and $g[$i + 1] -eq '*') {
                if (($i + 2) -lt $g.Length -and $g[$i + 2] -eq '/') {
                    [void]$sb.Append('(?:.*/)?')
                    $i += 3
                } else {
                    [void]$sb.Append('.*')
                    $i += 2
                }
            } else {
                [void]$sb.Append('[^/]*')
                $i++
            }
        } elseif ($c -eq '?') {
            [void]$sb.Append('[^/]')
            $i++
        } else {
            [void]$sb.Append([regex]::Escape([string]$c))
            $i++
        }
    }
    [void]$sb.Append('$')
    return $sb.ToString()
}

function Test-SdlcAnyGlob {
    param([string]$Path, $Globs)
    $normalized = $Path.Replace('\', '/')
    foreach ($glob in @($Globs)) {
        if ($normalized -cmatch (ConvertFrom-SdlcGlob -Glob ([string]$glob))) { return $true }
    }
    return $false
}

function Get-SdlcSha256Hex {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-SdlcTextSha256 {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    return Get-SdlcSha256Hex -Bytes ($script:Utf8NoBom.GetBytes($Text))
}

function Get-SdlcFileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    return Get-SdlcSha256Hex -Bytes ([System.IO.File]::ReadAllBytes($Path))
}

function Get-SdlcUtcNowString {
    return [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Read-SdlcUtf8Text {
    # Strict UTF-8 decoding. A leading byte order mark is removed.
    param([Parameter(Mandatory = $true)][string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $text = $enc.GetString($bytes)
    } catch {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('File is not valid UTF-8: ' + (Split-Path -Leaf $Path))
    }
    if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) { $text = $text.Substring(1) }
    return $text
}

function ConvertTo-SdlcLf {
    param([AllowEmptyString()][string]$Text)
    return $Text.Replace("`r`n", "`n").Replace("`r", "`n")
}

function Add-SdlcJsonString {
    param([System.Text.StringBuilder]$Builder, [string]$Text)
    [void]$Builder.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -eq 34) { [void]$Builder.Append('\"') }
        elseif ($code -eq 92) { [void]$Builder.Append('\\') }
        elseif ($code -eq 8) { [void]$Builder.Append('\b') }
        elseif ($code -eq 12) { [void]$Builder.Append('\f') }
        elseif ($code -eq 10) { [void]$Builder.Append('\n') }
        elseif ($code -eq 13) { [void]$Builder.Append('\r') }
        elseif ($code -eq 9) { [void]$Builder.Append('\t') }
        elseif ($code -lt 32) { [void]$Builder.Append(('\u{0:x4}' -f $code)) }
        else { [void]$Builder.Append($ch) }
    }
    [void]$Builder.Append('"')
}

function Add-SdlcCanonicalValue {
    param([System.Text.StringBuilder]$Builder, [AllowNull()]$Value, [string]$ExcludeKey = $null)
    if ($null -eq $Value) { [void]$Builder.Append('null'); return }
    if ($Value -is [string]) { Add-SdlcJsonString -Builder $Builder -Text $Value; return }
    if ($Value -is [bool]) {
        if ($Value) { [void]$Builder.Append('true') } else { [void]$Builder.Append('false') }
        return
    }
    if ($Value -is [int] -or $Value -is [long]) {
        [void]$Builder.Append($Value.ToString([System.Globalization.CultureInfo]::InvariantCulture))
        return
    }
    $pairs = @{}
    if ($Value -is [System.Collections.IDictionary]) {
        foreach ($k in $Value.Keys) { $pairs[[string]$k] = $Value[$k] }
    } elseif ($Value -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $Value.PSObject.Properties) { $pairs[[string]$p.Name] = $p.Value }
    } elseif ($Value -is [System.Collections.IEnumerable]) {
        [void]$Builder.Append('[')
        $first = $true
        foreach ($item in $Value) {
            if (-not $first) { [void]$Builder.Append(',') }
            Add-SdlcCanonicalValue -Builder $Builder -Value $item
            $first = $false
        }
        [void]$Builder.Append(']')
        return
    } else {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported value type in canonical JSON.'
    }
    $keys = New-Object System.Collections.Generic.List[string]
    foreach ($k in $pairs.Keys) {
        if ($null -ne $ExcludeKey -and $k -eq $ExcludeKey) { continue }
        $keys.Add([string]$k)
    }
    $keyArray = $keys.ToArray()
    [Array]::Sort($keyArray, [System.StringComparer]::Ordinal)
    [void]$Builder.Append('{')
    $first = $true
    foreach ($k in $keyArray) {
        if (-not $first) { [void]$Builder.Append(',') }
        Add-SdlcJsonString -Builder $Builder -Text $k
        [void]$Builder.Append(':')
        Add-SdlcCanonicalValue -Builder $Builder -Value $pairs[$k]
        $first = $false
    }
    [void]$Builder.Append('}')
}

function ConvertTo-SdlcCanonicalJson {
    # SDLC-ARTIFACT-V1 canonical JSON: no whitespace, keys sorted ordinally at every level, array order kept.
    # ExcludeKey removes one top-level key (used for entry_sha256).
    param([AllowNull()]$Value, [string]$ExcludeKey = $null)
    $sb = New-Object System.Text.StringBuilder
    Add-SdlcCanonicalValue -Builder $sb -Value $Value -ExcludeKey $ExcludeKey
    return $sb.ToString()
}

function ConvertTo-SdlcOrdered {
    # Converts ConvertFrom-Json output into ordered dictionaries and arrays so it can be modified and rewritten.
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $o = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) { $o[$p.Name] = ConvertTo-SdlcOrdered -Value $p.Value }
        return $o
    }
    if ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [string])) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { [void]$list.Add((ConvertTo-SdlcOrdered -Value $item)) }
        return , $list.ToArray()
    }
    return $Value
}

function Write-SdlcTextAtomic {
    # Writes UTF-8 without BOM through a temporary file in the same directory, then replaces or moves it.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Text)
    $dir = Split-Path -Parent $Path
    $tmp = Join-Path $dir ('.' + [guid]::NewGuid().ToString('N') + '.tmp')
    # PS 5.1 rejects a null backup argument to File.Replace, so a temporary backup path is supplied and removed.
    $backup = Join-Path $dir ('.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($tmp, $Text, $script:Utf8NoBom)
        if (Test-Path -LiteralPath $Path) {
            [System.IO.File]::Replace($tmp, $Path, $backup)
        } else {
            [System.IO.File]::Move($tmp, $Path)
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp }
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
    }
}

function Read-SdlcJsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message ('Required file not found: ' + (Split-Path -Leaf $Path))
    }
    $text = Read-SdlcUtf8Text -Path $Path
    try {
        $data = ConvertFrom-Json -InputObject $text
    } catch {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ('Malformed JSON: ' + (Split-Path -Leaf $Path))
    }
    return $data
}

function Write-SdlcJsonFile {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)]$Data)
    $json = ConvertTo-Json -InputObject $Data -Depth 32
    Write-SdlcTextAtomic -Path $Path -Text ($json + "`n")
}

function Get-SdlcFindingObject {
    param([string]$Severity, [string]$Code, [string]$Artifact, [string]$Message)
    return [pscustomobject]@{ Severity = $Severity; Code = $Code; Artifact = $Artifact; Message = $Message }
}

function Confirm-SdlcConfig {
    # Structural check of the configuration. Fails closed when a required section is missing or malformed.
    param([Parameter(Mandatory = $true)][string]$RepoRoot)
    $path = Join-Path $RepoRoot '.sdlc\config.json'
    $config = Read-SdlcJsonFile -Path $path
    foreach ($key in @('frameworkVersion', 'designRevision', 'runs', 'artifacts', 'stages', 'gates', 'gateRecorder', 'caps', 'snapshot', 'paths')) {
        if ($null -eq $config.PSObject.Properties[$key]) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ("Configuration is missing section '" + $key + "'.")
        }
    }
    $artifacts = @($config.artifacts)
    if ($artifacts.Count -ne 8) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Configuration must define exactly eight artifacts.' }
    $names = @($artifacts | ForEach-Object { [string]$_.name })
    if (@($names | Select-Object -Unique).Count -ne 8) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact names must be unique.' }
    foreach ($a in $artifacts) {
        if ([string]::IsNullOrEmpty([string]$a.file) -or $null -eq $a.dependsOn) {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Each artifact needs a file and dependsOn list.'
        }
        foreach ($dep in @($a.dependsOn)) {
            if ($names -notcontains [string]$dep) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact dependency is undefined.' }
        }
    }
    if ([int]$config.gateRecorder.confirmationLength -ne 12) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Hash confirmation length must be 12.'
    }
    if (@($config.snapshot.codeScope.exclude).Count -eq 0 -and $null -eq $config.snapshot.codeScope.include) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Snapshot code scope is malformed.'
    }
    return $config
}

function Get-SdlcArtifactConfig {
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$Name)
    $match = @($Config.artifacts | Where-Object { [string]$_.name -eq $Name })
    if ($match.Count -ne 1) { Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Unknown artifact name.' }
    return $match[0]
}

function Get-SdlcCheckpointArtifact {
    # Maps a gate identifier to its artifact using the stage definitions. Returns $null when unmapped.
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$Checkpoint)
    foreach ($stage in @($Config.stages)) {
        if (@($stage.gates) -contains $Checkpoint) { return [string]$stage.artifact }
    }
    return $null
}

function Test-SdlcGateKnown {
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$Checkpoint)
    return (@($Config.gates.PSObject.Properties.Name) -contains $Checkpoint)
}

function Confirm-SdlcRunId {
    param([Parameter(Mandatory = $true)]$Config, [AllowNull()][string]$RunId)
    if ([string]::IsNullOrEmpty($RunId) -or $RunId -match '[\r\n]') {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Run ID is invalid.'
    }
    if ($RunId.Length -gt [int]$Config.runs.runIdMaxLength -or -not ($RunId -cmatch [string]$Config.runs.runIdPattern)) {
        Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Run ID does not match the configured pattern.'
    }
}

function Get-SdlcRunDirectory {
    param([Parameter(Mandatory = $true)][string]$RepoRoot, [Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$RunId)
    Confirm-SdlcRunId -Config $Config -RunId $RunId
    $runsRelative = ([string]$Config.runs.rootDirectory).Replace('/', '\')
    return Resolve-SdlcSafePath -BaseDirectory $RepoRoot -RelativePath ($runsRelative + '\' + $RunId)
}

function Read-SdlcRunState {
    param([Parameter(Mandatory = $true)][string]$RunDirectory)
    return Read-SdlcJsonFile -Path (Join-Path $RunDirectory 'run-state.json')
}

function New-SdlcRunState {
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$RunId, [Parameter(Mandatory = $true)][string]$BaseSha)
    $now = Get-SdlcUtcNowString
    $artifacts = [ordered]@{}
    foreach ($a in @($Config.artifacts)) {
        $artifacts[[string]$a.name] = [ordered]@{
            version         = 1
            content_sha256  = $null
            approval_status = 'DRAFT'
            depends_on      = @()
        }
    }
    return [ordered]@{
        run_id        = $RunId
        base_sha      = $BaseSha
        current_stage = 'requirements'
        run_status    = 'IN_PROGRESS'
        created_at    = $now
        updated_at    = $now
        caps          = [ordered]@{
            design_revisions       = [int]$Config.caps.designRevisions
            code_review_rounds     = [int]$Config.caps.codeReviewRounds
            design_revisions_used  = 0
            code_review_rounds_used = 0
            verification_remediation_cycles       = [int]$Config.caps.verificationRemediationCycles
            verification_remediation_cycles_used  = 0
            verification_remediation_keys         = @()
        }
        artifacts     = $artifacts
        commit        = [ordered]@{ status = 'NOT_COMMITTED'; sha = $null }
        snapshot      = [ordered]@{ snapshot_id = $null; computed_at = $null }
        trace         = @([ordered]@{ at = $now; event = 'run-initialized'; stage = 'requirements' })
    }
}

function Add-SdlcTraceEvent {
    param([Parameter(Mandatory = $true)]$State, [Parameter(Mandatory = $true)][string]$Event, [Parameter(Mandatory = $true)][string]$Stage, [string]$Artifact = $null, $Version = $null)
    $list = New-Object System.Collections.ArrayList
    foreach ($t in @($State['trace'])) { [void]$list.Add($t) }
    $entry = [ordered]@{ at = Get-SdlcUtcNowString; event = $Event; stage = $Stage }
    if ($null -ne $Artifact) { $entry['artifact'] = $Artifact }
    if ($null -ne $Version) { $entry['version'] = [int]$Version }
    [void]$list.Add($entry)
    $State['trace'] = $list.ToArray()
    $State['updated_at'] = Get-SdlcUtcNowString
}

function ConvertFrom-SdlcScalar {
    # Restricted scalar parser for front matter: quoted strings, plain scalars, [] and simple flow lists, inline comments.
    param([AllowEmptyString()][string]$Raw)
    $v = $Raw.Trim()
    if ($v.StartsWith('"')) {
        $sb = New-Object System.Text.StringBuilder
        $i = 1
        while ($true) {
            if ($i -ge $v.Length) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unterminated double-quoted front matter value.' }
            $c = $v[$i]
            if ($c -eq '\') {
                if (($i + 1) -ge $v.Length) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Invalid escape in front matter.' }
                $n = $v[$i + 1]
                if ($n -eq 'n') { [void]$sb.Append("`n") } elseif ($n -eq 't') { [void]$sb.Append("`t") } else { [void]$sb.Append($n) }
                $i += 2
                continue
            }
            if ($c -eq '"') { break }
            [void]$sb.Append($c)
            $i++
        }
        $rest = $v.Substring($i + 1).Trim()
        if ($rest -ne '' -and -not $rest.StartsWith('#')) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported text after front matter value.' }
        return $sb.ToString()
    }
    if ($v.StartsWith("'")) {
        $sb = New-Object System.Text.StringBuilder
        $i = 1
        while ($true) {
            if ($i -ge $v.Length) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unterminated single-quoted front matter value.' }
            if ($v[$i] -eq "'") {
                if (($i + 1) -lt $v.Length -and $v[$i + 1] -eq "'") { [void]$sb.Append("'"); $i += 2; continue }
                break
            }
            [void]$sb.Append($v[$i])
            $i++
        }
        $rest = $v.Substring($i + 1).Trim()
        if ($rest -ne '' -and -not $rest.StartsWith('#')) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported text after front matter value.' }
        return $sb.ToString()
    }
    $hash = $v.IndexOf(' #')
    if ($hash -ge 0) { $v = $v.Substring(0, $hash).Trim() }
    if ($v -eq '' -or $v -eq '~' -or $v -eq 'null') { return $null }
    if ($v -eq 'true') { return $true }
    if ($v -eq 'false') { return $false }
    if ($v -match '^-?[0-9]+$') { return [int]$v }
    if ($v -eq '[]') { return , @() }
    if ($v.StartsWith('[') -and $v.EndsWith(']')) {
        $inner = $v.Substring(1, $v.Length - 2).Trim()
        $items = New-Object System.Collections.ArrayList
        foreach ($part in $inner.Split(',')) { [void]$items.Add((ConvertFrom-SdlcScalar -Raw $part)) }
        return , $items.ToArray()
    }
    return $v
}

function ConvertFrom-SdlcListBlock {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()]$Items)
    $list = New-Object System.Collections.ArrayList
    $current = $null
    foreach ($line in @($Items)) {
        if ($line -match '^  - (.*)$') {
            $content = $Matches[1]
            if (-not $content.StartsWith('"') -and -not $content.StartsWith("'") -and $content -match '^([A-Za-z_][A-Za-z0-9_]*):(.*)$') {
                $key = $Matches[1]
                $raw = $Matches[2]
                $current = [ordered]@{}
                [void]$list.Add($current)
                $current[$key] = ConvertFrom-SdlcScalar -Raw $raw
            } else {
                $current = $null
                [void]$list.Add((ConvertFrom-SdlcScalar -Raw $content))
            }
        } elseif ($null -ne $current -and $line -match '^    ([A-Za-z_][A-Za-z0-9_]*):(.*)$') {
            $key = $Matches[1]
            $raw = $Matches[2]
            if ($current.Contains($key)) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Duplicate key in front matter list item.' }
            $current[$key] = ConvertFrom-SdlcScalar -Raw $raw
        } else {
            Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported list layout in front matter.'
        }
    }
    return , $list.ToArray()
}

function ConvertFrom-SdlcFrontMatterBlock {
    param([AllowEmptyCollection()]$Lines)
    $items = @($Lines | Where-Object { $_.Trim() -ne '' })
    if ($items.Count -eq 0) { return $null }
    if ($items[0] -match '^  -( |$)') { return , (ConvertFrom-SdlcListBlock -Items $items) }
    $map = [ordered]@{}
    foreach ($line in $items) {
        if ($line -notmatch '^  ([A-Za-z_][A-Za-z0-9_]*):(.*)$') { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported nested front matter.' }
        $key = $Matches[1]
        $raw = $Matches[2]
        if ($map.Contains($key)) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Duplicate key in front matter.' }
        $map[$key] = ConvertFrom-SdlcScalar -Raw $raw
    }
    return , $map
}

function ConvertFrom-SdlcFrontMatter {
    # Restricted front matter parser: top-level scalars, one-level maps, scalar lists, and lists of maps.
    param([AllowEmptyString()][string]$Text)
    $result = [ordered]@{}
    $lines = @($Text -split "`n")
    $i = 0
    while ($i -lt $lines.Count) {
        $line = $lines[$i]
        $i++
        if ($line.Trim() -eq '' -or $line.StartsWith('#')) { continue }
        if ($line.StartsWith(' ')) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unexpected indentation in front matter.' }
        if ($line -notmatch '^([A-Za-z_][A-Za-z0-9_]*):(.*)$') { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Unsupported front matter line.' }
        $key = $Matches[1]
        $raw = $Matches[2]
        if ($result.Contains($key)) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Duplicate front matter key.' }
        $value = $raw.Trim()
        if ($value -eq '' -or $value.StartsWith('#')) {
            $block = New-Object System.Collections.ArrayList
            while ($i -lt $lines.Count -and ($lines[$i].StartsWith(' ') -or $lines[$i].Trim() -eq '')) {
                [void]$block.Add($lines[$i])
                $i++
            }
            $result[$key] = ConvertFrom-SdlcFrontMatterBlock -Lines $block
        } else {
            $result[$key] = ConvertFrom-SdlcScalar -Raw $value
        }
    }
    return $result
}

function Get-SdlcNormalizedBody {
    param([AllowEmptyString()][string]$Raw)
    $b = $Raw
    if ($b.StartsWith("`n")) { $b = $b.Substring(1) }
    return $b.TrimEnd([char]10) + "`n"
}

function Read-SdlcArtifact {
    # Parses an artifact file. Returns FrontMatter (ordered), Body (normalized), BodyRaw, and FrontMatterText.
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-Sdlc -Code 'INVALID_INPUT' -Message ('Artifact file not found: ' + (Split-Path -Leaf $Path)) }
    $text = ConvertTo-SdlcLf -Text (Read-SdlcUtf8Text -Path $Path)
    if (-not $text.StartsWith("---`n")) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact front matter is missing.' }
    $rest = $text.Substring(4)
    $close = $rest.IndexOf("`n---`n")
    if ($close -lt 0) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Artifact front matter is not closed.' }
    $fmText = $rest.Substring(0, $close)
    $bodyRaw = $rest.Substring($close + 5)
    $frontMatter = ConvertFrom-SdlcFrontMatter -Text $fmText
    return [pscustomobject]@{
        Path            = $Path
        FrontMatter     = $frontMatter
        FrontMatterText = $fmText
        BodyRaw         = $bodyRaw
        Body            = (Get-SdlcNormalizedBody -Raw $bodyRaw)
    }
}

function Get-SdlcArtifactHash {
    # SDLC-ARTIFACT-V1: canonical front matter without content_sha256, then the normalized body.
    param([Parameter(Mandatory = $true)]$Parsed)
    $fm = [ordered]@{}
    foreach ($k in $Parsed.FrontMatter.Keys) {
        if ($k -ne 'content_sha256') { $fm[$k] = $Parsed.FrontMatter[$k] }
    }
    $json = ConvertTo-SdlcCanonicalJson -Value $fm
    return Get-SdlcTextSha256 -Text ('SDLC-ARTIFACT-V1' + "`n" + $json + "`n" + $Parsed.Body)
}

function Write-SdlcStampedArtifact {
    # Replaces only the single content_sha256 front matter line. The body is written in normalized form.
    param([Parameter(Mandatory = $true)]$Parsed, [Parameter(Mandatory = $true)][string]$Hash)
    $lines = @($Parsed.FrontMatterText -split "`n")
    $matchIndex = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^content_sha256:') { $matchIndex += $i }
    }
    if ($matchIndex.Count -ne 1) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Front matter must contain exactly one content_sha256 line.' }
    $lines[$matchIndex[0]] = 'content_sha256: "' + $Hash + '"'
    $text = '---' + "`n" + ($lines -join "`n") + "`n---`n" + $Parsed.Body
    Write-SdlcTextAtomic -Path $Parsed.Path -Text $text
}

function Get-SdlcEntryHash {
    param([Parameter(Mandatory = $true)]$Entry)
    return Get-SdlcTextSha256 -Text (ConvertTo-SdlcCanonicalJson -Value $Entry -ExcludeKey 'entry_sha256')
}

function Read-SdlcLedger {
    param([Parameter(Mandatory = $true)][string]$RunDirectory, [Parameter(Mandatory = $true)][string]$RunId)
    $path = Join-Path $RunDirectory 'approvals.json'
    if (-not (Test-Path -LiteralPath $path)) {
        return [pscustomobject]@{ run_id = $RunId; entries = @() }
    }
    return Read-SdlcJsonFile -Path $path
}

function Test-SdlcLedger {
    # Checks shape, enumerations, previous-entry chain, and entry hashes. Returns a list of findings.
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)]$Ledger, [Parameter(Mandatory = $true)][string]$RunId)
    $findings = New-Object System.Collections.ArrayList
    $allowedFields = @('checkpoint', 'artifact', 'version', 'content_sha256', 'dependency_hashes', 'decision', 'decided_at', 'operator', 'comment', 'previous_entry_sha256', 'entry_sha256', 'task_id', 'task_section_sha256', 'snapshot_id', 'file_manifest', 'test_section_sha256')
    $artifactNames = @($Config.artifacts | ForEach-Object { [string]$_.name })
    if ([string]$Ledger.run_id -ne $RunId) {
        [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_RUN_MISMATCH' -Artifact '' -Message 'Approval ledger run ID does not match the run.'))
    }
    $previous = $null
    $index = 0
    foreach ($e in @($Ledger.entries)) {
        $label = 'entry ' + $index
        foreach ($p in $e.PSObject.Properties.Name) {
            if ($allowedFields -notcontains $p) {
                [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_FIELD_UNKNOWN' -Artifact $label -Message 'Approval entry contains an unknown field.'))
            }
        }
        if (-not (Test-SdlcGateKnown -Config $Config -Checkpoint ([string]$e.checkpoint))) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_CHECKPOINT' -Artifact $label -Message 'Approval entry uses an unknown checkpoint.'))
        }
        if ([string]$e.checkpoint -eq 'G4') {
            $taskId = if ($e.PSObject.Properties['task_id']) { [string]$e.task_id } else { '' }
            $sectionHash = if ($e.PSObject.Properties['task_section_sha256']) { [string]$e.task_section_sha256 } else { '' }
            $snapshotId = if ($e.PSObject.Properties['snapshot_id']) { [string]$e.snapshot_id } else { '' }
            if ($taskId -cnotmatch '^TASK-[0-9]{3}$' -or $sectionHash -notmatch '^[0-9a-f]{64}$' -or $snapshotId -notmatch '^[0-9a-f]{64}$') {
                [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_TASK' -Artifact $label -Message 'G4 entry must carry a valid task ID, task section hash, and snapshot ID.'))
            }
            $manifestItems = if ($e.PSObject.Properties['file_manifest']) { @($e.file_manifest) } else { $null }
            $manifestOk = $null -ne $manifestItems
            if ($manifestOk) {
                $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
                foreach ($item in $manifestItems) {
                    $itemPath = if ($item.PSObject.Properties['path']) { [string]$item.path } else { '' }
                    $itemState = if ($item.PSObject.Properties['state']) { [string]$item.state } else { '' }
                    if ($itemPath -cnotmatch '^(?!/)(?!.*(^|/)\.\.?(/|$))[^\\:"<>|?*\x00]+$' -or $itemState -cnotmatch '^([0-9a-f]{64}|DELETED|BASE)$' -or -not $seenPaths.Add($itemPath)) {
                        $manifestOk = $false
                    }
                }
            }
            if (-not $manifestOk) {
                [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_FILE_MANIFEST' -Artifact $label -Message 'G4 entry must carry a file_manifest of unique, safe relative paths with valid states.'))
            }
        }
        elseif ($e.PSObject.Properties['file_manifest']) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_FILE_MANIFEST' -Artifact $label -Message 'file_manifest is only valid on G4 entries.'))
        }
        if ($artifactNames -notcontains [string]$e.artifact) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_ARTIFACT' -Artifact $label -Message 'Approval entry uses an unknown artifact.'))
        }
        if (-not ($e.version -is [int] -or $e.version -is [long]) -or [int]$e.version -lt 1) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_VERSION' -Artifact $label -Message 'Approval entry version is invalid.'))
        }
        if ([string]$e.content_sha256 -notmatch '^[0-9a-f]{64}$') {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_HASH' -Artifact $label -Message 'Approval entry content hash is malformed.'))
        }
        if (@('APPROVED', 'REJECTED', 'INVALIDATED') -notcontains [string]$e.decision) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_DECISION' -Artifact $label -Message 'Approval entry decision is invalid.'))
        }
        if ([string]$e.decided_at -notmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$') {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_TIMESTAMP' -Artifact $label -Message 'Approval timestamp must be UTC (Z).'))
        }
        if ([string]::IsNullOrWhiteSpace([string]$e.operator)) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_OPERATOR' -Artifact $label -Message 'Approval entry operator is missing.'))
        }
        $prevValue = $e.previous_entry_sha256
        if (($index -eq 0 -and $null -ne $prevValue) -or ($index -gt 0 -and [string]$prevValue -ne [string]$previous)) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_CHAIN_BROKEN' -Artifact $label -Message 'Approval hash chain is broken.'))
        }
        if ((Get-SdlcEntryHash -Entry $e) -ne [string]$e.entry_sha256) {
            [void]$findings.Add((Get-SdlcFindingObject -Severity 'FAIL' -Code 'LEDGER_ENTRY_HASH' -Artifact $label -Message 'Approval entry hash does not match its content.'))
        }
        $previous = [string]$e.entry_sha256
        $index++
    }
    return $findings.ToArray()
}

function Get-SdlcActiveApproval {
    # The latest entry for checkpoint and artifact is authoritative. It must be APPROVED for the current version and hash.
    param($Ledger, [string]$Checkpoint, [string]$Artifact, [int]$Version, [string]$Hash)
    $match = $null
    foreach ($e in @($Ledger.entries)) {
        if ([string]$e.checkpoint -eq $Checkpoint -and [string]$e.artifact -eq $Artifact) { $match = $e }
    }
    if ($null -ne $match -and [string]$match.decision -eq 'APPROVED' -and [int]$match.version -eq $Version -and [string]$match.content_sha256 -eq $Hash) {
        return $match
    }
    return $null
}

function Get-SdlcGitChangedPaths {
    # Returns forward-slash paths for tracked changes against HEAD and untracked files, excluding ignored files.
    param([Parameter(Mandatory = $true)][string]$RepoRoot)
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $diff = Invoke-SdlcGit -RepoRoot $RepoRoot -Arguments @('diff', '--name-only', '--no-renames', '-z', 'HEAD')
    if ($diff.ExitCode -ne 0) { Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git diff against HEAD failed.' }
    $untracked = Invoke-SdlcGit -RepoRoot $RepoRoot -Arguments @('ls-files', '--others', '--exclude-standard', '-z')
    if ($untracked.ExitCode -ne 0) { Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git untracked-file listing failed.' }
    foreach ($text in @($diff.Stdout, $untracked.Stdout)) {
        foreach ($p in ($text -split "`0")) { if ($p -ne '') { [void]$set.Add($p) } }
    }
    $list = @($set)
    [array]::Sort($list, [System.StringComparer]::Ordinal)
    return $list
}

function Test-SdlcStagePastImplementation {
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$Stage)
    $ids = @($Config.stages | ForEach-Object { [string]$_.id })
    $impl = [array]::IndexOf($ids, 'implementation')
    $current = [array]::IndexOf($ids, $Stage)
    if ($Stage -eq 'complete') { return $true }
    return ($current -ge $impl -and $impl -ge 0)
}

function Invoke-SdlcSanitizeScan {
    # Reports rule name and line number only. Matched content is never returned.
    param([Parameter(Mandatory = $true)][string]$RepoRoot, [Parameter(Mandatory = $true)][string]$RelativePath)
    $full = Resolve-SdlcSafePath -BaseDirectory $RepoRoot -RelativePath $RelativePath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Stop-Sdlc -Code 'INVALID_INPUT' -Message 'File to scan was not found.' }
    $text = ConvertTo-SdlcLf -Text (Read-SdlcUtf8Text -Path $full)
    $lines = @($text -split "`n")
    $findings = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $lines.Count; $i++) {
        foreach ($rule in $script:SensitivePatterns) {
            if ($lines[$i] -match $rule.Pattern) {
                [void]$findings.Add([pscustomobject]@{ Rule = [string]$rule.Name; Line = ($i + 1) })
            }
        }
    }
    return $findings.ToArray()
}

function Invoke-SdlcValidation {
    # Read-only unless -Apply is set. -Apply stamps unstamped artifacts and marks stale dependents in run-state.json only.
    # Approval invalidation is reported, not written. Only approve.ps1 writes approvals.json.
    param([Parameter(Mandatory = $true)][string]$RepoRoot, [Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$RunId, [switch]$Apply)
    $findings = New-Object System.Collections.ArrayList
    $runDir = Get-SdlcRunDirectory -RepoRoot $RepoRoot -Config $Config -RunId $RunId
    if (-not (Test-Path -LiteralPath $runDir -PathType Container)) { Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Run directory does not exist.' }
    $state = ConvertTo-SdlcOrdered -Value (Read-SdlcRunState -RunDirectory $runDir)
    $stateChanged = $false
    $stageIds = @($Config.stages | ForEach-Object { [string]$_.id })
    $artifactNames = @($Config.artifacts | ForEach-Object { [string]$_.name })

    if ([string]$state['run_id'] -ne $RunId) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_RUN_ID' '' 'run-state run_id does not match the run directory.')) }
    if ([string]$state['base_sha'] -notmatch '^[0-9a-f]{40}$') { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_BASE_SHA' '' 'run-state base_sha is malformed.')) }
    $allStages = $stageIds + @('complete')
    if ($allStages -notcontains [string]$state['current_stage']) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_STAGE' '' 'run-state current_stage is not a known stage.')) }
    if (@('IN_PROGRESS', 'AWAITING_APPROVAL', 'BLOCKED', 'FAILED', 'COMPLETED', 'ABANDONED') -notcontains [string]$state['run_status']) {
        [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_STATUS' '' 'run-state run_status is not a known value.'))
    }
    $caps = $state['caps']
    if ([int]$caps['design_revisions_used'] -gt [int]$Config.caps.designRevisions) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'CAP_DESIGN_REVISIONS' '' 'Design revision cap exceeded.')) }
    if ([int]$caps['code_review_rounds_used'] -gt [int]$Config.caps.codeReviewRounds) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'CAP_CODE_REVIEW_ROUNDS' '' 'Code review round cap exceeded.')) }

    $stateArtifacts = $state['artifacts']
    foreach ($name in $artifactNames) {
        if (-not $stateArtifacts.Contains($name)) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_ARTIFACT_MISSING' $name 'run-state has no entry for a configured artifact.')) }
    }
    foreach ($name in @($stateArtifacts.Keys)) {
        if ($artifactNames -notcontains [string]$name) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_ARTIFACT_UNKNOWN' ([string]$name) 'run-state contains an unknown artifact.')) }
    }

    $stale = @{}
    foreach ($a in @($Config.artifacts)) {
        $name = [string]$a.name
        if (-not $stateArtifacts.Contains($name)) { continue }
        $st = $stateArtifacts[$name]
        $file = Resolve-SdlcSafePath -BaseDirectory $runDir -RelativePath ([string]$a.file)
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            if ($null -ne $st['content_sha256'] -or [string]$st['approval_status'] -ne 'DRAFT') {
                [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'ARTIFACT_MISSING' $name 'Artifact is recorded in run-state but the file is missing.'))
            }
            continue
        }
        $parsed = Read-SdlcArtifact -Path $file
        $fm = $parsed.FrontMatter
        if ([string]$fm['artifact'] -ne $name) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'FM_ARTIFACT' $name 'Front matter artifact name does not match configuration.')) }
        if ([string]$fm['run_id'] -ne $RunId) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'FM_RUN_ID' $name 'Front matter run_id does not match the run.')) }
        if ([int]$fm['version'] -ne [int]$st['version']) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'FM_VERSION' $name 'Front matter version does not match run-state.')) }
        if ([string]::IsNullOrWhiteSpace([string]$fm['generated_by'])) { [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'FM_GENERATED_BY' $name 'Front matter generated_by is missing.')) }

        $computed = Get-SdlcArtifactHash -Parsed $parsed
        $stored = [string]$fm['content_sha256']
        if ($stored -eq '') {
            if ($Apply) {
                Write-SdlcStampedArtifact -Parsed $parsed -Hash $computed
                $reparsed = Read-SdlcArtifact -Path $file
                if ((Get-SdlcArtifactHash -Parsed $reparsed) -ne $computed) { Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Stamped artifact did not verify.' }
                $st['content_sha256'] = $computed
                $stateChanged = $true
                Add-SdlcTraceEvent -State $state -Event 'artifact-stamped' -Stage ([string]$state['current_stage']) -Artifact $name -Version ([int]$st['version'])
                $stored = $computed
            } else {
                [void]$findings.Add((Get-SdlcFindingObject 'WARN' 'ARTIFACT_NOT_STAMPED' $name 'Artifact has no content hash yet. Run validate with -Apply after review.'))
                continue
            }
        }
        if ($stored -ne $computed) {
            [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'ARTIFACT_MODIFIED' $name 'Artifact content does not match its stored hash.'))
        }
        if ($null -eq $st['content_sha256'] -or [string]$st['content_sha256'] -ne $stored) {
            [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'STATE_HASH_MISMATCH' $name 'run-state content hash does not match the artifact.'))
        }
        $declared = @($fm['depends_on'])
        foreach ($dep in @($a.dependsOn)) {
            if (-not (@($declared | Where-Object { $null -ne $_ -and [string]$_['artifact'] -eq [string]$dep }).Count -gt 0)) {
                [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'FM_DEPENDENCY_MISSING' $name 'Front matter does not declare a configured dependency.'))
            }
        }
        foreach ($dep in $declared) {
            if ($null -eq $dep) { continue }
            $depName = [string]$dep['artifact']
            if (-not $stateArtifacts.Contains($depName)) { continue }
            $depState = $stateArtifacts[$depName]
            if ([int]$dep['version'] -ne [int]$depState['version'] -or [string]$dep['content_sha256'] -ne [string]$depState['content_sha256']) {
                $stale[$name] = $depName
            }
        }
    }

    # Transitive stale propagation over configured dependencies (design section 7.6).
    $changedRoots = @($stale.Keys)
    $queue = New-Object System.Collections.Queue
    foreach ($k in $changedRoots) { $queue.Enqueue($k) }
    $staleRoot = @{}
    foreach ($k in $changedRoots) { $staleRoot[$k] = $stale[$k] }
    while ($queue.Count -gt 0) {
        $current = [string]$queue.Dequeue()
        foreach ($a in @($Config.artifacts)) {
            if (@($a.dependsOn) -contains $current -and -not $staleRoot.ContainsKey([string]$a.name)) {
                $staleRoot[[string]$a.name] = if ($staleRoot.ContainsKey($current)) { $staleRoot[$current] } else { $current }
                $queue.Enqueue([string]$a.name)
            }
        }
    }
    foreach ($name in $staleRoot.Keys) {
        $st = $stateArtifacts[$name]
        [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'ARTIFACT_STALE' $name ('Dependency changed upstream of ' + $staleRoot[$name] + '. Re-approval is required.')))
        if ($Apply -and [string]$st['approval_status'] -ne 'STALE') {
            $st['approval_status'] = 'STALE'
            $st['stale_root'] = [string]$staleRoot[$name]
            $st['stale_reason'] = 'dependency content hash changed'
            $st['review'] = [ordered]@{ verdict = 'NOT_RUN'; rounds_used = 0 }
            $st['verification'] = [ordered]@{ result = 'NOT_RUN' }
            $stateChanged = $true
            Add-SdlcTraceEvent -State $state -Event 'artifact-marked-stale' -Stage ([string]$state['current_stage']) -Artifact $name -Version ([int]$st['version'])
        }
    }

    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $RunId
    foreach ($f in @(Test-SdlcLedger -Config $Config -Ledger $ledger -RunId $RunId)) { [void]$findings.Add($f) }
    foreach ($name in $artifactNames) {
        $st = $stateArtifacts[$name]
        if ([string]$st['approval_status'] -eq 'APPROVED') {
            # The artifact's own stage gate is the approval checkpoint (G1 for requirements, G2 for architecture).
            $stageGate = @($Config.stages | Where-Object { [string]$_.artifact -eq $name } | ForEach-Object { @($_.gates) } | Select-Object -First 1)
            $approval = $null
            if ($stageGate.Count -gt 0) {
                $approval = Get-SdlcActiveApproval -Ledger $ledger -Checkpoint ([string]$stageGate[0]) -Artifact $name -Version ([int]$st['version']) -Hash ([string]$st['content_sha256'])
            }
            if ($null -eq $approval) {
                [void]$findings.Add((Get-SdlcFindingObject 'FAIL' 'APPROVAL_MISSING' $name 'run-state shows APPROVED but no matching active approval exists in the ledger.'))
            }
        }
    }

    $changed = @(Get-SdlcGitChangedPaths -RepoRoot $RepoRoot)
    $deliverablePaths = @($Config.artifacts | ForEach-Object { ([string]$Config.runs.rootDirectory).TrimEnd('/') + '/' + $RunId + '/' + [string]$_.file })
    $protectedHits = @($changed | Where-Object { ($deliverablePaths -cnotcontains $_) -and (Test-SdlcAnyGlob -Path $_ -Globs @($Config.paths.implementationProtected)) })
    if ($protectedHits.Count -gt 0) {
        $code = 'PROTECTED_PATH_CHANGED'
        if (Test-SdlcStagePastImplementation -Config $Config -Stage ([string]$state['current_stage'])) {
            [void]$findings.Add((Get-SdlcFindingObject 'FAIL' $code '' ('Protected paths changed: ' + $protectedHits.Count + '. Review before proceeding.')))
        } else {
            [void]$findings.Add((Get-SdlcFindingObject 'INFO' $code '' ('Protected paths differ from HEAD at this stage: ' + $protectedHits.Count + ' (informational before implementation).')))
        }
    }

    if ($stateChanged) {
        Write-SdlcJsonFile -Path (Join-Path $runDir 'run-state.json') -Data $state
    }
    $failCount = @($findings | Where-Object { $_.Severity -eq 'FAIL' }).Count
    return [pscustomobject]@{
        Pass     = ($failCount -eq 0)
        Findings = @($findings.ToArray())
    }
}

function Get-SdlcRunContext {
    # Resolves the repository, configuration, run directory, and run-state for an existing run.
    param([Parameter(Mandatory = $true)][string]$RunId)
    $root = Get-SdlcRepoRoot
    $config = Confirm-SdlcConfig -RepoRoot $root
    $runDir = Get-SdlcRunDirectory -RepoRoot $root -Config $config -RunId $RunId
    if (-not (Test-Path -LiteralPath $runDir -PathType Container)) { Stop-Sdlc -Code 'INVALID_INPUT' -Message 'Run directory does not exist.' }
    $state = ConvertTo-SdlcOrdered -Value (Read-SdlcRunState -RunDirectory $runDir)
    return [pscustomobject]@{ RepoRoot = $root; Config = $config; RunDirectory = $runDir; State = $state }
}

function Get-SdlcStagedPaths {
    param([Parameter(Mandatory = $true)][string]$RepoRoot)
    $result = Invoke-SdlcGit -RepoRoot $RepoRoot -Arguments @('diff', '--cached', '--name-only', '--no-renames', '-z')
    if ($result.ExitCode -ne 0) { Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git staged-file listing failed.' }
    return @($result.Stdout -split "`0" | Where-Object { $_ -ne '' })
}

function Get-SdlcLiteralPrefix {
    # Returns the literal directory/file prefix of a glob, up to the first wildcard segment.
    param([Parameter(Mandatory = $true)][string]$Glob)
    $literal = New-Object System.Collections.ArrayList
    foreach ($seg in $Glob.Replace('\', '/').Split('/')) {
        if ($seg.Contains('*') -or $seg.Contains('?')) { break }
        [void]$literal.Add($seg)
    }
    return ($literal -join '/')
}

function Test-SdlcPrefixOverlap {
    # An empty prefix matches everything, so it overlaps every other prefix.
    param([Parameter(Mandatory = $true)][string]$A, [Parameter(Mandatory = $true)][string]$B)
    if ($A -eq '' -or $B -eq '') { return $true }
    return ($A -eq $B -or $A.StartsWith($B + '/', [System.StringComparison]::Ordinal) -or $B.StartsWith($A + '/', [System.StringComparison]::Ordinal))
}

function Get-SdlcCodeSnapshot {
    # Computes the code snapshot per design section 7.5. Read-only; callers decide whether to record it.
    param(
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$BaseSha
    )
    $include = @($Config.snapshot.codeScope.include)
    $exclude = @($Config.snapshot.codeScope.exclude)
    if ($include.Count -eq 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Snapshot code scope is undefined (include is empty). Refusing to treat the repository as approved.'
    }

    $sources = @(
        @('diff', '--name-only', '--no-renames', '-z', $BaseSha, 'HEAD'),
        @('diff', '--name-only', '--no-renames', '-z'),
        @('diff', '--cached', '--name-only', '--no-renames', '-z'),
        @('ls-files', '--others', '--exclude-standard', '-z')
    )
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($gitArgs in $sources) {
        $r = Invoke-SdlcGit -RepoRoot $RepoRoot -Arguments $gitArgs
        if ($r.ExitCode -ne 0) { Stop-Sdlc -Code 'GIT_ERROR' -Message 'Git candidate listing failed.' }
        foreach ($p in ($r.Stdout -split "`0")) {
            if ($p -ne '') { [void]$set.Add($p.Replace('\', '/')) }
        }
    }
    $paths = @($set)
    [array]::Sort($paths, [System.StringComparer]::Ordinal)

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('SDLC-SNAPSHOT-V1')
    [void]$lines.Add('base_sha ' + $BaseSha)
    $inScope = New-Object System.Collections.ArrayList
    $entries = New-Object System.Collections.ArrayList
    $present = 0
    $deleted = 0
    foreach ($rel in $paths) {
        if (-not (Test-SdlcAnyGlob -Path $rel -Globs $include)) { continue }
        if (Test-SdlcAnyGlob -Path $rel -Globs $exclude) { continue }
        [void]$inScope.Add($rel)
        $full = Join-Path $RepoRoot ($rel.Replace('/', '\'))
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            [void](Resolve-SdlcSafePath -BaseDirectory $RepoRoot -RelativePath $rel)
            $hash = Get-SdlcFileSha256 -Path $full
            [void]$lines.Add('PRESENT ' + $hash + ' ' + $rel)
            [void]$entries.Add([pscustomobject]@{ path = $rel; state = $hash })
            $present++
        }
        else {
            [void]$lines.Add('DELETED - ' + $rel)
            [void]$entries.Add([pscustomobject]@{ path = $rel; state = 'DELETED' })
            $deleted++
        }
    }

    $manifest = ($lines -join "`n") + "`n"
    return [pscustomobject]@{
        SnapshotId   = (Get-SdlcTextSha256 -Text $manifest)
        Manifest     = $manifest
        PresentCount = $present
        DeletedCount = $deleted
        InScope      = @($inScope.ToArray())
        # Per-path states for in-scope changed paths. Paths absent here are at their base state.
        Entries      = @($entries.ToArray())
        # Every changed path from base, working tree, index, and untracked files, before scope filtering.
        Candidates   = @($paths)
    }
}

function Test-SdlcImplementationScope {
    # Fails closed. Accepts only literal or whole-segment-wildcard forward-slash globs that stay inside the repository,
    # do not overlap protected or excluded paths, and are covered by snapshot codeScope.include.
    param([Parameter(Mandatory = $true)][string]$RepoRoot, [Parameter(Mandatory = $true)]$Config)
    $allowed = @($Config.paths.implementationAllowed | ForEach-Object { [string]$_ })
    if ($allowed.Count -eq 0) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation scope is not configured (paths.implementationAllowed is empty). Refusing implementation.'
    }
    $protectedPrefixes = @(@($Config.paths.implementationProtected) + @($Config.snapshot.codeScope.exclude) | ForEach-Object { Get-SdlcLiteralPrefix -Glob ([string]$_) })
    $prefixes = New-Object System.Collections.ArrayList
    foreach ($glob in $allowed) {
        if ([string]::IsNullOrWhiteSpace($glob)) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Empty implementation scope entry is refused.' }
        if ($glob.Contains('\') -or $glob.StartsWith('/') -or $glob -match '[:"<>|?]') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation scope entries must be relative forward-slash globs without drive letters, backslashes, or quotes.'
        }
        $literal = New-Object System.Collections.ArrayList
        $wild = $false
        foreach ($seg in $glob.Split('/')) {
            if ($seg -eq '' -or $seg -eq '.' -or $seg -eq '..') { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Empty, current-directory, or parent-directory segments are refused in implementation scope.' }
            if ($seg -ieq '.git') { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Git metadata paths are refused in implementation scope.' }
            if ($seg -eq '*' -or $seg -eq '**') { $wild = $true; continue }
            if ($seg.Contains('*')) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Partial wildcards are refused; use whole-segment * or **.' }
            if ($wild) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Literal segments after a wildcard are refused in implementation scope.' }
            [void]$literal.Add($seg)
        }
        if ($literal.Count -eq 0) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Overly broad implementation scope (empty literal prefix) is refused.' }
        $prefix = $literal -join '/'
        Assert-SdlcRelativePath -RelativePath $prefix
        [void](Resolve-SdlcSafePath -BaseDirectory $RepoRoot -RelativePath $prefix)

        foreach ($p in $protectedPrefixes) {
            if (Test-SdlcPrefixOverlap -A $prefix -B $p) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation scope overlaps protected or excluded paths.' }
        }
        foreach ($existing in $prefixes) {
            if (Test-SdlcPrefixOverlap -A $prefix -B $existing) { Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation scope entries overlap or duplicate each other.' }
        }
        $probe = if ($wild) { $prefix + '/__probe__' } else { $prefix }
        if (-not (Test-SdlcAnyGlob -Path $probe -Globs @($Config.snapshot.codeScope.include))) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation scope is not covered by snapshot codeScope.include.'
        }
        [void]$prefixes.Add($prefix)
    }
    return $allowed
}

function Get-SdlcCurrentArtifact {
    # Reads the current artifact file and returns its version and content hash for comparison with run-state and the ledger.
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$RunDirectory, [Parameter(Mandatory = $true)][string]$Name)
    $artifactConfig = Get-SdlcArtifactConfig -Config $Config -Name $Name
    $parsed = Read-SdlcArtifact -Path (Join-Path $RunDirectory ([string]$artifactConfig.file))
    return [pscustomobject]@{
        Name    = $Name
        Parsed  = $parsed
        Version = [int]$parsed.FrontMatter['version']
        Hash    = Get-SdlcArtifactHash -Parsed $parsed
    }
}

function Assert-SdlcStoredArtifactMatches {
    # Run-state must record the same version and hash as the file, and the artifact must not be STALE or SUPERSEDED.
    param([Parameter(Mandatory = $true)]$State, [Parameter(Mandatory = $true)]$Current)
    $stored = $State['artifacts'][[string]$Current.Name]
    if ([string]$stored['content_sha256'] -ne $Current.Hash -or [int]$stored['version'] -ne $Current.Version) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message ($Current.Name + ' hash or version does not match run-state. Re-stamp with validate.ps1 -Apply after review.')
    }
    if (@('STALE', 'SUPERSEDED') -contains [string]$stored['approval_status']) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ($Current.Name + ' is ' + $stored['approval_status'] + '.')
    }
}

function Get-SdlcMarkdownSection {
    # Returns the body of the level-2 section whose heading matches HeadingPattern, up to the next level-2 heading, or $null.
    param([Parameter(Mandatory = $true)][string]$Body, [Parameter(Mandatory = $true)][string]$HeadingPattern)
    $m = [regex]::Match($Body, '(?ms)^' + $HeadingPattern + '[^\r\n]*\r?\n(.*?)(?=^## |\z)')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function ConvertFrom-SdlcMarkdownRows {
    # Splits pipe-table rows into trimmed cell arrays. Separator rows are skipped.
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    $rows = New-Object System.Collections.ArrayList
    foreach ($line in ($Text -split "`n")) {
        $t = $line.Trim()
        if ($t -notmatch '^\|' -or $t -match '^\|\s*-{3}') { continue }
        [void]$rows.Add([string[]]@($t.Trim('|').Split('|') | ForEach-Object { $_.Trim() }))
    }
    return , $rows.ToArray()
}

function Get-SdlcPlanTasks {
    # Parses the implementation plan task table (section 2). Returns TaskId, Title, DependsOn, and Status.
    param([Parameter(Mandatory = $true)][string]$Body)
    $tasks = New-Object System.Collections.ArrayList
    $section = Get-SdlcMarkdownSection -Body $Body -HeadingPattern '## 2\. Tasks'
    if ($null -eq $section) { return , @() }
    foreach ($row in (ConvertFrom-SdlcMarkdownRows -Text $section)) {
        if ($row.Count -lt 6 -or $row[0] -cnotmatch '^TASK-[0-9]{3}$') { continue }
        $deps = @()
        if ($row[4] -ne 'none' -and $row[4] -ne '') {
            $deps = @($row[4] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        }
        [void]$tasks.Add([pscustomobject]@{ TaskId = $row[0]; Title = $row[1]; DependsOn = $deps; Status = $row[5] })
    }
    return , $tasks.ToArray()
}

function Get-SdlcPlanTests {
    # Parses the planned test table (section 3). Returns TestId and the Task each test covers.
    param([Parameter(Mandatory = $true)][string]$Body)
    $tests = New-Object System.Collections.ArrayList
    $section = Get-SdlcMarkdownSection -Body $Body -HeadingPattern '## 3\. Planned Tests'
    if ($null -eq $section) { return , @() }
    foreach ($row in (ConvertFrom-SdlcMarkdownRows -Text $section)) {
        if ($row.Count -lt 5 -or $row[0] -cnotmatch '^TC-[0-9]{3}$') { continue }
        [void]$tests.Add([pscustomobject]@{ TestId = $row[0]; Task = $row[4] })
    }
    return , $tests.ToArray()
}

function Get-SdlcLogTaskSection {
    # Returns the implementation-log section for one task, or $null when absent.
    param([Parameter(Mandatory = $true)][string]$Body, [Parameter(Mandatory = $true)][string]$TaskId)
    return Get-SdlcMarkdownSection -Body $Body -HeadingPattern ('## ' + [regex]::Escape($TaskId) + ':')
}

function Get-SdlcTaskSectionHash {
    # Hash of a task section with CRLF normalized to LF.
    param([Parameter(Mandatory = $true)][string]$Section)
    return Get-SdlcTextSha256 -Text ($Section -replace "`r", '')
}

function Get-SdlcGeneratedTests {
    # Generated tests are section 6 rows with a TC ID and a concrete diff reference (template placeholders contain '<').
    # Returns an empty array when no generated tests exist, which makes G6 not applicable.
    param([Parameter(Mandatory = $true)][string]$Body)
    $section = [regex]::Match($Body, '(?ms)^## 6\..*?(?=^## \d|\z)').Value
    $rows = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches($section, '(?m)^\|\s*(TC-\d{3})\s*\|\s*([^|]*?)\s*\|\s*([^|]*?)\s*\|')) {
        $diffRef = $m.Groups[3].Value
        if ($diffRef -ne '' -and $diffRef -notmatch '<') {
            [void]$rows.Add([pscustomobject]@{ TestId = $m.Groups[1].Value; Covers = $m.Groups[2].Value; DiffRef = $diffRef })
        }
    }
    return ,$rows.ToArray()
}

function Get-SdlcGeneratedTestHash {
    # Binds G6 to the test ID, coverage, and diff reference only. The G6 status column is excluded so approving it does not invalidate G6.
    param([Parameter(Mandatory = $true)]$Tests)
    $lines = @($Tests | ForEach-Object { [string]$_.TestId + '|' + [string]$_.Covers + '|' + [string]$_.DiffRef })
    return Get-SdlcTextSha256 -Text ($lines -join "`n")
}

function Get-SdlcLatestEntry {
    # The latest ledger entry for a checkpoint is authoritative. Returns $null when none exists.
    param($Ledger, [Parameter(Mandatory = $true)][string]$Checkpoint)
    $match = $null
    foreach ($e in @($Ledger.entries)) {
        if ([string]$e.checkpoint -eq $Checkpoint) { $match = $e }
    }
    return $match
}

function Get-SdlcLogTaskStatus {
    param([Parameter(Mandatory = $true)][string]$Section)
    $m = [regex]::Match($Section, '(?m)^\|\s*Task status\s*\|\s*([A-Z_]+)\s*\|')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Test-SdlcLogTestPassed {
    param([Parameter(Mandatory = $true)][string]$Section, [Parameter(Mandatory = $true)][string]$TestId)
    return [regex]::IsMatch($Section, '(?m)' + [regex]::Escape($TestId) + ' \(PASS\)')
}

function Get-SdlcLatestTaskApproval {
    # The latest G4 entry for a task is authoritative for that task. Returns $null when none exists.
    param($Ledger, [Parameter(Mandatory = $true)][string]$TaskId)
    $match = $null
    foreach ($e in @($Ledger.entries)) {
        if ([string]$e.checkpoint -eq 'G4' -and $e.PSObject.Properties['task_id'] -and [string]$e.task_id -eq $TaskId) { $match = $e }
    }
    return $match
}

function Get-SdlcManifestDelta {
    # Paths whose current state differs from the state their owning G4 recorded (base state when unowned).
    # Each item carries the owning task ID, or $null when no G4 owns the path.
    param($Ledger, [Parameter(Mandatory = $true)]$Snapshot)
    $owned = @{}
    foreach ($e in @($Ledger.entries)) {
        if ([string]$e.checkpoint -ne 'G4' -or -not $e.PSObject.Properties['file_manifest']) { continue }
        foreach ($item in @($e.file_manifest)) {
            $owned[[string]$item.path] = [pscustomobject]@{ State = [string]$item.state; Owner = [string]$e.task_id }
        }
    }
    $current = @{}
    foreach ($entry in @($Snapshot.Entries)) { $current[[string]$entry.path] = [string]$entry.state }
    $paths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($k in $current.Keys) { [void]$paths.Add([string]$k) }
    foreach ($k in $owned.Keys) { [void]$paths.Add([string]$k) }

    $delta = New-Object System.Collections.ArrayList
    foreach ($p in @($paths | Sort-Object)) {
        $cur = if ($current.ContainsKey($p)) { [string]$current[$p] } else { 'BASE' }
        $own = $owned[$p]
        $expected = if ($null -ne $own) { $own.State } else { 'BASE' }
        if ($cur -ne $expected) {
            $owner = if ($null -ne $own) { $own.Owner } else { $null }
            [void]$delta.Add([pscustomobject]@{ path = $p; state = $cur; owner = $owner })
        }
    }
    return @($delta.ToArray())
}

function Assert-SdlcCandidatesAuthorized {
    # Every changed path outside the run directory must be inside paths.implementationAllowed (fail closed).
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)]$Snapshot)
    $allowed = @($Config.paths.implementationAllowed | ForEach-Object { [string]$_ })
    foreach ($p in @($Snapshot.Candidates)) {
        if (Test-SdlcAnyGlob -Path $p -Globs @('.sdlc/runs/**')) { continue }
        if (-not (Test-SdlcAnyGlob -Path $p -Globs $allowed)) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Changed path is outside the configured implementation scope: ' + $p)
        }
    }
}

function Assert-SdlcImplementationEntry {
    # Read-only prerequisite check for implementation, code-review, and verification entry (design section 6.5). Stops on the first failure.
    param(
        [Parameter(Mandatory = $true)]$Ctx,
        [Parameter(Mandatory = $true)][string]$RunId,
        [Parameter(Mandatory = $true)][ValidateSet('implementation', 'code-review', 'verification')][string]$Stage
    )
    $config = $Ctx.Config
    $state = $Ctx.State
    $runDir = $Ctx.RunDirectory
    $root = $Ctx.RepoRoot

    if ([string]$state['run_status'] -eq 'BLOCKED') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Run is BLOCKED. Resolve the block before entering ' + $Stage + '.')
    }
    $validation = Invoke-SdlcValidation -RepoRoot $root -Config $config -RunId $RunId
    if (-not $validation.Pass) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Validation must pass before entering this stage. Run validate.ps1 for details.'
    }
    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $RunId
    $ledgerFindings = @(Test-SdlcLedger -Config $config -Ledger $ledger -RunId $RunId | Where-Object { $_.Severity -eq 'FAIL' })
    if ($ledgerFindings.Count -gt 0) {
        Stop-Sdlc -Code 'CONTRACT_FAILED' -Message 'Approval ledger is malformed or inconsistent.'
    }

    $req = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'requirements'
    Assert-SdlcStoredArtifactMatches -State $state -Current $req
    if ($null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1' -Artifact 'requirements' -Version $req.Version -Hash $req.Hash) -or
        $null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G1-C' -Artifact 'requirements' -Version $req.Version -Hash $req.Hash)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Requirements need active G1 and G1-C approvals for the current version and hash.'
    }
    if ([string]$state['commit']['status'] -ne 'COMMITTED' -or [string]$state['commit']['sha'] -cnotmatch '^[0-9a-f]{40}$') {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Requirements must be committed with a recorded SHA before this stage.'
    }

    $arch = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'architecture'
    Assert-SdlcStoredArtifactMatches -State $state -Current $arch
    if ($null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G2' -Artifact 'architecture' -Version $arch.Version -Hash $arch.Hash)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Architecture needs an active G2 approval for the current version and hash.'
    }
    $design = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'design-review'
    Assert-SdlcStoredArtifactMatches -State $state -Current $design
    $review = $state['artifacts']['architecture']['review']
    if ($null -eq $review -or [string]$review['verdict'] -ne 'PASS' -or [string]$review['bound_sha256'] -ne $arch.Hash -or [string]$review['review_sha256'] -ne $design.Hash) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'A current PASS design-review verdict bound to the architecture and design-review hashes is required.'
    }

    $plan = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'impl-plan'
    Assert-SdlcStoredArtifactMatches -State $state -Current $plan
    $g3 = Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G3' -Artifact 'impl-plan' -Version $plan.Version -Hash $plan.Hash
    if ($null -eq $g3) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Implementation plan needs an active G3 approval for the current version and hash.'
    }
    foreach ($depName in @((Get-SdlcArtifactConfig -Config $config -Name 'impl-plan').dependsOn)) {
        $current = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name ([string]$depName)
        $recorded = @($g3.dependency_hashes | Where-Object { [string]$_.artifact -eq [string]$depName })
        if ($recorded.Count -ne 1 -or [string]$recorded[0].content_sha256 -ne $current.Hash) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('G3 approval is stale: dependency ' + $depName + ' changed since approval.')
        }
    }

    $null = Test-SdlcImplementationScope -RepoRoot $root -Config $config
    $changed = @(@(Get-SdlcGitChangedPaths -RepoRoot $root) + @(Get-SdlcStagedPaths -RepoRoot $root) |
        Where-Object { -not (Test-SdlcAnyGlob -Path $_ -Globs @('.sdlc/runs/**')) } | Sort-Object -Unique)
    foreach ($path in $changed) {
        if (Test-SdlcAnyGlob -Path $path -Globs @($config.paths.implementationProtected)) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Protected path changed: ' + $path)
        }
    }

    if ($Stage -ne 'implementation') {
        $log = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'implementation-log'
        foreach ($task in @(Get-SdlcPlanTasks -Body ([string]$plan.Parsed.Body))) {
            $section = Get-SdlcLogTaskSection -Body ([string]$log.Parsed.Body) -TaskId $task.TaskId
            if ($null -eq $section -or (Get-SdlcLogTaskStatus -Section $section) -ne 'DONE') {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ($task.TaskId + ' is not DONE in implementation-log.md. Every planned task must be DONE before code review.')
            }
            $g4 = Get-SdlcLatestTaskApproval -Ledger $ledger -TaskId $task.TaskId
            if ($null -eq $g4 -or [string]$g4.decision -ne 'APPROVED' -or [string]$g4.task_section_sha256 -ne (Get-SdlcTaskSectionHash -Section $section)) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Task ' + $task.TaskId + ' has no current G4 approval for its log section.')
            }
        }

        $snap = Get-SdlcCodeSnapshot -RepoRoot $root -Config $config -BaseSha ([string]$state['base_sha'])
        if ($null -eq $state['snapshot'] -or [string]$state['snapshot']['snapshot_id'] -ne $snap.SnapshotId) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Code changed after the last recorded implementation snapshot. Re-run G4 for the changed tasks.'
        }
        Assert-SdlcCandidatesAuthorized -Config $config -Snapshot $snap
        $drift = @(Get-SdlcManifestDelta -Ledger $ledger -Snapshot $snap)
        if ($drift.Count -gt 0) {
            $driftText = @($drift | ForEach-Object { if ($null -eq $_.owner) { $_.path + ' (unowned)' } else { $_.path + ' (owner ' + $_.owner + ')' } }) -join ', '
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Changes are not covered by a current G4 approval: ' + $driftText + '. Re-run G4 for the owning task.')
        }

        if ($Stage -eq 'verification') {
            # The APPROVE code-review verdict is the G5 checkpoint (design section 8). It must be bound to the current review and snapshot.
            $cr = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'code-review'
            Assert-SdlcStoredArtifactMatches -State $state -Current $cr
            $crReview = $state['artifacts']['code-review']['review']
            if ($null -eq $crReview -or [string]$crReview['verdict'] -ne 'APPROVE' -or [string]$crReview['bound_sha256'] -ne $cr.Hash -or [string]$crReview['snapshot_id'] -ne $snap.SnapshotId) {
                Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Verification requires a current APPROVE code-review verdict bound to the code-review hash and snapshot (G5).'
            }
        }
    }
}

function Assert-SdlcPullRequestEntry {
    # Read-only prerequisite check for pr-description work (design section 6.8). The caller checks the current stage.
    param([Parameter(Mandatory = $true)]$Ctx, [Parameter(Mandatory = $true)][string]$RunId)
    Assert-SdlcImplementationEntry -Ctx $Ctx -RunId $RunId -Stage 'verification'
    $config = $Ctx.Config
    $state = $Ctx.State
    $runDir = $Ctx.RunDirectory
    $ledger = Read-SdlcLedger -RunDirectory $runDir -RunId $RunId

    foreach ($name in @('requirements', 'architecture', 'impl-plan')) {
        $current = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name $name
        Assert-SdlcStoredArtifactMatches -State $state -Current $current
        if ([string]$state['artifacts'][$name]['approval_status'] -ne 'APPROVED') {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message ('Artifact ' + $name + ' must be APPROVED before the pull request description.')
        }
    }

    $report = Get-SdlcCurrentArtifact -Config $config -RunDirectory $runDir -Name 'verification-report'
    Assert-SdlcStoredArtifactMatches -State $state -Current $report
    $ver = $state['artifacts']['verification-report']['verification']
    if ($null -eq $ver -or [string]$ver['result'] -ne 'PASS' -or [string]$ver['bound_sha256'] -ne $report.Hash -or
        [string]$ver['snapshot_id'] -ne [string]$state['snapshot']['snapshot_id']) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The pull request stage requires a recorded PASS verification bound to the current report and snapshot.'
    }
    if ($null -eq (Get-SdlcActiveApproval -Ledger $ledger -Checkpoint 'G7' -Artifact 'verification-report' -Version $report.Version -Hash $report.Hash)) {
        Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'The pull request stage requires an active G7 approval of the current verification report.'
    }

    $generated = @(Get-SdlcGeneratedTests -Body ([string]$report.Parsed.Body))
    if ($generated.Count -gt 0) {
        $g6 = Get-SdlcLatestEntry -Ledger $ledger -Checkpoint 'G6'
        if ($null -eq $g6 -or [string]$g6.decision -ne 'APPROVED' -or [string]$g6.test_section_sha256 -ne (Get-SdlcGeneratedTestHash -Tests $generated)) {
            Stop-Sdlc -Code 'UNSAFE_REFUSED' -Message 'Generated tests require a current G6 approval for the present test rows.'
        }
    }
}

Export-ModuleMember -Function * -Variable @()
