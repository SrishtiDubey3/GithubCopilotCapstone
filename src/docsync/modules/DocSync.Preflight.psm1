Set-StrictMode -Version 2.0

$script:DocSyncOutputFileName = 'project-documentation.md'

function Resolve-DocSyncOutputPath {
    <#
      Resolves output.path against the project root. The only accepted target is
      <root>\output\project-documentation.md. Reparse points are rejected.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$RootDirectory,
        [Parameter(Mandatory = $true)][string]$OutputPath
    )

    $root = [IO.Path]::GetFullPath($RootDirectory).TrimEnd('\')
    if ([IO.Path]::IsPathRooted($OutputPath)) {
        throw (New-Object System.Exception 'REFUSED: output.path must be relative to the project root.')
    }
    $full = [IO.Path]::GetFullPath([IO.Path]::Combine($root, $OutputPath))
    $expectedDir = [IO.Path]::Combine($root, 'output')

    $dirOk = [string]::Equals([IO.Path]::GetDirectoryName($full), $expectedDir, [StringComparison]::OrdinalIgnoreCase)
    $nameOk = [string]::Equals([IO.Path]::GetFileName($full), $script:DocSyncOutputFileName, [StringComparison]::Ordinal)
    if (-not ($dirOk -and $nameOk)) {
        throw (New-Object System.Exception ('REFUSED: output.path must resolve to output\' + $script:DocSyncOutputFileName + ' under the project root.'))
    }

    if (Test-Path -LiteralPath $expectedDir) {
        $dirItem = Get-Item -LiteralPath $expectedDir -Force
        if (($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw (New-Object System.Exception 'REFUSED: the output directory must not be a reparse point.')
        }
    }
    if (Test-Path -LiteralPath $full) {
        $fileItem = Get-Item -LiteralPath $full -Force
        if (($fileItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw (New-Object System.Exception 'REFUSED: the output file must not be a reparse point.')
        }
    }
    return $full
}

function Test-DocSyncPreflight {
    <#
      Refuses the run when the temporary or replacement-backup name is already in
      use, so that existing files are never overwritten (DR-073). Retained
      backups use timestamped names and are checked at creation time instead.
    #>
    param([Parameter(Mandatory = $true)][string]$TargetPath)

    foreach ($suffix in @('.docsync-tmp', '.docsync-replaced')) {
        if (Test-Path -LiteralPath ($TargetPath + $suffix)) {
            throw (New-Object System.Exception ('REFUSED: ' + [IO.Path]::GetFileName($TargetPath + $suffix) + ' already exists; resolve it manually before running.'))
        }
    }
}
