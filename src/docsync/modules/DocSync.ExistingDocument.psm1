Set-StrictMode -Version 2.0

function Read-DocSyncExistingDocument {
    <#
      Classifies the existing output file as Missing, Valid or Invalid (Q-001,
      DR-057). A Valid document yields the body text of each section so that
      failed sources can be preserved.
    #>
    param([Parameter(Mandatory = $true)][string]$TargetPath)

    if (-not (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
        return [pscustomobject]@{ Status = 'Missing'; Bodies = @{} }
    }

    $invalid = [pscustomobject]@{ Status = 'Invalid'; Bodies = @{} }
    try {
        $text = [System.IO.File]::ReadAllText($TargetPath, (New-Object System.Text.UTF8Encoding($false, $true)))
    }
    catch {
        return $invalid
    }

    $lines = @($text -split "`n")
    if ($lines.Count -lt 2 -or $lines[0] -cne '# Project Documentation' -or $lines[1] -cne '<!-- docsync:document -->') {
        return $invalid
    }

    $bodies = @{}
    $cursor = 2
    foreach ($name in @('github', 'jira', 'confluence')) {
        $begin = '<!-- docsync:section-begin: ' + $name + ' -->'
        $end = '<!-- docsync:section-end: ' + $name + ' -->'
        $beginIndexes = @(0..($lines.Count - 1) | Where-Object { $lines[$_] -ceq $begin })
        $endIndexes = @(0..($lines.Count - 1) | Where-Object { $lines[$_] -ceq $end })
        if ($beginIndexes.Count -ne 1 -or $endIndexes.Count -ne 1) { return $invalid }

        $b = $beginIndexes[0]
        $e = $endIndexes[0]
        if ($b -lt $cursor -or $e -le ($b + 3)) { return $invalid }
        if ($lines[$b + 1] -cnotmatch '^## \S' -or $lines[$b + 2] -cne '') { return $invalid }

        $bodyLines = @($lines[($b + 3)..($e - 1)])
        $bodies[$name] = ($bodyLines -join "`n").TrimEnd()
        $cursor = $e + 1
    }
    return [pscustomobject]@{ Status = 'Valid'; Bodies = $bodies }
}
