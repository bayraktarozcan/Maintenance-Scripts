# Pester 5 static tests for Tools/Update-Components.ps1.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares the script scope between blocks and Invoke-Expression evaluates source text that reads those variables.')]
param()
# Runtime behavior is verified manually; these tests pin the standing
# contract: no self-elevation, no execution-policy bypass, UTF-8 BOM logging,
# -Check mode, two phases with one live line per component and a closing total,
# Python/Node runtime updates via winget,
# robust winget table parsing (--upgrade-available + fixed-width + honest Unknown status),
# Python winget ID resolution (Get-PythonWingetId/Resolve-PythonWingetPackage),
# pip outdated JSON parsing that reports Unknown instead of an empty list, npm
# post-update recheck, and command patterns.
# pipx is tracked as the tool and its managed packages separately, one line
# per package with its from and to versions, never through upgrade-all.
# The Python inventory reads py --list and pymanager list, and counts each
# non-default interpreter's outdated pip packages from its JSON array.
# Never executes the script or package managers.

BeforeAll {
    $script:PsPath = Join-Path $PSScriptRoot '..\Tools\Update-Components.ps1'
    $script:Text = [System.IO.File]::ReadAllText($script:PsPath) -replace "`r`n", "`n"
    $script:Lines = $script:Text -split "`n"

    # The engine resolves product text through the shared helper. English is the
    # default; the nonexistent config below keeps every assertion on English.
    . (Join-Path $PSScriptRoot '..\Tools\Get-ProjectText.ps1')
    $script:ProjectTextConfigPath = Join-Path $PSScriptRoot 'no-such-language-config.ini'

    # Load the shipped console formatter and log writer, so the runtime
    # assertions below exercise the real code without running the script.
    $sourceTokens = $null
    $sourceErrors = $null
    $sourceAst = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$sourceTokens, [ref]$sourceErrors)
    foreach ($functionName in @('Write-Log', 'Write-UpdateComponentsConsoleLine', 'Format-ConsoleLine', 'Get-ConsoleWidth')) {
        $sourceFunction = @($sourceAst.FindAll({ param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $true))[0]
        $sourceFunction | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($sourceFunction.Extent.Text))
    }

    # The loaded functions read the script-level constants; evaluate those
    # top-level assignments before any assertion runs.
    foreach ($stmt in $sourceAst.EndBlock.Statements) {
        if ($stmt -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $stmt.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $stmt.Left.VariablePath.UserPath -like 'script:*') {
            Invoke-Expression $stmt.Extent.Text
        }
    }
}

Describe 'Update-Components static hygiene' {
    It 'Never self-elevates' {
        $script:Text | Should -Not -Match 'RunAs|Start-Process|-Verb RunAs'
    }

    It 'Never passes -ExecutionPolicy Bypass' {
        $script:Text | Should -Not -Match 'Bypass'
    }

    It 'Uses CmdletBinding and Stop error action' {
        $script:Text | Should -Match '\[CmdletBinding\(\)\]'
        $script:Text | Should -Match '\$ErrorActionPreference\s*=\s*.Stop.'
    }

    It 'Declares -Check and -ReportPath parameters' {
        $script:Text | Should -Match '\[switch\]\$Check'
        $script:Text | Should -Match '\[string\]\$ReportPath'
    }
}

Describe 'Update-Components JSON report and pip fallback' {
    It 'Defines JSON report writer and schema fields' {
        $script:Text | Should -Match 'function Write-UpdateComponentsReport'
        $script:Text | Should -Match 'schemaVersion\s*=\s*1'
        $script:Text | Should -Match 'executionCompleted'
        $script:Text | Should -Match "ConvertTo-Json -Depth 8"
        $script:Text | Should -Match 'JSON report written'
    }

    It 'Writes report for check and execute modes without making check-mode changes' {
        $script:Text | Should -Match 'Write-UpdateComponentsReport -ExecutionCompleted:\$false'
        $script:Text | Should -Match 'Write-UpdateComponentsReport -ExecutionCompleted:\$true'
        $script:Text | Should -Match 'if \(\$Check\) \{[\s\S]*?Write-UpdateComponentsReport[\s\S]*?exit \$\(if \(\$script:OverallFailed\)'
    }

    It 'Uses pip --report first and pip index versions fallback without fast-deps' {
        $script:Text | Should -Match 'pip install --upgrade --dry-run --ignore-installed --report'
        $script:Text | Should -Match "function Get-LatestFromIndexVersions"
        $script:Text | Should -Match '\(& \$script:PythonCommand -m pip index versions pip 2>&1 \| Out-String\)'
        $script:Text | Should -Match 'fast-deps is not a supported --use-feature on pip 26\.x'
        $script:Text | Should -Not -Match '--use-feature(?:=|\s+)fast-deps'
    }
}

Describe 'Update-Components command patterns' {
    It 'Upgrades Python runtime via winget or pymanager with detected IDs' {
        $script:Text | Should -Match 'Get-PythonWingetId'
        $script:Text | Should -Match 'Resolve-PythonWingetPackage'
        $script:Text | Should -Match 'Get-WingetPackageStatus'
        $script:Text | Should -Match '@\(.+upgrade.+--id.+pyExecId.+--exact.+--accept-source-agreements.+--accept-package-agreements'
        $script:Text | Should -Match 'Get-PyManagerRuntimeLatest'
        $script:Text | Should -Match '''install'', ''--update'', \$script:PyManagerTag'
        $script:Text | Should -Match 'PyUpdateVia'
    }

    It 'Never uses the install manager package as the runtime target' {
        # Regression: the manager's winget package version (26.5.240.0) was
        # compared against the runtime version (3.15.2) and planned a bogus
        # runtime update; the second run then treated "no manager upgrade" as
        # "runtime up to date" while 3.15.3 was already released.
        # The manager package id may appear only in the reporting-only
        # version read; it must never enter runtime resolution or upgrading.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        foreach ($name in @('Resolve-PythonWingetPackage', 'Get-PyManagerRuntimeLatest')) {
            $func = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
            }, $true))[0]
            $func | Should -Not -BeNullOrEmpty
            $func.Extent.Text | Should -Not -Match 'Python\.PythonInstallManager'
            $func.Extent.Text | Should -Not -Match 'PythonManagerWingetId'
        }
        $reportFunc = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-PythonManagerVersion'
        }, $true))[0]
        $reportFunc | Should -Not -BeNullOrEmpty
        $reportFunc.Extent.Text | Should -Match '--id., \$script:PythonManagerWingetId, .--exact.'
        $reportFunc.Extent.Text | Should -Not -Match 'Run-Command'
        $script:PythonManagerWingetId | Should -Be 'Python.PythonInstallManager'
        $script:Text | Should -Not -Match "upgrade.+Python\.PythonInstallManager"
        $script:Text | Should -Not -Match "upgrade.+PythonManagerWingetId"
        $script:Text | Should -Match 'function Resolve-PythonWingetPackage'
        $script:Text | Should -Match 'function Get-PyManagerRuntimeLatest'
        $script:Text | Should -Match "'list', '--online', '-1', '-f', 'jsonl'"
        $script:Text | Should -Match 'Compare-ToolVersion -Candidate .+pyMgr\.Version'
        $script:Text | Should -Match 'NameQuery'
    }

    It 'Names every external command and package identity once' {
        $script:WingetCommand | Should -Be 'winget'
        $script:PythonCommand | Should -Be 'py'
        $script:PythonManagerCommand | Should -Be 'pymanager'
        $script:NpmCommand | Should -Be 'npm'
        $script:NodeCommand | Should -Be 'node'
        $script:PwshCommand | Should -Be 'pwsh'
        $script:PythonWingetIdFamily | Should -Be 'Python.Python'
        $script:PythonWingetIdPrefix | Should -Be 'Python.Python.'
        $script:PowerShellWingetId | Should -Be 'Microsoft.PowerShell'
    }

    It 'Keeps the plan, result and component vocabulary stable' {
        $script:StateSkip | Should -Be 'Skip'
        $script:StateUpdateAvailable | Should -Be 'Update available'
        $script:StateUpToDate | Should -Be 'Up to date'
        $script:StateSkipped | Should -Be 'Skipped'
        $script:StateUnknown | Should -Be 'Unknown'
        $script:StateUpdated | Should -Be 'Updated'
        $script:StateError | Should -Be 'Error'
        $script:StatePartiallyUpdated | Should -Be 'Partially updated'
        ($script:Components.Values -join ',') | Should -Be 'Python runtime,pip,pip packages,pipx,pipx packages,Node.js runtime,npm,npm packages,gitleaks,actionlint,lychee,PowerShell 7,Pester,PSScriptAnalyzer'
    }

    It 'Upgrades pip via py -m pip install --upgrade pip' {
        $script:Text | Should -Match '@\(.+-m.+pip.+install.+--upgrade.*pip.'
    }

    It 'Lists outdated pip packages with JSON format' {
        $script:Text | Should -Match 'pip list --outdated --format=json'
    }

    It 'Uses Get-PipOutdated helper for package detection' {
        $script:Text | Should -Match 'function Get-PipOutdated'
        $script:Text | Should -Match 'ConvertFrom-Json'
    }

    It 'Upgrades each outdated pip package by name' {
        $script:Text | Should -Match '@\(.+-m.+pip.+install.+--upgrade'
    }

    It 'Upgrades npm globally to latest' {
        $script:Text | Should -Match '@\(.+install.+--global.+npm@latest'
    }

    It 'Upgrades global npm packages to latest' {
        $script:Text | Should -Match 'npm.+install.+--global.+\$name@\$toVer'
        $script:Text | Should -Match 'Get-NpmOutdatedGlobal'
        $script:Text | Should -Not -Match "npm', @\('update', '--global'\)"
    }

    It 'Allows install scripts only for the package being installed' {
        # Regression: without a scoped allow, npm's allowScripts policy blocks
        # the postinstall of global tools (@opencode/cli, 2026-11-05 log) and
        # the install silently completes without its lifecycle scripts.
        $script:Text | Should -Match ([regex]::Escape("'--allow-scripts=npm'"))
        $script:Text | Should -Match '--allow-scripts=\$name'
        $script:Text | Should -Not -Match 'dangerously-allow-all-scripts'
    }

    It 'Upgrades Node.js LTS via winget' {
        $script:NodeJsWingetId | Should -Be 'OpenJS.NodeJS.LTS'
        $script:Text | Should -Match '\$nodeWingetId = \$script:NodeJsWingetId'
        $script:Text | Should -Match '@\(.+upgrade.+--id.+nodeExecId.+--exact.+--accept-source-agreements.+--accept-package-agreements'
    }

    It 'Uses robust winget parsing and honest unknown handling' {
        $script:Text | Should -Match 'function ConvertFrom-WingetTable'
        $script:Text | Should -Match 'function Get-WingetTableField'
        $script:Text | Should -Match 'function Invoke-WingetList'
        $script:Text | Should -Match 'function Resolve-WingetPackage'
        $script:Text | Should -Match 'function Get-WingetPackageStatus'
        $script:Text | Should -Match '--upgrade-available'
        $script:Text | Should -Match 'Microsoft\.WinGet\.Client'
        $script:Text | Should -Match "'Unknown'|Unknown"
        $script:Text | Should -Match 'target version not determined'
    }

    It 'Retains Check-WingetUpdateAvailable compatibility wrapper' {
        $script:Text | Should -Match 'function Check-WingetUpdateAvailable'
        $script:Text | Should -Match 'Compatibility wrapper'
        $script:Text | Should -Match 'callers must treat \$null as unknown'
    }
}

Describe 'Update-Components download progress' {
    It 'Announces each download before the child command runs' {
        $script:Text | Should -Match 'Write-Log \(T \(''Downloading: \{0\}\.\.\.'' -f \$Description\) \(''İndiriliyor: \{0\}\.\.\.'' -f \$Description\)\) ''STEP'''
        $checkBlock = [regex]::Match($script:Text, 'if \(\$Check\) \{[\s\S]*?return 0\s*\}')
        $checkBlock.Success | Should -BeTrue
        $checkBlock.Value | Should -Not -Match 'Downloading:'
        $script:Text.IndexOf('Downloading: {0}') | Should -BeGreaterThan $checkBlock.Index
    }

    It 'Keeps the raw command in the debug line for diagnostics' {
        $script:Text | Should -Match 'Write-Log \(T \(''Running: \{0\} \{1\}'' -f \$Command, \(\$Arguments -join '' ''\)\) \(''Çalıştırılıyor: \{0\} \{1\}'''
    }
}

Describe 'Update-Components host tools' {
    BeforeAll {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:PsPath, [ref]$tokens, [ref]$errors)
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Compare-ToolVersion'
        }, $true)
        if (-not $definition) { throw 'Compare-ToolVersion not found' }
        . ([scriptblock]::Create($definition.Extent.Text))
    }

    It 'Covers gitleaks, actionlint, lychee, PowerShell 7 and Pester' {
        $script:Text | Should -Match '\$script:HostToolWingetIds = @\{'
        $script:Text | Should -Match "'gitleaks'\s*=\s*'Gitleaks\.Gitleaks'"
        $script:Text | Should -Match "'actionlint'\s*=\s*'rhysd\.actionlint'"
        $script:Text | Should -Match "'lychee'\s*=\s*'lycheeverse\.lychee'"
        $script:Text | Should -Match 'foreach \(\$tool in \$script:HostTools\)'
        ($script:HostTools -join ',') | Should -Be 'gitleaks,actionlint,lychee'
        (($script:HostToolWingetIds.Keys | Sort-Object) -join ',') | Should -Be (($script:HostTools | Sort-Object) -join ',')
        $script:Text | Should -Match 'Set-Plan \$script:Components\.PowerShell'
        $script:Text | Should -Match 'Set-Plan \$script:Components\.Pester'
    }

    It 'Covers PSScriptAnalyzer as a PSGallery module row like Pester' {
        # PSScriptAnalyzer was the one installed developer tool that no
        # updater covered: winget does not know the module and the gate
        # does not invoke it. Its row mirrors the Pester pattern exactly
        # (ListAvailable current, Find-Module latest, Update-Module apply).
        $script:Text | Should -Match 'PSScriptAnalyzer = ''PSScriptAnalyzer'''
        $script:Text | Should -Match 'Get-Module -ListAvailable PSScriptAnalyzer'
        $script:Text | Should -Match 'Find-Module PSScriptAnalyzer'
        $script:Text | Should -Match 'Set-Plan \$script:Components\.PSScriptAnalyzer'
        $script:Text | Should -Match 'Update-Module PSScriptAnalyzer -Force'
        $script:Text | Should -Match 'Set-Result \$script:Components\.PSScriptAnalyzer'
    }

    It 'Compares versions numerically instead of as raw strings' {
        $script:Text | Should -Match 'function Compare-ToolVersion'
        $script:Text | Should -Not -Match 'Available\s+-ne\s+\$'
        $script:Text | Should -Match 'Compare-ToolVersion -Candidate \$tStatus\.Available'
        $script:Text | Should -Match 'Compare-ToolVersion -Candidate \$pwshStatus\.Available'
    }

    It 'Upgrades host tools through exact winget IDs' {
        $script:Text | Should -Match "Run-Command \`$script:WingetCommand @\('upgrade', '--id', \`$hid, '--exact'"
    }

    It 'Treats trailing zero components as the same version' {
        Compare-ToolVersion -Candidate '7.7.0.0' -Current '7.7.0' | Should -Be 'Same'
        Compare-ToolVersion -Candidate '7.7.0' -Current '7.7.0.0' | Should -Be 'Same'
        Compare-ToolVersion -Candidate '7.7.1' -Current '7.7.0.0' | Should -Be 'Newer'
        Compare-ToolVersion -Candidate '7.6.9' -Current '7.7.0' | Should -Be 'Older'
        Compare-ToolVersion -Candidate '' -Current '7.7.0' | Should -Be 'Unknown'
        Compare-ToolVersion -Candidate 'not installed' -Current '7.7.0' | Should -Be 'Unknown'
    }
}

Describe 'Update-Components Check mode' {
    It 'Respects -Check switch in Run-Command' {
        $script:Text | Should -Match 'if \(\$Check\)'
        $script:Text | Should -Match '\[CHECK MODE\]'
        $script:Text | Should -Match 'return 0'
    }

    It 'Closes phase 1 in CHECK MODE and exits honestly' {
        $script:Text | Should -Match 'Show-PhaseOneTotals'
        $script:Text | Should -Match 'CHECK MODE:'
        $script:Text | Should -Match 'exit \$\(if \(\$script:OverallFailed\) \{ 1 \} else \{ 0 \}\)'
        $script:Text | Should -Match '\$uncheckedPlan = @\(\$script:Plan \| Where-Object \{ \$_\.Action -eq \$script:StateUnknown \}\)'
    }
}

Describe 'Update-Components two-phase tables' {
    It 'Declares Plan and Result collectors' {
        $script:Text | Should -Match '\$script:Plan = @'
        $script:Text | Should -Match '\$script:Result = @'
    }

    It 'Has Show-PlanItems and phase total functions, no duplicate tables' {
        $script:Text | Should -Match 'function Show-PlanItems'
        $script:Text | Should -Match 'function Show-PhaseOneTotals'
        $script:Text | Should -Match 'function Show-PhaseTotals'
        $script:Text | Should -Not -Match 'function Show-PlanTable'
        $script:Text | Should -Not -Match 'function Show-ResultTable'
    }

    It 'Output is readable text (no box drawing, no repeated tables)' {
        $script:Text | Should -Not -Match 'Write-Log "Plan:"'
        $script:Text | Should -Not -Match 'Write-Log "Results:"'
        $script:Text | Should -Not -Match '╔|╚|║'
    }

    It 'Prints detected package names once, where they are found' {
        $script:Text | Should -Match 'Write-Log "      - \$item"'
        $script:Text | Should -Match 'Show-PlanItems -Component \$script:Components\.PipPackages'
        $script:Text | Should -Match 'Show-PlanItems -Component \$script:Components\.PipxPackages'
        $script:Text | Should -Match 'Show-PlanItems -Component \$script:Components\.NpmPackages'
        $script:Text | Should -Match '\$planRow\.Items = @\(\$outdated'
        $script:Text | Should -Match '\$planRow\.Items = @\(\$pipxOutdatedPkgs'
        $script:Text | Should -Match '\$planRow\.Items = @\(\$npmOutdated'
    }

    It 'Closes phase 1 with a count and the component names' {
        $script:Text | Should -Match '\$updates = @\(\$script:Plan \| Where-Object \{ \$_.Action -eq \$script:StateUpdateAvailable \}\)'
        $script:Text | Should -Match '\$names = \(\$updates \| ForEach-Object \{ Get-ComponentLabel \$_\.Component \}\) -join '', '''
        $script:Text | Should -Match '1/2 Found \{0\} update\(s\): \{1\}'
        $script:Text | Should -Match '1/2 \{0\} güncelleme bulundu: \{1\}'
    }

    It 'Highlights update-available rows and counts phase 2 successes' {
        $script:Text | Should -Match '\$liveLevel = if \(\$Action -eq \$script:StateUpdateAvailable\) \{ ''UPDATE'' \}'
        $script:Text | Should -Match '\$applied = @\(\$ResultRows \| Where-Object \{ \$plannedNames -contains \$_.Component -and \$_.Status -in @\(\$script:StateUpdated, \$script:StateUpToDate\) \}\)'
        $script:Text | Should -Match '2/2 \{0\} of \{1\} component update\(s\) applied successfully'
    }

    It 'Shows live detection and execution phases' {
        $script:Text | Should -Match '1/2 Checking'
        $script:Text | Should -Match '2/2 Applying'
        $script:Text | Should -Match 'Python/winget|pip|npm|Node\.js'
    }

    It 'Streams one live line per component without repeating it at the end' {
        $script:Text | Should -Match 'Write-Log "    \$\(Get-ComponentLabel \$Component\): \$\(Get-ActionLabel \$Action\)\$range\$detail" \$liveLevel'
        $script:Text | Should -Match 'Write-Log "    \$\(Get-ComponentLabel \$Component\): \$\(Get-ActionLabel \$Status\) \[\$after\]\$detail" \$rowLevel'
        $script:Text | Should -Match '\$planned = @\(\$script:Plan \| Where-Object \{ \$_.Component -eq \$Component -and \$_.Action -eq \$script:StateUpdateAvailable \}\)'
        $script:Text | Should -Match 'if \(\$planned\.Count -eq 0\) \{ return \}'
        $script:Text | Should -Match 'only per-component line'
        $script:Text | Should -Match 'Everything else was already shown in phase 1; repeating it is noise'
    }

    It 'Guards the phase 2 header on a non-empty plan' {
        $script:Text | Should -Match '\$plannedCount = @\(\$script:Plan \| Where-Object \{ \$_\.Action -eq \$script:StateUpdateAvailable \}\)\.Count'
        $script:Text | Should -Match 'if \(\$plannedCount -gt 0\) \{ Write-Log "" \}'
    }

    It 'Emits the Applying header only when updates were planned' {
        $match = [regex]::Match($script:Text, '(?s)if \(\$plannedCount -gt 0\) \{\s+Write-Log \(T ''2/2 Applying\.\.\.'' ''2/2 Uygulanıyor\.\.\.''\) ''STEP''\s+\}')
        $match.Success | Should -BeTrue
        $savedLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        try {
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') [void]$script:Captured.Add($Message) }
            foreach ($count in @(0, 1)) {
                $script:Captured = New-Object System.Collections.ArrayList
                $plannedCount = $count
                Invoke-Expression $match.Value
                if ($count -eq 0) {
                    $script:Captured.Count | Should -Be 0
                } else {
                    $script:Captured | Should -Contain '2/2 Applying...'
                }
            }
        } finally {
            if ($null -ne $savedLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedLog.ScriptBlock -Force }
            else { Remove-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue }
        }
    }

    It 'Emits item lines only for a component that has items' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $wanted = @('Write-Log', 'Show-PlanItems')
        $funcs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $funcs.Count | Should -Be 2
        $snippet = ($funcs | ForEach-Object { $_.Extent.Text }) -join "`n"

        $savedLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        $savedPlan = Get-Variable -Name Plan -Scope Script -ErrorAction SilentlyContinue
        try {
            Invoke-Expression $snippet
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') [void]$script:CapturedItems.Add($Message) }
            $script:CapturedItems = New-Object System.Collections.ArrayList
            $script:Plan = @(
                @{ Component = 'pip packages' }
                @{ Component = 'pipx packages'; Items = @('ggshield 1.56.1') }
            )

            Show-PlanItems -Component $script:Components.PipPackages
            $script:CapturedItems.Count | Should -Be 0
            Show-PlanItems -Component 'unknown component'
            $script:CapturedItems.Count | Should -Be 0
            Show-PlanItems -Component 'pipx packages'
            $script:CapturedItems.Count | Should -Be 1
            $script:CapturedItems[0] | Should -BeExactly '      - ggshield 1.56.1'
        } finally {
            if ($null -ne $savedLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedLog.ScriptBlock -Force }
            else { Remove-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue }
            if ($null -ne $savedPlan) { Set-Variable -Name Plan -Scope Script -Value $savedPlan.Value -Force }
            else { Remove-Variable -Name Plan -Scope Script -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Update-Components pipx reporting' {
    It 'Keeps pipx itself and pipx-managed packages in separate rows' {
        $script:Text | Should -Match 'Pipx\s+= ''pipx'''
        $script:Text | Should -Match 'PipxPackages\s+= ''pipx packages'''
        $script:Text | Should -Match '(?s)\$script:Plan = @\(\s*foreach \(\$componentName in \$script:Components\.Values\)'
        $script:Text | Should -Match '(?s)\$script:Result = @\(\s*foreach \(\$componentName in \$script:Components\.Values\)'
    }

    It 'Plans the tool with real versions and its packages with per-package items' {
        $script:Text | Should -Match 'Set-Plan \$script:Components\.Pipx \$script:StateUpdateAvailable \$pipxCurrent \$pipxLatest'
        $script:Text | Should -Match 'Set-Plan \$script:Components\.PipxPackages \$script:StateUpdateAvailable'
        $script:Text | Should -Match '\$planRow\.Items = @\(\$pipxOutdatedPkgs \| ForEach-Object'
        $script:Text | Should -Match '\$planRow\.Details = \$planRow\.Items -join'
        $script:Text | Should -Match "Show-PlanItems -Component \`$script:Components\.PipxPackages"
        $script:Text | Should -Not -Match 'package\(s\) \+ pipx'
    }

    It 'Upgrades pipx through the manager that installed it' {
        # Regression: "py -m pipx upgrade pipx" needs a pipx-managed pipx venv and
        # failed on every host where pipx is a plain pip package (the documented
        # "py -m pip install pipx" setup), after pip had already upgraded it.
        $script:Text | Should -Not -Match 'upgrade-all'
        $script:Text | Should -Match 'function Resolve-PipxUpgradePlan'
        $script:Text | Should -Match 'function Get-PipxInstallMode'
        $script:Text | Should -Match "Kind = 'self'; Arguments = @\('-m', 'pipx', 'upgrade', 'pipx'\)"
        $script:Text | Should -Match "Kind = 'pip'; Arguments = @\('-m', 'pip', 'install', '--upgrade', 'pipx'\)"
        $script:Text | Should -Match 'Run-Command \$script:PythonCommand \$pipxUpgrade\.Arguments'
        $script:Text | Should -Match 'Run-Command \$script:PythonCommand @\(''-m'', ''pipx'', ''upgrade'', \$pkg\.name\)'
        $script:Text | Should -Match 'Upgrading \{0\} \(\{1\} -> \{2\}\)'
        $script:Text | Should -Match '\$pipxPkgDetails \+= "\$\(\$pkg\.name\)'
    }

    It 'Re-reads the installed pipx version instead of trusting the plan copy' {
        # The pip packages step runs first and may already have upgraded pipx;
        # a second command would then fail or do nothing while reporting an error.
        $script:Text | Should -Match '\$pipxInstalledNow = Get-PipxVersion'
        $script:Text | Should -Match 'Resolve-PipxUpgradePlan -Installed \$pipxInstalledNow -Target \$pipxRow\.Target -Mode \(Get-PipxInstallMode\)'
        $script:Text | Should -Match 'Set-Result \$script:Components\.Pipx \$script:StateUpdated \$pipxRow\.Current \$pipxInstalledNow'
        $script:Text | Should -Match 'pipx install mode not determined'
        $script:Text | Should -Match 'Set-Result \$script:Components\.Pipx \$script:StateSkipped \$pipxRow\.Current'
        $script:Text | Should -Match 'upgrade finished without reaching'
    }

    It 'Reports the tool and its packages as separate results' {
        $script:Text | Should -Match 'Set-Result \$script:Components\.Pipx \$script:StateUpdated \$pipxRow\.Current \$pipxAfter'
        $script:Text | Should -Match 'Set-Result \$script:Components\.PipxPackages \$status'
    }

    It 'Reports an unreadable pipx list as Unknown instead of up to date' {
        $script:Text | Should -Match 'function Get-PipxList'
        $script:Text | Should -Match 'return \$null'
        $script:Text | Should -Match 'return ,@\(\)'
        $script:Text | Should -Match 'Set-Plan \$script:Components\.PipxPackages \$script:StateUnknown'
        $script:Text | Should -Match 'pipx list could not be read'
    }

    It 'Renders a single version when current and target match' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $wanted = @('Get-ComponentLabel', 'Get-ActionLabel', 'Set-Plan')
        $funcs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $funcs.Count | Should -Be 3
        $snippet = ($funcs | ForEach-Object { $_.Extent.Text }) -join "`n"

        $savedLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        $savedPlan = Get-Variable -Name Plan -Scope Script -ErrorAction SilentlyContinue
        try {
            Invoke-Expression $snippet
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') [void]$script:CapturedPlan.Add($Message) }
            $script:Plan = @(@{ Component = $script:Components.Pipx; Action = $script:StateSkip; Current = ''; Target = ''; Details = '' })
            $cases = @(
                @{ Action = 'Up to date';       Current = '1.19.1'; Target = '1.19.1'; Expected = '    pipx: Up to date [1.19.1]' }
                @{ Action = 'Update available'; Current = '1.19.1'; Target = '1.20.0'; Expected = '    pipx: Update available [1.19.1 -> 1.20.0]' }
                @{ Action = 'Unknown';          Current = '1.19.1'; Target = '';       Expected = '    pipx: Unknown [1.19.1]' }
            )
            foreach ($case in $cases) {
                $script:CapturedPlan = New-Object System.Collections.ArrayList
                Set-Plan $script:Components.Pipx $case.Action $case.Current $case.Target
                $script:CapturedPlan.Count | Should -Be 1
                $script:CapturedPlan[0] | Should -BeExactly $case.Expected
            }
        } finally {
            if ($null -ne $savedLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedLog.ScriptBlock -Force }
            else { Remove-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue }
            if ($null -ne $savedPlan) { Set-Variable -Name Plan -Scope Script -Value $savedPlan.Value -Force }
            else { Remove-Variable -Name Plan -Scope Script -ErrorAction SilentlyContinue }
        }
    }
}
Describe 'Update-Components pipx install mode decision' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $wanted = @('Resolve-PipxInstallMode', 'Resolve-PipxUpgradePlan')
        $funcs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $funcs.Count | Should -Be 2
        $script:PipxPure = ($funcs | ForEach-Object { $_.Extent.Text }) -join "`n"
    }

    It 'Reads the install mode from the pipx list and pip show output' {
        Invoke-Expression $script:PipxPure
        Resolve-PipxInstallMode -ListJson '{"venvs":{"pipx":{"metadata":{"main_package":{"package":"pipx"}}}}}' -ShowOutput '' | Should -BeExactly 'pipx'
        Resolve-PipxInstallMode -ListJson '{"venvs":{"ggshield":{"metadata":{"main_package":{"package":"ggshield"}}}}}' -ShowOutput "Name: pipx`nVersion: 1.21.0" | Should -BeExactly 'pip'
        Resolve-PipxInstallMode -ListJson '{}' -ShowOutput '' | Should -BeExactly 'unknown'
        Resolve-PipxInstallMode -ListJson '' -ShowOutput 'Name: ggshield' | Should -BeExactly 'unknown'
        Resolve-PipxInstallMode -ListJson 'not json' -ShowOutput '' | Should -BeExactly 'unknown'
    }

    It 'Calls the owning manager and skips a target already reached' {
        Invoke-Expression $script:PipxPure
        $self = Resolve-PipxUpgradePlan -Installed '1.20.0' -Target '1.21.1' -Mode 'pipx'
        $self.Kind | Should -BeExactly 'self'
        ($self.Arguments -join ' ') | Should -BeExactly '-m pipx upgrade pipx'

        $pip = Resolve-PipxUpgradePlan -Installed '1.20.0' -Target '1.21.1' -Mode 'pip'
        $pip.Kind | Should -BeExactly 'pip'
        ($pip.Arguments -join ' ') | Should -BeExactly '-m pip install --upgrade pipx'

        $done = Resolve-PipxUpgradePlan -Installed '1.21.1' -Target '1.21.1' -Mode 'pip'
        $done.Kind | Should -BeExactly 'done'
        @($done.Arguments).Count | Should -Be 0

        $unknown = Resolve-PipxUpgradePlan -Installed '1.20.0' -Target '1.21.1' -Mode 'unknown'
        $unknown.Kind | Should -BeExactly 'unknown'
        @($unknown.Arguments).Count | Should -Be 0
    }

    It 'Does not treat an unreadable installed version as a reached target' {
        Invoke-Expression $script:PipxPure
        $case = Resolve-PipxUpgradePlan -Installed 'unknown' -Target '1.21.1' -Mode 'pip'
        $case.Kind | Should -BeExactly 'pip'
        $case = Resolve-PipxUpgradePlan -Installed '' -Target '1.21.1' -Mode 'pipx'
        $case.Kind | Should -BeExactly 'self'
    }
}

Describe 'Update-Components logging and structure' {
    It 'Defines Write-Log helper with timestamp and level' {
        $script:Text | Should -Match 'function Write-Log'
        $script:Text | Should -Match 'Get-Date -Format'
    }

    It 'Writes a phase separator as a genuinely blank line' {
        # Regression: Write-Log "" produced "[22:05:06] " in the log, so a
        # phase separator read as a timestamped entry with a trailing space.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $fn = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-Log'
        }, $true))[0]
        $fn | Should -Not -BeNullOrEmpty
        Invoke-Expression $fn.Extent.Text
        $savedLog = $script:LogFile
        $savedEncoding = $script:LogEncoding
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        try {
            # Keep the test output quiet; only the log file is under test.
            function Write-Host { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
            $script:LogFile = Join-Path $TestDrive 'separator.log'
            $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)
            Write-Log ''
            Write-Log 'next'
            $lines = [System.IO.File]::ReadAllLines($script:LogFile)
            $lines.Count | Should -Be 2
            $lines[0] | Should -BeExactly ''
            $lines[1] | Should -Match '^\[\d{2}:\d{2}:\d{2}\] next$'
        } finally {
            $script:LogFile = $savedLog
            $script:LogEncoding = $savedEncoding
            Remove-Item 'Function:\Write-Log' -ErrorAction SilentlyContinue
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Wraps a long console line with a hanging indent' {
        # Regression (measured on a 120-column console): the 126-character
        # inventory line wrapped at the window edge and continued at column 0,
        # so the continuation read as a new record. It now resumes under the
        # message it continues, at the prefix plus the message's own indent.
        $script:Text | Should -Match 'IsOutputRedirected'
        $prefix = '[12:00:00] '
        $message = '    Python inventory: -V:3.15 (default) version 3.15.3; pip 26.3.1; outdated pip packages: (see pip packages below)'
        $out = @(Format-ConsoleLine -Prefix $prefix -Message $message -Width 80)
        $out.Count | Should -BeGreaterThan 1
        $out[0] | Should -Match ('^' + [regex]::Escape($prefix) + '    Python inventory:')
        @($out | Where-Object { $_.Length -gt 79 }).Count | Should -Be 0
        for ($i = 1; $i -lt $out.Count; $i++) {
            $out[$i] | Should -Match '^ {15}\S'
        }
        # The wrap loses no text, and a line that already fits is untouched.
        (($out -join ' ') -replace '\s+', ' ').Trim() | Should -BeExactly ((($prefix + $message) -replace '\s+', ' ').Trim())
        $single = @(Format-ConsoleLine -Prefix $prefix -Message 'next' -Width 80)
        $single.Count | Should -Be 1
        $single[0] | Should -BeExactly ($prefix + 'next')
    }

    It 'Wraps a console line as soon as the hanging indent has 8 cells' {
        # The floor was 20 cells, so a typical 30-column console left long
        # records unwrapped and the host broke them at column 0. It now wraps
        # from 8 cells of available text and only falls back below that.
        $script:Text | Should -Match 'if \(\$available -lt 8\) \{ return \$Prefix \+ \$Message \}'
        $prefix = '[12:00:00] '
        $message = '    Python inventory: -V:3.15 (default) version 3.15.3; pip 26.3.1'
        $out = @(Format-ConsoleLine -Prefix $prefix -Message $message -Width 30)
        $out.Count | Should -BeGreaterThan 1
        for ($i = 1; $i -lt $out.Count; $i++) {
            $out[$i] | Should -Match '^ {15}\S'
            $out[$i].Length -le 29 | Should -BeTrue
        }
        ((($out -join ' ') -replace '\s+', ' ').Trim()) | Should -BeExactly (((($prefix + $message) -replace '\s+', ' ').Trim()))
        $narrow = @(Format-ConsoleLine -Prefix $prefix -Message $message -Width 21)
        $narrow.Count | Should -Be 1
        $narrow[0] | Should -BeExactly ($prefix + $message)
    }

    It 'Wraps console-only log warnings through the same formatter' {
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:ConsoleLines = New-Object System.Collections.Generic.List[object]
        try {
            function Get-ConsoleWidth { 40 }
            function Write-Host {
                param([Parameter(Position = 0)][string]$Object, [string]$ForegroundColor)
                $script:ConsoleLines.Add([pscustomobject]@{ Text = $Object; Color = $ForegroundColor })
            }
            $prefix = '[12:00:00] [WARN] '
            $message = 'Log write failed: cannot open the launcher log file because access was denied'
            Write-UpdateComponentsConsoleLine -Prefix $prefix -Message $message -ForegroundColor Yellow
            $script:ConsoleLines.Count | Should -BeGreaterThan 1
            $script:ConsoleLines[0].Text | Should -Match ('^' + [regex]::Escape($prefix) + 'Log write failed:')
            for ($i = 1; $i -lt $script:ConsoleLines.Count; $i++) {
                $script:ConsoleLines[$i].Text | Should -Match '^ {18}\S'
                $script:ConsoleLines[$i].Text.Length -le 39 | Should -BeTrue
            }
            @($script:ConsoleLines | Where-Object { $_.Color -ne 'Yellow' }).Count | Should -Be 0
            $joined = (@($script:ConsoleLines | ForEach-Object { $_.Text }) -join ' ')
            (($joined -replace '\s+', ' ').Trim()) | Should -BeExactly ((($prefix + $message) -replace '\s+', ' ').Trim())
        } finally {
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Routes log-open and log-write warnings through the wrapping helper' {
        $script:Text | Should -Match "Write-UpdateComponentsConsoleLine -Prefix 'WARN: '"
        $script:Text | Should -Match 'Write-UpdateComponentsConsoleLine -Prefix \("\[\$timestamp\] \[WARN\] "\)'
        $script:Text | Should -Not -Match "Write-Host \(T \('WARN: cannot open log file"
        $script:Text | Should -Not -Match "Write-Host \(T \('\[\{0\}\] \[WARN\] Log write failed"
        $helper = @($script:Lines | Where-Object { $_ -match 'function Write-UpdateComponentsConsoleLine' }).Count
        $helper | Should -Be 1
        $script:Text | Should -Match 'Format-ConsoleLine -Prefix \$Prefix -Message \$Message -Width \(Get-ConsoleWidth\)'
    }

    It 'Wraps the console line but keeps one record in the log' {
        # A fixed 40-column window keeps the assertion independent of where the
        # suite runs; the log must still hold the single unwrapped record.
        $savedLog = $script:LogFile
        $savedEncoding = $script:LogEncoding
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:WrappedLines = New-Object System.Collections.Generic.List[string]
        try {
            function Get-ConsoleWidth { 40 }
            function Write-Host {
                param([Parameter(ValueFromRemainingArguments = $true)]$Rest)
                $script:WrappedLines.Add([string]$Rest[0])
            }
            $script:LogFile = Join-Path $TestDrive 'wrap.log'
            $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)
            $message = '    Python inventory: -V:3.15 (default) version 3.15.3; pip 26.3.1; outdated pip packages: 2'
            Write-Log $message
            $logLines = [System.IO.File]::ReadAllLines($script:LogFile)
            $logLines.Count | Should -Be 1
            $logLines[0] | Should -Match ('^\[\d{2}:\d{2}:\d{2}\] ' + [regex]::Escape($message) + '$')
            $script:WrappedLines.Count | Should -BeGreaterThan 1
            for ($i = 1; $i -lt $script:WrappedLines.Count; $i++) {
                $script:WrappedLines[$i] | Should -Match '^ {15}\S'
                $script:WrappedLines[$i].Length -le 39 | Should -BeTrue
            }
            (($script:WrappedLines -join ' ') -replace '\s+', ' ').Trim() | Should -BeExactly (($logLines[0] -replace '\s+', ' ').Trim())
        } finally {
            $script:LogFile = $savedLog
            $script:LogEncoding = $savedEncoding
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Uses one ASCII arrow for version ranges' {
        # The same upgrade was rendered as "1.2->1.3" in an item line and
        # "1.2→1.3" in the row detail next to it.
        $script:Text | Should -Not -Match '→'
    }

    It 'Mirrors each rendered line to the launcher log file' {
        $script:Text | Should -Match '\[string\]\$LogPath'
        $script:Text | Should -Match '\[System\.IO\.File\]::AppendAllText'
    }

    It 'Colors step, update, success, warning, and error levels' {
        $script:Text | Should -Match "'STEP'\s+\{ 'Cyan' \}"
        $script:Text | Should -Match "'UPDATE'\s+\{ 'Magenta' \}"
        $script:Text | Should -Match "'OK'\s+\{ 'Green' \}"
        $script:Text | Should -Match "'WARN'\s+\{ 'Yellow' \}"
        $script:Text | Should -Match "'ERROR'\s+\{ 'Red' \}"
    }

    It 'Logs an unhandled terminating error before exiting' {
        $script:Text | Should -Match '(?m)^trap \{'
        $script:Text | Should -Match 'Unhandled error:'
    }

    It 'Defines Test-Command helper' {
        $script:Text | Should -Match 'function Test-Command'
    }

    It 'Defines Run-Command helper with exit code handling' {
        $script:Text | Should -Match 'function Run-Command'
        $script:Text | Should -Match '\$LASTEXITCODE'
    }

    It 'Trusts the exit code and keeps native stderr as diagnostics' {
        # Regression: with ErrorActionPreference=Stop, Windows PowerShell 5.1
        # turned a pip warning on stderr ("script installed outside PATH") into a
        # terminating error, so a successful upgrade was reported as failed.
        $script:Text | Should -Match 'function Invoke-NativeCapture'
        $script:Text | Should -Match 'Windows PowerShell 5\.1 turns native stderr lines into terminating errors'
        $script:Text | Should -Match '\$ErrorActionPreference = ''Continue'''
        $script:Text | Should -Match '\$ErrorActionPreference = \$prevEap'
        $script:Text | Should -Match '\$capture = Invoke-NativeCapture -Command \$Command'
        $script:Text | Should -Match 'stay the caller''s evidence|stay the caller''s own evidence'
    }

    It 'Relaxes the preference around a native call without throwing or leaking it' -Skip:(-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $func = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-NativeCapture'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        Invoke-Expression $func.Extent.Text

        # The child is a fixture file invoked by path: a nested "pwsh -Command
        # '...'" string loses its inner quotes under Windows PowerShell 5.1, and
        # cmd.exe does not exist on the Linux runner. pwsh exists on every runner
        # this suite targets (ubuntu, windows, local), so the same file works
        # wherever the suite runs.
        $fixture = Join-Path $TestDrive 'native-warning.ps1'
        Set-Content -Path $fixture -Value @("[Console]::Error.WriteLine('native-warning')", 'exit 3') -Encoding ASCII

        $prev = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Stop'
            $capture = Invoke-NativeCapture -Command 'pwsh' -Arguments @('-NoProfile', '-File', $fixture)
            $ErrorActionPreference | Should -BeExactly 'Stop'
        } finally {
            $ErrorActionPreference = $prev
        }
        $capture.ExitCode | Should -Be 3
        $capture.Output | Should -Match 'native-warning'
    }

    It 'Shows the defect the helper absorbs: a raw native stderr call throws under Stop' -Skip:($PSVersionTable.PSEdition -ne 'Desktop' -or -not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        # Windows PowerShell 5.1 only. The same fixture that the helper handles
        # terminates a raw invocation under ErrorActionPreference=Stop, which is
        # exactly the pip warning that made a successful upgrade read as failed.
        $fixture = Join-Path $TestDrive 'raw-native-warning.ps1'
        Set-Content -Path $fixture -Value @("[Console]::Error.WriteLine('raw-warning')", 'exit 0') -Encoding ASCII

        $prev = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Stop'
            { & pwsh -NoProfile -File $fixture 2>&1 | Out-String } | Should -Throw
        } finally {
            $ErrorActionPreference = $prev
        }
    }

    It 'Reports the whole failure output instead of its first line only' {
        # Regression: the first non-empty line hid "Package is not installed.
        # Expected to find ...", the line that names the real cause.
        $script:Text | Should -Not -Match '\$firstLine'
        $script:Text | Should -Match '\$detail = \(\(@\(\$output -split'
        $script:Text | Should -Match 'Substring\(0, 400\)'
    }

    It 'Fails an npm install whose install scripts were blocked' {
        # Regression: the 2026-11-05 run recorded @opencode/cli installed
        # without its postinstall (blocked by the allowScripts policy) and
        # still completed. Callers now pass a scoped --allow-scripts, and any
        # residual block must fail by name instead of passing silently.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $func = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Run-Command'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        $runCommandText = $func.Extent.Text

        $blockedOutput = "npm warn install-scripts 1 package had install scripts blocked because they are not covered by allowScripts:`nnpm warn install-scripts   @opencode/cli@2.5.1 (postinstall: node ./postinstall.mjs)"
        $cases = @(
            @{ Output = $blockedOutput; Code = 0; Expect = 1 }
            @{ Output = 'added 1 package'; Code = 0; Expect = 0 }
            @{ Output = 'npm warn deprecated x@1.0.0'; Code = 1; Expect = 0 }
        )
        foreach ($case in $cases) {
            $logs = [System.Collections.ArrayList]@()
            $invoke = {
                param([string]$OutText, [int]$OutCode)
                function T { param($En, $Tr) $En }
                function Write-Log { param($Msg, $Level) $null = $logs.Add($Msg) }
                function Invoke-NativeCapture { param($Command, $Arguments, $DiscardError) [pscustomobject]@{ Output = $OutText; ExitCode = $OutCode } }
                $Check = $false
                Invoke-Expression $runCommandText
                Run-Command 'npm' @('install', '--global', 'x@1.0.0') 'npm upgrade x'
            }
            $rc = & $invoke $case.Output $case.Code
            $rc | Should -Be $case.Expect
            if ($case.Expect -eq 1) { ($logs -join "`n") | Should -Match 'install scripts were blocked' }
        }
    }

    It 'Retries a transient winget source failure once' {
        $script:Text | Should -Match 'Failed to open the predefined source'
        $script:Text | Should -Match 'winget source query failed; retrying once'
    }

    It 'Routes pipx and winget calls through the native-capture owner' {
        $script:Text | Should -Match 'Invoke-NativeCapture -Command \$script:PythonCommand -Arguments @\(''-m'', ''pipx'', ''list'', ''--json''\) -DiscardError'
        $script:Text | Should -Match 'Invoke-NativeCapture -Command \$script:PythonCommand -Arguments @\(''-m'', ''pip'', ''show'', ''pipx''\)'
        $script:Text | Should -Match 'Invoke-NativeCapture -Command \$script:PythonCommand -Arguments @\(''-m'', ''pipx'', ''--version''\)'
        $script:Text | Should -Match 'Invoke-NativeCapture -Command \$script:WingetCommand -Arguments \$Arguments'
    }

    It 'Fails the run when a component could not be checked' {
        # Regression: a transient winget source miss printed "Unknown" and the
        # run still ended with "All operations completed successfully", exit 0.
        $script:Text | Should -Match '\$uncheckedRows = @\(\$script:Result \| Where-Object \{ \$_\.Status -eq \$script:StateUnknown \}\)'
        $script:Text | Should -Match 'component\(s\) could not be checked'
    }

    It 'Defines Get-PythonWingetId helper for version detection' {
        $script:Text | Should -Match 'function Get-PythonWingetId'
        $script:Text | Should -Match '\$script:PythonCommand --version'
        $script:Text | Should -Match 'Select-String -Pattern'
    }

    It 'Defines helper functions for version extraction' {
        $script:Text | Should -Match 'function Get-PythonVersion'
        $script:Text | Should -Match 'function Get-PipVersion'
        $script:Text | Should -Match 'function Get-NodeVersion'
        $script:Text | Should -Match 'function Get-NpmVersion'
    }

    It 'Tracks overall failure state' {
        $script:Text | Should -Match '\$script:OverallFailed'
    }

    It 'Describes the run in the summary, not only updates' {
        $script:Text | Should -Match 'Write-Log \(T ''All operations completed successfully'' ''Tüm işlemler başarıyla tamamlandı''\) ''OK'''
        $script:Text | Should -Match 'Write-Log \(T ''Some operations failed or were skipped; review the log above'' ''Bazı işlemler başarısız oldu veya atlandı; yukarıdaki günlüğü inceleyin''\) ''WARN'''
        $script:Text | Should -Not -Match 'All updates completed successfully'
        $script:Text | Should -Not -Match 'Some updates failed or were skipped'
        $script:Text | Should -Match 'An empty plan has no updates to report, so describe the run itself'
    }

}

Describe 'Update-Components language contract' {
    BeforeAll {
        $script:TurkishChars = [char[]]@(
            0xE7, 0x11F, 0x131, 0xF6, 0x15F, 0xFC,
            0xC7, 0x11E, 0x130, 0xD6, 0x15E, 0xDC
        )
        $tokens = $null
        $errors = $null
        $script:LocalAst = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $script:TCommands = @($script:LocalAst.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -eq 'T'
                }, $true))
    }

    It 'Resolves product text through the shared language helper' {
        $script:Text | Should -Match 'Get-ProjectText\.ps1'
        $script:TCommands.Count | Should -BeGreaterThan 100
    }

    It 'Calls T with exactly one English and one Turkish argument' {
        $wrongArity = @()
        foreach ($command in $script:TCommands) {
            if ($command.CommandElements.Count -ne 3) {
                $wrongArity += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $wrongArity | Should -BeNullOrEmpty
    }

    It 'Keeps the English argument free of Turkish text' {
        $swapped = @()
        foreach ($command in $script:TCommands) {
            if ($command.CommandElements.Count -ne 3) { continue }
            if ($command.CommandElements[1].Extent.Text.IndexOfAny($script:TurkishChars) -ge 0) {
                $swapped += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $swapped | Should -BeNullOrEmpty
    }

    It 'Restricts Turkish outside T to the winget output aliases' {
        # winget prints its table headers in the host language, so these parsing
        # aliases must stay Turkish even when the product runs in English.
        $allowed = @(
            '^\d+\s+(upgrades?|package|yükseltme)'
            'Giriş ölçütleriyle eşleşen yüklü paket bulunamad'
            'Sürüm'
        )

        $strings = $script:LocalAst.FindAll({
                param($node)
                ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) -or
                ($node -is [System.Management.Automation.Language.ExpandableStringExpressionAst])
            }, $true)

        $unexpected = @()
        foreach ($node in $strings) {
            if ($node.Extent.Text.IndexOfAny($script:TurkishChars) -lt 0) { continue }
            $inside = $false
            foreach ($command in $script:TCommands) {
                if ($node.Extent.StartOffset -ge $command.Extent.StartOffset -and
                    $node.Extent.EndOffset -le $command.Extent.EndOffset) {
                    $inside = $true
                    break
                }
            }
            if (-not $inside -and $allowed -notcontains $node.Value) {
                $unexpected += ('line {0}: {1}' -f $node.Extent.StartLineNumber, $node.Extent.Text)
            }
        }
        $unexpected | Should -BeNullOrEmpty
    }

    It 'Switches display labels to Turkish when the config selects TR' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $wanted = @('Get-ComponentLabel', 'Get-ActionLabel')
        $funcs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $funcs.Count | Should -Be 2

        $trConfig = Join-Path $TestDrive 'Config.ini'
        Set-Content -LiteralPath $trConfig -Value 'Language=TR' -Encoding utf8
        $savedPath = $script:ProjectTextConfigPath
        try {
            Invoke-Expression (($funcs | ForEach-Object { $_.Extent.Text }) -join "`n")
            $script:ProjectTextConfigPath = $trConfig

            Get-ActionLabel 'Update available' | Should -BeExactly 'Güncelleme var'
            Get-ActionLabel 'Up to date' | Should -BeExactly 'Güncel'
            Get-ActionLabel 'Error' | Should -BeExactly 'Hata'
            Get-ComponentLabel 'Python runtime' | Should -BeExactly 'Python çalışma zamanı'
            Get-ComponentLabel 'pip packages' | Should -BeExactly 'pip paketleri'
            Get-ComponentLabel 'pipx' | Should -BeExactly 'pipx'
        } finally {
            $script:ProjectTextConfigPath = $savedPath
        }
    }
}

Describe 'Update-Components winget table parsing fixtures' {
    It 'Keeps localized header aliases for robust winget table parsing' {
        $script:Text | Should -Match "Get-WingetTableField .*@\('Version', 'Sürüm'\)"
        $script:Text | Should -Match "Get-WingetTableField .*@\('Available', 'Mevcut'\)"
        $script:Text | Should -Match "Get-WingetTableField .*@\('Name', 'Ad'\)"
    }

    It 'Parses fixed-width winget tables by separator alignment, not by English header text' {
        $script:Text | Should -Match 'Column boundaries are derived from the'
        $script:Text | Should -Match "if \(\`$Lines\[\`$i\] -match"
        $script:Text | Should -Match '\^\-\{8,\}'
    }
}

Describe 'Update-Components result collector invariant' {
    It 'Declares exactly one result collector and no generic $result assignments' {
        $collectorAssignments = {
            param([string]$Source)
            $tokens = $null; $errors = $null
            $localAst = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
            @($localAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                (($n.Left.VariablePath.UserPath -replace '^script:', '') -ieq 'result')
            }, $true))
        }

        $found = @(& $collectorAssignments $script:Text)
        $found.Count | Should -Be 1
        $found[0].Left.VariablePath.UserPath | Should -BeExactly 'script:Result'
        $found[0].Right.Extent.Text | Should -Match '^@\('

        # A check must be seen to fail: the exact collision shape is rejected.
        $planted = @(& $collectorAssignments '$script:result = 0')
        $planted.Count | Should -Be 1
        $planted[0].Left.VariablePath.UserPath | Should -Not -BeExactly 'script:Result'
        $planted[0].Right.Extent.Text | Should -Not -Match '^@\('
    }

    It 'Rejects a collector clobbered by a case-insensitive variable collision' {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty

        $wanted = @('Write-Log', 'Set-Result', 'Assert-ResultCollector', 'Get-ComponentLabel', 'Get-ActionLabel')
        $funcs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $funcs.Count | Should -Be 5

        $assign = { param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst]
        }
        $collector = @($ast.FindAll($assign, $true) | Where-Object { $_.Left.VariablePath.UserPath -eq 'script:Result' })[0]
        $names = @($ast.FindAll($assign, $true) | Where-Object { $_.Left.VariablePath.UserPath -eq 'script:ResultComponentNames' })[0]
        $collector | Should -Not -BeNullOrEmpty
        $names | Should -Not -BeNullOrEmpty

        $snippet = (@($collector.Extent.Text, $names.Extent.Text) + @($funcs | ForEach-Object { $_.Extent.Text })) -join "`n"

        # The extracted snippet writes to script scope; save and restore that
        # scope so this test cannot pollute any test that runs after it.
        $saved = @{}
        foreach ($name in @('Result', 'ResultComponentNames')) {
            $v = Get-Variable -Name $name -Scope Script -ErrorAction SilentlyContinue
            $saved[$name] = if ($null -ne $v) { @{ Present = $true; Value = $v.Value } } else { @{ Present = $false } }
        }
        foreach ($name in @('Write-Log', 'Set-Result', 'Assert-ResultCollector')) {
            $f = Get-Item -Path "Function:\$name" -ErrorAction SilentlyContinue
            $saved[$name] = if ($null -ne $f) { @{ Present = $true; Value = $f.ScriptBlock } } else { @{ Present = $false } }
        }

        try {
            Invoke-Expression $snippet

            foreach ($component in $script:ResultComponentNames) { Set-Result $component 'Up to date' 'x' 'x' }
            { Assert-ResultCollector -Where 'healthy' } | Should -Not -Throw

            # Field-level corruption must fail too, not only a rebound collector.
            $script:Result[0]['Status'] = ''
            { Assert-ResultCollector -Where 'empty-field' } | Should -Throw -ExpectedMessage '*ResultCollector*'
            $script:Result[0]['Status'] = 'Up to date'

            # PowerShell variable names are case-insensitive: this is the exact
            # script-scope collision that used to turn the collector into an integer.
            $script:result = 0
            { Assert-ResultCollector -Where 'collision' } | Should -Throw -ExpectedMessage '*ResultCollector*'
        } finally {
            foreach ($name in @('Result', 'ResultComponentNames')) {
                if ($saved[$name].Present) { Set-Variable -Name $name -Scope Script -Value $saved[$name].Value -Force }
                else { Remove-Variable -Name $name -Scope Script -ErrorAction SilentlyContinue }
            }
            foreach ($name in @('Write-Log', 'Set-Result', 'Assert-ResultCollector')) {
                if ($saved[$name].Present) { Set-Item -Path "Function:\$name" -Value $saved[$name].Value -Force }
                else { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
            }
        }
    }
}

Describe 'Update-Components Python inventory' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $script:InventoryAst = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

    It 'Parses the measured py --list shape with the default marker' {
        $func = @($script:InventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertFrom-PyLauncherList'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        Invoke-Expression $func.Extent.Text

        $items = ConvertFrom-PyLauncherList -Lines @(
            ' -V:3.15 *        Python 3.15.3'
            ' -V:3.12          Python 3.12 (64-bit)'
            'not a launcher line'
        )
        $items.Count | Should -Be 2
        $items[0].ListToken | Should -Be '-V:3.15'
        $items[0].Selector | Should -Be '-3.15'
        $items[0].MajorMinor | Should -Be '3.15'
        $items[0].IsDefault | Should -BeTrue
        $items[1].ListToken | Should -Be '-V:3.12'
        $items[1].Selector | Should -Be '-3.12'
        $items[1].IsDefault | Should -BeFalse
    }

    It 'Parses the measured pymanager list shape' {
        $func = @($script:InventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertFrom-PyManagerList'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        Invoke-Expression $func.Extent.Text

        $items = ConvertFrom-PyManagerList -Lines @(
            'Tag           Name                  Managed By  Version  Alias'
            '3.15[-64]  *  Python 3.15.3         PythonCore  3.15.3   python3[-64].exe, python3.15[-64].exe'
            ''
            '* These runtimes were found, but cannot be updated or uninstalled. *'
            '3.12          Python 3.12 (64-bit)  PythonCore  3.12.10'
        )
        $items.Count | Should -Be 2
        $items[0].Tag | Should -Be '3.15[-64]'
        $items[0].Version | Should -Be '3.15.3'
        $items[0].IsDefault | Should -BeTrue
        $items[1].Tag | Should -Be '3.12'
        $items[1].Version | Should -Be '3.12.10'
        $items[1].IsDefault | Should -BeFalse
    }

    It 'Keeps the inventory read-only and ahead of the pip section' {
        # The audit must never update, install or repoint any interpreter:
        # it only reads through Invoke-NativeCapture and reports. The
        # existing fourteen-row collector is unchanged; non-default series
        # are named manual-only in the log line.
        foreach ($name in @('ConvertFrom-PyLauncherList', 'ConvertFrom-PipOutdatedJson', 'Get-InterpreterPipAudit', 'Format-PipOutdatedCount', 'Get-PyLauncherInventory', 'ConvertFrom-PyManagerList', 'Get-PyManagerInventory', 'Get-PythonManagerVersion', 'Get-PyLauncherVersion', 'Get-PyLauncherUpdate')) {
            $func = @($script:InventoryAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
            }, $true))[0]
            $func | Should -Not -BeNullOrEmpty
            if ($name -in @('Get-PyLauncherInventory', 'Get-PyLauncherUpdate')) {
                $func.Extent.Text | Should -Not -Match 'Run-Command'
            }
        }
        $script:Text | Should -Match 'non-default, manual only'
        $script:Text | Should -Match 'Python inventory:'
        # Pin the call site, not the definition: the audit must run before the
        # pip section, and its whole invocation block must stay mutation-free.
        $inventoryAt = $script:Text.IndexOf('$pyInventory = Get-PyLauncherInventory')
        $pipAt = $script:Text.IndexOf('Write-Log "  - pip"')
        $inventoryAt | Should -BeGreaterThan 0
        $pipAt | Should -BeGreaterThan $inventoryAt
        $blockStart = $script:Text.IndexOf('# --- Python inventory')
        $blockStart | Should -BeGreaterThan 0
        $script:Text.Substring($blockStart, $pipAt - $blockStart) | Should -Not -Match 'Run-Command'
        $script:Components.Count | Should -Be 14
        $script:ResultComponentNames.Count | Should -Be 14
    }

    It 'Detects a Python Launcher update without owning the upgrade' {
        # Regression: WinGet-Upgrade applied Python.Launcher 3.15.2 -> 3.15.3
        # on 2026-12-12 while Update-Components only reported the local
        # launcher file version and never looked for an available update.
        # Detection is read-only here; applying stays with WinGet-Upgrade.
        $script:PythonLauncherWingetId | Should -Be 'Python.Launcher'
        $script:Text | Should -Match "'--id', \`$script:PythonLauncherWingetId, '--exact'"
        $script:Text | Should -Match 'Python Launcher update available'
        $script:Text | Should -Match 'Compare-ToolVersion -Candidate \$pyLauncherAvailable -Current \$pyLauncherVersion'
        $script:Text | Should -Not -Match "upgrade.+Python\.Launcher"
        $script:Text | Should -Not -Match 'upgrade.+\$script:PythonLauncherWingetId'
    }

    It 'Indents the inventory diagnostics with the component rows they describe' {
        # The section prints its rows at four spaces under "  - Python". The
        # inventory diagnostics started at column 0 and cut the section in two.
        foreach ($label in @('Python inventory:', 'Python Install Manager:', 'Python Launcher:', 'Python Launcher update available:')) {
            $script:Text | Should -Match ("T \('    " + [regex]::Escape($label))
        }
        $script:Text | Should -Not -Match "(?m)^Write-Log \(T \('Python "
    }

    It 'Counts a pip outdated list as one array on both engines' {
        # Regression: @($json | ConvertFrom-Json).Count returns 1 for any
        # array under Windows PowerShell 5.1 (the array arrives as a single
        # object), so a non-default interpreter with two outdated packages
        # reported 1 and one with none also reported 1. The payload is read
        # with -InputObject and kept in its array shape on both engines, so
        # the caller takes one Count from one shape.
        $func = @($script:InventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertFrom-PipOutdatedJson'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        Invoke-Expression $func.Extent.Text

        $empty = ConvertFrom-PipOutdatedJson -Json '[]'
        $null -ne $empty | Should -BeTrue
        $empty.Count | Should -Be 0
        (ConvertFrom-PipOutdatedJson -Json '[{"name":"pip"},{"name":"PyYAML"}]').Count | Should -Be 2
        (ConvertFrom-PipOutdatedJson -Json '{"name":"pip"}').Count | Should -Be 1
        # No payload and an unreadable payload are Unknown, never an empty
        # (up-to-date) list.
        (ConvertFrom-PipOutdatedJson -Json '') | Should -BeNullOrEmpty
        (ConvertFrom-PipOutdatedJson -Json '   ') | Should -BeNullOrEmpty
        (ConvertFrom-PipOutdatedJson -Json 'not json') | Should -BeNullOrEmpty
    }

    It 'Keeps the default pointer apart from an unknown non-default count' {
        $func = @($script:InventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Format-PipOutdatedCount'
        }, $true))[0]
        $func | Should -Not -BeNullOrEmpty
        Invoke-Expression $func.Extent.Text

        (Format-PipOutdatedCount -IsDefault $true -Count $null) | Should -Be '(see pip packages below)'
        (Format-PipOutdatedCount -IsDefault $false -Count 0) | Should -Be '0'
        (Format-PipOutdatedCount -IsDefault $false -Count 2) | Should -Be '2'
        (Format-PipOutdatedCount -IsDefault $false -Count $null) | Should -Be 'unknown'
    }

    It 'Reads the non-default pip list through the shared array counter' {
        $audit = @($script:InventoryAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-InterpreterPipAudit'
        }, $true))[0]
        $audit | Should -Not -BeNullOrEmpty
        $audit.Extent.Text | Should -Match 'ConvertFrom-PipOutdatedJson -Json'
        $audit.Extent.Text | Should -Not -Match '\$json \| ConvertFrom-Json'
    }
}

Describe 'Update-Components pip packages read path' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $script:PipAst = [System.Management.Automation.Language.Parser]::ParseInput($script:Text, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $wanted = @('Invoke-NativeCapture', 'ConvertFrom-PipOutdatedJson', 'Get-NativeFailureTail', 'Get-PipOutdated', 'Test-PipMetadataHealth')
        $script:PipFuncs = @($script:PipAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name
        }, $true))
        $script:PipFuncs.Count | Should -Be $wanted.Count
    }

    It 'Returns an entry list for success and $null when the read fails' {
        # Regression: the piped read returned $null on a failed command, and
        # the caller read that as "0 packages / Up to date"; under Windows
        # PowerShell 5.1 the same failure reached the trap and ended the run.
        $savedLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        $savedPy = Get-Item -Path 'Function:\py' -ErrorAction SilentlyContinue
        try {
            foreach ($f in $script:PipFuncs) { Invoke-Expression $f.Extent.Text }
            $script:PipLogs = New-Object System.Collections.ArrayList
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') [void]$script:PipLogs.Add([pscustomobject]@{ Message = $Message; Level = $Level }) }
            $script:PipStubOut = New-Object System.Collections.Queue
            $script:PipStubExit = New-Object System.Collections.Queue
            function py { $global:LASTEXITCODE = [int]$script:PipStubExit.Dequeue(); $script:PipStubOut.Dequeue() }

            # No outdated package: an empty array, not $null.
            $script:PipStubOut.Enqueue('[]'); $script:PipStubExit.Enqueue(0)
            $none = Get-PipOutdated
            $null -ne $none | Should -BeTrue
            $none.Count | Should -Be 0
            $script:PipLogs.Count | Should -Be 0

            # Two outdated packages keep their fields.
            $script:PipStubOut.Enqueue('[{"name":"pip","version":"26.2.2","latest_version":"26.3.1"},{"name":"PyYAML","version":"6.0.3","latest_version":"6.0.4"}]')
            $script:PipStubExit.Enqueue(0)
            $two = Get-PipOutdated
            $two.Count | Should -Be 2
            $two[1].name | Should -Be 'PyYAML'
            $two[1].latest_version | Should -Be '6.0.4'

            # A failing command is Unknown and names its cause, never "up to date".
            $script:PipStubOut.Enqueue(''); $script:PipStubExit.Enqueue(1)
            $script:PipStubOut.Enqueue("Traceback (most recent call last):`nERROR: Exception:`nimportlib.metadata.MetadataNotFound: No package metadata was found.")
            $script:PipStubExit.Enqueue(1)
            $failed = Get-PipOutdated
            $failed | Should -BeNullOrEmpty
            @($script:PipLogs | Where-Object { $_.Level -eq 'WARN' }).Count | Should -Be 1
            $script:PipLogs[0].Message | Should -Match 'could not be read \(exit 1\)'
            $script:PipLogs[0].Message | Should -Match 'MetadataNotFound'

            # Exit 0 with an unreadable payload is Unknown too.
            $script:PipStubOut.Enqueue('not json'); $script:PipStubExit.Enqueue(0)
            (Get-PipOutdated) | Should -BeNullOrEmpty
            @($script:PipLogs | Where-Object { $_.Level -eq 'WARN' }).Count | Should -Be 2
        } finally {
            foreach ($item in @(@{ Name = 'Write-Log'; Saved = $savedLog }, @{ Name = 'py'; Saved = $savedPy })) {
                if ($null -ne $item.Saved) { Set-Item -Path "Function:\$($item.Name)" -Value $item.Saved.ScriptBlock -Force }
                else { Remove-Item -Path "Function:\$($item.Name)" -ErrorAction SilentlyContinue }
            }
        }
    }

    It 'Reads the list through the capture helper and plans Unknown on failure' {
        $func = @($script:PipFuncs | Where-Object { $_.Name -eq 'Get-PipOutdated' })[0]
        $func.Extent.Text | Should -Match "Invoke-NativeCapture -Command \`$script:PythonCommand"
        # No bare native call: the piped form was the crash path on 5.1.
        $func.Extent.Text | Should -Not -Match '(?m)^\s*py -m pip'
        $func.Extent.Text | Should -Not -Match '(?m)^\s*& \$script:PythonCommand -m pip'
        $func.Extent.Text | Should -Not -Match '\| ConvertFrom-Json'
        # The caller must branch on $null before it can say "up to date".
        $script:Text | Should -Match '(?s)if \(\$null -eq \$outdated\) \{.*?Set-Plan \$script:Components\.PipPackages \$script:StateUnknown'
        $script:Text | Should -Match "(?s)elseif \(\`$outdated\.Count -gt 0\) \{"
    }

    It 'Branches on $null at both pip outdated call sites' {
        # The plan and the apply step both read the list. A truthiness test
        # ("$outdated -and ...") in either place reads a failed read as an
        # empty list, and the row then closes with "0 packages / Up to date".
        @([regex]::Matches($script:Text, '\$null -eq \$outdated')).Count | Should -Be 2
        $script:Text | Should -Not -Match '\$outdated -and'
        $script:Text | Should -Match '(?s)if \(\$null -eq \$outdated\) \{\s+# .*\r?\n\s+# .*\r?\n\s+Set-Result \$script:Components\.PipPackages \$script:StateUnknown'
    }

    It 'Verifies the installed set still reads after an upgrade' {
        # Regression: the upgrade of pipx 1.21.1 -> 1.21.2 on 12 December 2026
        # left pipx-1.21.1.dist-info without METADATA, and every later metadata
        # read raised MetadataNotFound while the run still reported success.
        # The check reads the installed set through pip itself, which needs no
        # index and therefore separates metadata damage from a network failure.
        $savedLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        $savedPy = Get-Item -Path 'Function:\py' -ErrorAction SilentlyContinue
        try {
            foreach ($f in $script:PipFuncs) { Invoke-Expression $f.Extent.Text }
            $script:HealthLogs = New-Object System.Collections.ArrayList
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') [void]$script:HealthLogs.Add([pscustomobject]@{ Message = $Message; Level = $Level }) }
            $script:HealthOut = New-Object System.Collections.Queue
            $script:HealthExit = New-Object System.Collections.Queue
            function py { $global:LASTEXITCODE = [int]$script:HealthExit.Dequeue(); $script:HealthOut.Dequeue() }

            $script:HealthOut.Enqueue('[{"name":"pip"}]'); $script:HealthExit.Enqueue(0)
            (Test-PipMetadataHealth) | Should -BeTrue
            $script:HealthLogs.Count | Should -Be 0

            $script:HealthOut.Enqueue(''); $script:HealthExit.Enqueue(2)
            $script:HealthOut.Enqueue("ERROR: Exception:`nimportlib.metadata.MetadataNotFound: No package metadata was found.")
            $script:HealthExit.Enqueue(2)
            (Test-PipMetadataHealth) | Should -BeFalse
            @($script:HealthLogs | Where-Object { $_.Level -eq 'WARN' }).Count | Should -Be 1
            $script:HealthLogs[0].Message | Should -Match 'unreadable after the upgrade \(exit 2\)'
            $script:HealthLogs[0].Message | Should -Match 'MetadataNotFound'
        } finally {
            foreach ($item in @(@{ Name = 'Write-Log'; Saved = $savedLog }, @{ Name = 'py'; Saved = $savedPy })) {
                if ($null -ne $item.Saved) { Set-Item -Path "Function:\$($item.Name)" -Value $item.Saved.ScriptBlock -Force }
                else { Remove-Item -Path "Function:\$($item.Name)" -ErrorAction SilentlyContinue }
            }
        }
    }

    It 'Runs the metadata check before the result it can fail' {
        $script:Text | Should -Match '(?s)\$metadataOk = Test-PipMetadataHealth\s+if \(-not \$metadataOk\) \{ \$script:OverallFailed = \$true \}'
        $script:Text | Should -Match "(?s)\`$status = if \(-not \`$metadataOk\) \{ \`$script:StateError \}"
        $script:Text | Should -Match '(?s)Set-Result \$script:Components\.PipPackages \$status'
        $script:Text | Should -Match 'pip metadata is unreadable after the upgrade'
    }
}
