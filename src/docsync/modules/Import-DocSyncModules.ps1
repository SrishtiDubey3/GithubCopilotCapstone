Set-StrictMode -Version 2.0

$script:DocSyncModuleNames = @(
    'DocSync.Sanitize',
    'DocSync.Config',
    'DocSync.Preflight',
    'DocSync.Credentials',
    'DocSync.Http',
    'DocSync.Text',
    'DocSync.Source.GitHub',
    'DocSync.Source.Jira',
    'DocSync.Source.Confluence',
    'DocSync.Document',
    'DocSync.ExistingDocument',
    'DocSync.Sync',
    'DocSync.Output',
    'DocSync.Summary'
)

foreach ($moduleName in $script:DocSyncModuleNames) {
    $modulePath = Join-Path -Path $PSScriptRoot -ChildPath ($moduleName + '.psm1')
    Import-Module -Name $modulePath -Force -Global -DisableNameChecking
}
