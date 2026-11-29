Set-StrictMode -Version 2.0

function Get-DocSyncSha256Hex {
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '')
    }
    finally {
        $sha.Dispose()
    }
}

function Write-DocSyncNewFile {
    <#
      Creates a file with CreateNew, so an existing file is never overwritten.
      Throws IOException when the path already exists.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][byte[]]$Bytes
    )
    $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $stream.Write($Bytes, 0, $Bytes.Length)
        $stream.Flush($true)
    }
    finally {
        $stream.Dispose()
    }
}

function Write-DocSyncDocument {
    <#
      Writes the document safely. Returns [pscustomobject]{ Written, Notices, Error }.
      The write is skipped when content is unchanged. An unrecognized (Invalid)
      existing file is copied to a timestamped backup that is verified before
      replacement and retained afterwards. The backup is created with CreateNew,
      so a name collision fails the run without overwriting anything.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][string]$Content,
        [Parameter(Mandatory = $true)][string]$ExistingStatus,
        [string]$BackupStamp = (Get-Date -Format 'yyyyMMdd-HHmmssfff')
    )

    $notices = New-Object System.Collections.ArrayList
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Content)
    $expected = Get-DocSyncSha256Hex -Bytes $bytes
    $exists = Test-Path -LiteralPath $TargetPath -PathType Leaf

    if ($exists) {
        $current = [System.IO.File]::ReadAllBytes($TargetPath)
        if ((Get-DocSyncSha256Hex -Bytes $current) -eq $expected) {
            return [pscustomobject]@{ Written = $false; Notices = @(); Error = $null }
        }
    }

    $tempPath = $TargetPath + '.docsync-tmp'
    $backupPath = $TargetPath + '.' + $BackupStamp + '.docsync-backup'
    $replacedPath = $TargetPath + '.docsync-replaced'
    $tempCreated = $false
    $replacedCreated = $false

    try {
        $targetDirectory = [System.IO.Path]::GetDirectoryName($TargetPath)
        if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
            [void][System.IO.Directory]::CreateDirectory($targetDirectory)
        }

        if ($exists -and $ExistingStatus -eq 'Invalid') {
            Write-DocSyncNewFile -Path $backupPath -Bytes $current
            if ((Get-DocSyncSha256Hex -Bytes ([System.IO.File]::ReadAllBytes($backupPath))) -ne (Get-DocSyncSha256Hex -Bytes $current)) {
                throw 'backup verification failed'
            }
            [void]$notices.Add('EXISTING_OUTPUT_BACKED_UP')
        }

        Write-DocSyncNewFile -Path $tempPath -Bytes $bytes
        $tempCreated = $true
        if ((Get-DocSyncSha256Hex -Bytes ([System.IO.File]::ReadAllBytes($tempPath))) -ne $expected) {
            throw 'temporary file verification failed'
        }

        if ($exists) {
            if (Test-Path -LiteralPath $replacedPath) { throw 'replacement backup path already exists' }
            [System.IO.File]::Replace($tempPath, $TargetPath, $replacedPath)
            $replacedCreated = $true
        }
        else {
            [System.IO.File]::Move($tempPath, $TargetPath)
        }
        $tempCreated = $false

        if ((Get-DocSyncSha256Hex -Bytes ([System.IO.File]::ReadAllBytes($TargetPath))) -ne $expected) {
            throw 'output verification failed'
        }

        if ($replacedCreated) {
            try { Remove-Item -LiteralPath $replacedPath -Force -ErrorAction Stop }
            catch { [void]$notices.Add('BACKUP_CLEANUP_FAILED') }
        }
        return [pscustomobject]@{ Written = $true; Notices = $notices.ToArray(); Error = $null }
    }
    catch {
        if ($tempCreated) {
            try { Remove-Item -LiteralPath $tempPath -Force -ErrorAction Stop }
            catch { [void]$notices.Add('TEMP_CLEANUP_FAILED') }
        }
        return [pscustomobject]@{ Written = $false; Notices = $notices.ToArray(); Error = 'INTERNAL_ERROR' }
    }
}
