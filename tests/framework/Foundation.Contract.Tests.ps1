Set-StrictMode -Version Latest

# Targeted contract checks over the real framework files. These are NOT full JSON Schema validation:
# no compatible JSON Schema validator is installed (Python is absent), so full JSON Schema validation is NOT VERIFIED.
# Nothing here modifies the repository.

. (Join-Path $PSScriptRoot 'SdlcTestHelpers.ps1')

$script:Root = $script:SdlcSourceRoot
$script:Cfg = Get-Content -LiteralPath (Join-Path $script:Root '.sdlc\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$script:SchemaNames = @('artifact-metadata', 'approvals', 'run-state')
$script:Schemas = @{}
foreach ($n in $script:SchemaNames) {
    $script:Schemas[$n] = Get-Content -LiteralPath (Join-Path $script:Root ('.sdlc\schemas\' + $n + '.schema.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Get-SchemaRequiredProblems {
    # Reports any 'required' name that is not declared in the sibling 'properties' object.
    param($Node, [string]$Where, $Problems)
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        $names = @($Node.PSObject.Properties.Name)
        if (($names -contains 'required') -and ($names -contains 'properties')) {
            $propNames = @($Node.properties.PSObject.Properties.Name)
            foreach ($r in @($Node.required)) {
                if ($propNames -notcontains [string]$r) { [void]$Problems.Add($Where + ' requires undefined property ' + $r) }
            }
        }
        foreach ($p in $Node.PSObject.Properties) {
            if ($p.Name -eq 'enum' -or $p.Name -eq 'required') { continue }
            Get-SchemaRequiredProblems -Node $p.Value -Where ($Where + '.' + $p.Name) -Problems $Problems
        }
    }
    elseif ($Node -is [System.Array]) {
        $i = 0
        foreach ($item in $Node) {
            Get-SchemaRequiredProblems -Node $item -Where ($Where + '[' + $i + ']') -Problems $Problems
            $i++
        }
    }
}

Describe 'Contract - JSON syntax and schema structure' {

    It 'parses the configuration and all three schemas with ConvertFrom-Json (syntax only, not JSON Schema validation)' {
        ($null -ne $script:Cfg) | Should Be $true
        foreach ($n in $script:SchemaNames) { ($null -ne $script:Schemas[$n]) | Should Be $true }
    }

    It 'declares every required property inside its sibling properties in each schema' {
        $problems = New-Object System.Collections.ArrayList
        foreach ($n in $script:SchemaNames) {
            Get-SchemaRequiredProblems -Node $script:Schemas[$n] -Where $n -Problems $problems
        }
        (@($problems).Count) | Should Be 0
    }
}

Describe 'Contract - artifacts, stages, and gates' {

    It 'defines exactly the eight deliverable artifacts' {
        $expected = @('architecture', 'code-review', 'design-review', 'impl-plan', 'implementation-log', 'pr-description', 'requirements', 'verification-report')
        $names = [string[]]@($script:Cfg.artifacts | ForEach-Object { [string]$_.name })
        [Array]::Sort($names, [StringComparer]::Ordinal)
        ($names -join ',') | Should Be ($expected -join ',')
    }

    It 'maps each artifact to its template file and each template is non-empty' {
        foreach ($a in @($script:Cfg.artifacts)) {
            ([string]$a.file) | Should Be ([string]$a.name + '.md')
            $tpl = Join-Path $script:Root ('.sdlc\templates\' + $a.name + '.md')
            (Test-Path -LiteralPath $tpl -PathType Leaf) | Should Be $true
            ((Get-Item -LiteralPath $tpl).Length -gt 0) | Should Be $true
        }
    }

    It 'lists dependsOn entries that refer only to earlier artifacts' {
        $seen = @{}
        foreach ($a in @($script:Cfg.artifacts)) {
            foreach ($d in @($a.dependsOn)) { ($seen.ContainsKey([string]$d)) | Should Be $true }
            $seen[[string]$a.name] = $true
        }
    }

    It 'binds each artifact to a declared stage that produces it' {
        $stageIds = @($script:Cfg.stages | ForEach-Object { [string]$_.id })
        foreach ($a in @($script:Cfg.artifacts)) {
            ($stageIds -contains [string]$a.stage) | Should Be $true
            $producer = @($script:Cfg.stages | Where-Object { [string]$_.id -eq [string]$a.stage -and [string]$_.artifact -eq [string]$a.name })
            ($producer.Count -eq 1) | Should Be $true
        }
    }

    It 'orders stages 1 to 8 contiguously and each stage artifact exists' {
        $orders = @($script:Cfg.stages | ForEach-Object { [int]$_.order })
        ($orders -join ',') | Should Be '1,2,3,4,5,6,7,8'
        $artifactNames = @($script:Cfg.artifacts | ForEach-Object { [string]$_.name })
        foreach ($s in @($script:Cfg.stages)) { ($artifactNames -contains [string]$s.artifact) | Should Be $true }
    }

    It 'references only defined gates from stages and matches the gate identifier pattern' {
        $gateNames = @($script:Cfg.gates.PSObject.Properties.Name)
        foreach ($g in $gateNames) { ($g -cmatch '^G[0-9]+(-C)?$') | Should Be $true }
        ($gateNames -contains 'G1-C') | Should Be $true
        foreach ($s in @($script:Cfg.stages)) {
            foreach ($g in @($s.gates)) { ($gateNames -contains [string]$g) | Should Be $true }
        }
    }

    It 'uses pr-description as the canonical PR artifact and does not reintroduce the retired pr-package label' {
        $names = @($script:Cfg.artifacts | ForEach-Object { [string]$_.name })
        ($names -contains 'pr-description') | Should Be $true
        ($names -contains 'pr-package') | Should Be $false
        $hits = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'scripts\sdlc') -Recurse -File | Select-String -SimpleMatch 'pr-package')
        $hits += @(Get-ChildItem -LiteralPath (Join-Path $script:Root '.sdlc\templates') -File | Select-String -SimpleMatch 'pr-package')
        $hits.Count | Should Be 0
    }
}

Describe 'Contract - run ID pattern and snapshot scope' {

    It 'accepts every valid run ID fixture and rejects every invalid one (case-sensitive, within max length)' {
        $fixture = Get-Content -LiteralPath (Join-Path $script:Root 'tests\fixtures\run-ids.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $pattern = [string]$script:Cfg.runs.runIdPattern
        $max = [int]$script:Cfg.runs.runIdMaxLength
        foreach ($id in @($fixture.valid)) {
            (($id -cmatch $pattern) -and ($id.Length -le $max)) | Should Be $true
        }
        foreach ($id in @($fixture.invalid)) {
            (($id -cmatch $pattern) -and ($id.Length -le $max)) | Should Be $false
        }
    }

    It 'keeps the real snapshot include scope empty so no repository is approved by default (design A-03)' {
        (@($script:Cfg.snapshot.codeScope.include).Count) | Should Be 0
    }
}

Describe 'Contract - script parameter contracts and protected paths' {

    It 'declares the parameters that the tests and design rely on in each framework script' {
        $expectedParams = @{
            'initialize-run.ps1'  = @('RunId')
            'validate.ps1'        = @('RunId', 'Apply')
            'sanitize.ps1'        = @('Path')
            'snapshot.ps1'        = @('RunId', 'Record')
            'approve.ps1'         = @('RunId', 'Artifact', 'Checkpoint', 'TaskId')
            'commit-approved.ps1' = @('RunId', 'Artifact', 'DryRun')
            'check-entry.ps1'     = @('RunId', 'Stage', 'Enter')
            'record-code-review.ps1' = @('RunId', 'Verdict')
        }
        foreach ($file in $expectedParams.Keys) {
            $path = Join-Path $script:Root ('scripts\sdlc\' + $file)
            (Test-Path -LiteralPath $path -PathType Leaf) | Should Be $true
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
            (@($errors).Count) | Should Be 0
            $names = @($ast.ParamBlock.Parameters | ForEach-Object { [string]$_.Name.VariablePath.UserPath })
            foreach ($req in $expectedParams[$file]) { ($names -contains $req) | Should Be $true }
        }
    }

    It 'keeps run state, the MCP configuration, and the design document implementation-protected' {
        $prot = @($script:Cfg.paths.implementationProtected)
        ($prot -contains '.sdlc/runs/**') | Should Be $true
        ($prot -contains '.mcp.json') | Should Be $true
        ($prot -contains 'docs/agent-framework-design.md') | Should Be $true
    }
}
