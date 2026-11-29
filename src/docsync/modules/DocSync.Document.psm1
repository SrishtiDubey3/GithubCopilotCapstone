Set-StrictMode -Version 2.0

$script:DocSyncDocumentTitle = '# Project Documentation'
$script:DocSyncDocumentMarker = '<!-- docsync:document -->'
$script:DocSyncSectionNames = @('github', 'jira', 'confluence')
$script:DocSyncSectionTitles = @{
    github     = 'GitHub Repository'
    jira       = 'Jira Issue'
    confluence = 'Confluence Page'
}

function Get-DocSyncSectionTitle {
    param([Parameter(Mandatory = $true)][string]$Name)
    return $script:DocSyncSectionTitles[$Name]
}

function Format-DocSyncBody {
    <#
      Trims trailing whitespace so that extraction round-trips exactly.
    #>
    param([AllowNull()][string]$Body)
    if ($null -eq $Body) { return 'Source unavailable' }
    $text = $Body.Replace("`r`n", "`n").TrimEnd()
    if ($text.Length -eq 0) { return 'Not Available' }
    return $text
}

function New-DocSyncDocument {
    <#
      Renders the complete document from a hashtable of section bodies keyed by
      github, jira and confluence. The output uses LF line endings and ends
      with a single newline.
    #>
    param([Parameter(Mandatory = $true)][hashtable]$Bodies)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($script:DocSyncDocumentTitle + "`n")
    [void]$sb.Append($script:DocSyncDocumentMarker + "`n")

    foreach ($name in $script:DocSyncSectionNames) {
        [void]$sb.Append("`n")
        [void]$sb.Append('<!-- docsync:section-begin: ' + $name + ' -->' + "`n")
        [void]$sb.Append('## ' + (Get-DocSyncSectionTitle -Name $name) + "`n")
        [void]$sb.Append("`n")
        [void]$sb.Append((Format-DocSyncBody -Body $Bodies[$name]) + "`n")
        [void]$sb.Append('<!-- docsync:section-end: ' + $name + ' -->' + "`n")
    }
    return $sb.ToString()
}
