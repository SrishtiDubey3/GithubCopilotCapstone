$ErrorActionPreference = 'Stop'

$raw = [Console]::In.ReadToEnd()
$payload = $raw | ConvertFrom-Json

$writeTools = @('edit', 'create', 'apply_patch', 'str_replace_editor', 'bash', 'powershell')
$protectedPattern = 'run-state\.json|approvals\.json'

if (($writeTools -contains [string]$payload.toolName) -and ($raw -match $protectedPattern)) {
    $reason = 'Direct modification of run-state.json or approvals.json is prohibited. Use the approved workflow instead.'
    [Console]::Out.Write((@{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress))
}
exit 0
