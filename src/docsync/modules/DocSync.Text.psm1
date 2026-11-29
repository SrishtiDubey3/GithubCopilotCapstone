Set-StrictMode -Version 2.0

$script:DocSyncAcHeadingPattern = '^(acceptance criteria|additional acceptance criteria)( \([^()]*\))?$'
$script:DocSyncMaxTextLength = 20000

function ConvertTo-DocSyncText {
    <#
      Normalizes a Jira or Confluence body into plain Markdown-like text with
      LF line endings. Headings and list boundaries are preserved.
    #>
    param([AllowNull()][string]$Source)

    if ([string]::IsNullOrEmpty($Source)) { return '' }
    $text = $Source

    do {
        $before = $text
        $text = [regex]::Replace($text, '(?is)<(script|style|macro)\b[^>]*>.*?</\1\s*>', '')
    } while ($text -ne $before)

    $text = [regex]::Replace($text, '(?i)<h([1-6])\b[^>]*>', { param($m) "`n" + ('#' * [int]$m.Groups[1].Value) + ' ' })
    $text = [regex]::Replace($text, '(?i)<li\b[^>]*>', "`n- ")
    $text = [regex]::Replace($text, '(?i)</?(p|div|br|ul|ol|tr|table|h[1-6])\b[^>]*>', "`n")
    $text = [regex]::Replace($text, '(?s)<[^>]+>', '')

    $text = [regex]::Replace($text, '(?m)^h([1-6])\. ', { param($m) ('#' * [int]$m.Groups[1].Value) + ' ' })
    $text = [regex]::Replace($text, '(?m)^\s*\* ', '- ')
    $text = [regex]::Replace($text, '(?<![\w*])\*([^*\n]+?)\*(?![\w*])', '**$1**')
    $text = [regex]::Replace($text, '(?m)^\s*\{[a-zA-Z]+(:[^}]*)?\}\s*$', '')
    $text = [regex]::Replace($text, '\{code(:[^}]*)?\}|\{noformat\}', '')

    $text = [System.Net.WebUtility]::HtmlDecode($text)
    $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")

    if ($text.Length -gt $script:DocSyncMaxTextLength) {
        $text = $text.Substring(0, $script:DocSyncMaxTextLength)
    }

    $text = $text.Replace('<!--', '&lt;!--').Replace('-->', '--&gt;')
    return $text.Trim()
}

function Get-DocSyncJiraAcceptanceCriteria {
    <#
      Returns an array of acceptance-criteria strings in source order, or an
      empty array. The dedicated field, when set, takes precedence.
    #>
    param(
        [AllowNull()][string]$DescriptionText
    )

    $items = New-Object System.Collections.ArrayList
    if ([string]::IsNullOrWhiteSpace($DescriptionText)) { return ,@() }

    $inSection = $false
    foreach ($rawLine in ($DescriptionText -split "`n")) {
        $line = $rawLine.TrimEnd()
        $probe = $line.Trim().TrimStart('#', '*', '_', ' ').TrimEnd('*', '_', ':', ' ')

        if ($probe -match $script:DocSyncAcHeadingPattern -and $line -notmatch '^\s*-\s') {
            $inSection = $true
            continue
        }

        if ($inSection) {
            if ($line -match '^\s*#') { $inSection = $false; continue }
            if ($line -match '^\s*\*\*.+\*\*:?\s*$') { $inSection = $false; continue }
            if ($line -match '^\s*-\s+(.*\S)\s*$') {
                [void]$items.Add($Matches[1])
            }
        }
    }
    return ,($items.ToArray())
}

function Get-DocSyncJiraFieldAcceptanceCriteria {
    <#
      Converts the configured dedicated AC field value into normalized text.
      Returns $null for null or whitespace values, and throws for other types.
    #>
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    if ($Value -isnot [string]) { throw 'UNUSABLE_RESPONSE' }
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    return ConvertTo-DocSyncText -Source $Value
}
